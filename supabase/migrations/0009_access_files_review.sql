-- Company-wide project access, project viewers, task files, and submit-for-review.
--
-- Access to a project now comes from either:
--   * an explicit project membership: owner, member, or viewer; or
--   * membership of the company the project belongs to, which acts as "member".
-- Owners and members (explicit or through the company) can change tasks. Viewers can see
-- everything, download files, and comment.

-- Access helpers ----------------------------------------------------------------

create function taskflow_private.project_role_for(p_project_id uuid, p_user_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select m.role::text from public.project_members m
     where m.project_id = p_project_id and m.user_id = p_user_id),
    (select 'member' from public.projects p
     join public.company_members cm on cm.company_id = p.company_id
     where p.id = p_project_id and cm.user_id = p_user_id)
  );
$$;

create or replace function taskflow_private.is_member(p_project_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select taskflow_private.project_role_for(p_project_id, (select auth.uid())) is not null;
$$;

create function taskflow_private.can_edit(p_project_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(taskflow_private.project_role_for(p_project_id, (select auth.uid())) in ('owner', 'member'), false);
$$;

create or replace function taskflow_private.can_read_profile(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_user_id = (select auth.uid()) or exists (
    select 1 from public.project_members teammate
    where teammate.user_id = p_user_id and taskflow_private.is_member(teammate.project_id)
  ) or exists (
    select 1
    from public.company_members viewer
    join public.company_members teammate on teammate.company_id = viewer.company_id
    where viewer.user_id = (select auth.uid()) and teammate.user_id = p_user_id
  );
$$;

-- Changing a project now needs edit rights, not just access.
create or replace function taskflow_private.lock_project(p_project_id uuid, p_require_owner boolean default false)
returns void language plpgsql set search_path = '' as $$
begin
  if auth.uid() is null or not taskflow_private.is_member(p_project_id) then
    raise exception using errcode = '42501', message = 'Project access required';
  end if;
  perform 1 from public.projects p where p.id = p_project_id for no key update;
  if not found or not taskflow_private.is_member(p_project_id) then
    raise exception using errcode = '42501', message = 'Project access required';
  end if;
  if not taskflow_private.can_edit(p_project_id) then
    raise exception using errcode = '42501', message = 'Viewers can comment but not change tasks';
  end if;
  if p_require_owner and not taskflow_private.is_owner(p_project_id) then
    raise exception using errcode = '42501', message = 'Project role does not allow this action';
  end if;
end;
$$;

-- Commenting and leaving only need access.
create function taskflow_private.lock_project_view(p_project_id uuid) returns void
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is null or not taskflow_private.is_member(p_project_id) then
    raise exception using errcode = '42501', message = 'Project access required';
  end if;
  perform 1 from public.projects p where p.id = p_project_id for no key update;
  if not found then
    raise exception using errcode = '42501', message = 'Project access required';
  end if;
end;
$$;

create or replace function taskflow_private.lock_comment_project(p_id uuid) returns void
language plpgsql set search_path = '' as $$
begin
  perform taskflow_private.lock_project_view((
    select t.project_id from public.comments c join public.tasks t on t.id = c.task_id
    where c.id = p_id and c.author_id = auth.uid()
  ));
end;
$$;

create or replace function public.tf_add_comment(p_id uuid, p_body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  comment_id uuid;
begin
  perform taskflow_private.lock_project_view((select t.project_id from public.tasks t where t.id = p_id));
  if not exists (select 1 from public.tasks where id = p_id) then
    raise exception using errcode = 'TF001', message = 'Task is unavailable';
  end if;
  insert into public.comments(task_id, author_id, body) values (p_id, auth.uid(), btrim(p_body))
  returning id into comment_id;
  return comment_id;
end;
$$;

create or replace function public.tf_add_comment_with_mentions(p_id uuid, p_body text, p_mention_ids uuid[])
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  comment_id uuid;
begin
  select t.project_id into pid from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project_view(pid);
  if not exists (select 1 from public.tasks where id = p_id) then
    raise exception using errcode = 'TF001', message = 'Task is unavailable';
  end if;
  if exists (
    select 1 from unnest(p_mention_ids) as mention(user_id)
    where taskflow_private.project_role_for(pid, mention.user_id) is null
  ) then
    raise exception using errcode = 'TF003', message = 'Only people with access to the project can be mentioned';
  end if;
  insert into public.comments(task_id, author_id, body, mention_ids)
  values (p_id, auth.uid(), btrim(p_body), array(select distinct id from unnest(p_mention_ids) as ids(id)))
  returning id into comment_id;
  return comment_id;
end;
$$;

create or replace function public.tf_remove_member(p_project_id uuid, p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project_view(p_project_id);
  if p_user_id is distinct from auth.uid() and not taskflow_private.is_owner(p_project_id) then
    raise exception using errcode = '42501', message = 'Only the owner can remove teammates';
  end if;
  if exists (select 1 from public.projects p where p.id = p_project_id and p.owner_id = p_user_id) then
    raise exception using errcode = 'TF005', message = 'The owner must stay in the project';
  end if;
  delete from public.project_members m where m.project_id = p_project_id and m.user_id = p_user_id;
end;
$$;

-- Roles on invitations and memberships -------------------------------------------

alter table public.project_invites add column role public.project_role not null default 'member'
  check (role <> 'owner');

create function taskflow_private.check_project_role(p_role text) returns public.project_role
language plpgsql immutable set search_path = '' as $$
begin
  if p_role is null or p_role not in ('member', 'viewer') then
    raise exception using errcode = '22023', message = 'Choose the member or viewer role';
  end if;
  return p_role::public.project_role;
end;
$$;

create function public.tf_invite_as(p_project_id uuid, p_email text, p_role text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(p_email));
  invite_role public.project_role := taskflow_private.check_project_role(p_role);
  target_user uuid;
begin
  if not taskflow_private.is_owner(p_project_id) then
    raise exception using errcode = '42501', message = 'Only the owner can invite teammates';
  end if;
  if normalized_email is null or char_length(normalized_email) > 254
    or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception using errcode = '22023', message = 'Enter a valid email address';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  perform taskflow_private.lock_project(p_project_id, true);

  select u.id into target_user from auth.users u
  where lower(u.email) = normalized_email and u.email_confirmed_at is not null
  order by u.created_at, u.id limit 1;
  if target_user is not null then
    delete from public.project_invites i where i.project_id = p_project_id and i.email = normalized_email;
    insert into public.project_members(project_id, user_id, role) values (p_project_id, target_user, invite_role)
    on conflict (project_id, user_id) do nothing;
    if found then return 'added'; end if;
    return 'already_member';
  end if;

  insert into public.project_invites(project_id, email, invited_by, role)
  values (p_project_id, normalized_email, auth.uid(), invite_role)
  on conflict (project_id, email) do update set role = excluded.role;
  return 'pending';
end;
$$;

-- Invitations now carry a role when they are claimed.
create or replace function taskflow_private.sync_account() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(new.email));
  invite record;
begin
  insert into public.profiles(id, full_name)
  values (new.id, left(btrim(coalesce(new.raw_user_meta_data->>'full_name', '')), 80))
  on conflict (id) do nothing;

  if normalized_email is null or new.email_confirmed_at is null then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  for invite in
    select i.project_id, i.role from public.project_invites i
    where i.email = normalized_email order by i.project_id
  loop
    perform 1 from public.projects p where p.id = invite.project_id for no key update;
    if found then
      delete from public.project_invites i where i.project_id = invite.project_id and i.email = normalized_email;
      if found then
        insert into public.project_members(project_id, user_id, role) values (invite.project_id, new.id, invite.role)
        on conflict (project_id, user_id) do nothing;
      end if;
    end if;
  end loop;
  return new;
end;
$$;

drop function public.tf_add_project_member(uuid, uuid);
create function public.tf_add_project_member(p_project_id uuid, p_user_id uuid, p_role text default 'member')
returns text language plpgsql security definer set search_path = '' as $$
declare
  cid uuid;
  member_role public.project_role := taskflow_private.check_project_role(p_role);
begin
  perform taskflow_private.lock_project(p_project_id, true);
  select p.company_id into cid from public.projects p where p.id = p_project_id;
  if cid is null or not exists (
    select 1 from public.company_members m where m.company_id = cid and m.user_id = p_user_id
  ) then
    raise exception using errcode = 'TF007', message = 'Only people in this project''s company can be added';
  end if;
  insert into public.project_members(project_id, user_id, role) values (p_project_id, p_user_id, member_role)
  on conflict (project_id, user_id) do update set role = excluded.role
  where public.project_members.role <> 'owner';
  return 'added';
end;
$$;

create function public.tf_set_project_role(p_project_id uuid, p_user_id uuid, p_role text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  new_role public.project_role := taskflow_private.check_project_role(p_role);
begin
  perform taskflow_private.lock_project(p_project_id, true);
  if exists (select 1 from public.projects p where p.id = p_project_id and p.owner_id = p_user_id) then
    raise exception using errcode = 'TF005', message = 'The owner must stay in the project';
  end if;
  update public.project_members set role = new_role where project_id = p_project_id and user_id = p_user_id;
  if not found then raise exception using errcode = 'TF001', message = 'This person is not in the project'; end if;
  -- Viewers cannot hold assignments.
  if new_role = 'viewer' then
    update public.tasks set assignee_id = null, assigned_by = null
    where project_id = p_project_id and assignee_id = p_user_id;
  end if;
end;
$$;

-- Review workflow fields ----------------------------------------------------------

alter table public.tasks
  add column assigned_by uuid references public.profiles(id) on delete set null,
  add column requires_submission boolean not null default false;

alter table public.task_activity drop constraint task_activity_kind_check;
alter table public.task_activity add constraint task_activity_kind_check check (kind in (
  'created', 'renamed', 'described', 'status', 'assigned', 'due', 'priority', 'moved',
  'commented', 'labeled', 'unlabeled', 'recurrence', 'repeated',
  'submitted', 'approved', 'returned', 'file_added', 'file_removed'
));

-- A task assigned by someone else goes through review before it is done.
create function taskflow_private.needs_review(p_task public.tasks) returns boolean
language sql immutable set search_path = '' as $$
  select p_task.assignee_id is not null and p_task.assigned_by is not null
    and p_task.assignee_id <> p_task.assigned_by;
$$;

create or replace function public.tf_update_task(p_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
  assignee uuid;
  assignee_role text;
  new_status public.task_status;
begin
  select * into task from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(task.project_id);
  select * into task from public.tasks t where t.id = p_id;
  if not found then raise exception using errcode = 'TF001', message = 'Task is unavailable'; end if;
  if jsonb_typeof(p_patch) is distinct from 'object' or p_patch - array[
    'title', 'description', 'assignee_id', 'priority', 'status', 'due_date', 'recurrence', 'requires_submission'
  ] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid task update';
  end if;

  if p_patch ? 'assignee_id' then
    assignee := (p_patch->>'assignee_id')::uuid;
    if assignee is not null then
      assignee_role := taskflow_private.project_role_for(task.project_id, assignee);
      if assignee_role is null then
        raise exception using errcode = 'TF003', message = 'Assign the task to someone in the project or its company';
      elsif assignee_role = 'viewer' then
        raise exception using errcode = 'TF003', message = 'Viewers cannot be assigned tasks';
      end if;
      -- Company colleagues join the project when they are given a task.
      insert into public.project_members(project_id, user_id, role) values (task.project_id, assignee, 'member')
      on conflict (project_id, user_id) do nothing;
    end if;
  end if;

  if p_patch ? 'status' then
    new_status := (p_patch->>'status')::public.task_status;
    if new_status = 'in_review' and task.status <> 'in_review' then
      raise exception using errcode = 'TF009', message = 'Use Submit for review';
    end if;
    if new_status = 'done' and task.status <> 'done' and taskflow_private.needs_review(task)
      and auth.uid() is distinct from task.assigned_by and not taskflow_private.is_owner(task.project_id) then
      raise exception using errcode = 'TF009', message = case when auth.uid() = task.assignee_id
        then 'Submit this task for review instead' else 'Only the person who assigned this task can approve it' end;
    end if;
  end if;
  if p_patch ? 'recurrence' and p_patch->>'recurrence' is not null and task.parent_task_id is not null then
    raise exception using errcode = '22023', message = 'Subtasks cannot repeat';
  end if;

  update public.tasks t set
    title = case when p_patch ? 'title' then btrim(p_patch->>'title') else t.title end,
    description = case when p_patch ? 'description' then coalesce(p_patch->>'description', '') else t.description end,
    assignee_id = case when p_patch ? 'assignee_id' then assignee else t.assignee_id end,
    assigned_by = case when p_patch ? 'assignee_id'
      then (case when assignee is null then null when assignee is distinct from t.assignee_id then auth.uid() else t.assigned_by end)
      else t.assigned_by end,
    priority = case when p_patch ? 'priority' then (p_patch->>'priority')::public.task_priority else t.priority end,
    status = case when p_patch ? 'status' then new_status else t.status end,
    due_date = case when p_patch ? 'due_date' then (p_patch->>'due_date')::date else t.due_date end,
    recurrence = case when p_patch ? 'recurrence' then nullif(p_patch->>'recurrence', '') else t.recurrence end,
    requires_submission = case when p_patch ? 'requires_submission'
      then coalesce((p_patch->>'requires_submission')::boolean, false) else t.requires_submission end
  where t.id = p_id;
end;
$$;

-- Files -------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit)
values ('task-files', 'task-files', false, 26214400)
on conflict (id) do nothing;

create table public.task_files (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null,
  task_id uuid not null,
  kind text not null check (kind in ('brief', 'submission')),
  name text not null check (char_length(name) between 1 and 255),
  path text not null unique,
  size_bytes bigint not null check (size_bytes between 0 and 26214400),
  mime_type text not null default 'application/octet-stream' check (char_length(mime_type) <= 255),
  uploaded_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  foreign key (project_id, task_id) references public.tasks(project_id, id) on delete cascade
);

create index task_files_by_task_idx on public.task_files(task_id, created_at);

alter table public.task_files enable row level security;
create policy task_files_read on public.task_files for select to authenticated
using (taskflow_private.is_member(project_id));
revoke all on table public.task_files from public, anon, authenticated;
grant select on table public.task_files to authenticated;

-- Stored objects live at <project id>/<task id>/<random>-<file name>.
create function taskflow_private.path_project(p_name text) returns uuid
language plpgsql immutable set search_path = '' as $$
begin
  return split_part(p_name, '/', 1)::uuid;
exception when others then
  return null;
end;
$$;

create policy task_files_download on storage.objects for select to authenticated
using (bucket_id = 'task-files' and taskflow_private.is_member(taskflow_private.path_project(name)));
create policy task_files_upload on storage.objects for insert to authenticated
with check (bucket_id = 'task-files' and taskflow_private.can_edit(taskflow_private.path_project(name)));
create policy task_files_remove on storage.objects for delete to authenticated
using (bucket_id = 'task-files' and (
  owner_id = (select auth.uid())::text or taskflow_private.is_owner(taskflow_private.path_project(name))
));

-- Records a file after the app has uploaded it to storage.
create function public.tf_add_file(
  p_task_id uuid, p_kind text, p_name text, p_path text, p_size bigint, p_mime text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
  file_id uuid;
begin
  select * into task from public.tasks t where t.id = p_task_id;
  perform taskflow_private.lock_project(task.project_id);
  if p_kind = 'submission' and auth.uid() is distinct from task.assignee_id then
    raise exception using errcode = '42501', message = 'Only the assignee can submit completed work';
  end if;
  if p_path is null or p_path not like task.project_id || '/' || task.id || '/%' or not exists (
    select 1 from storage.objects o where o.bucket_id = 'task-files' and o.name = p_path
  ) then
    raise exception using errcode = 'TF001', message = 'Upload the file before attaching it';
  end if;
  insert into public.task_files(project_id, task_id, kind, name, path, size_bytes, mime_type, uploaded_by)
  values (task.project_id, task.id, p_kind, btrim(p_name), p_path, p_size,
    coalesce(nullif(p_mime, ''), 'application/octet-stream'), auth.uid())
  returning id into file_id;
  perform taskflow_private.log_activity(task.project_id, task.id, 'file_added',
    jsonb_build_object('name', btrim(p_name), 'kind', p_kind));
  return file_id;
end;
$$;

-- Removes the record; the app deletes the stored object first.
create function public.tf_delete_file(p_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  file public.task_files;
begin
  select * into file from public.task_files f where f.id = p_id;
  perform taskflow_private.lock_project(file.project_id);
  if file.uploaded_by is distinct from auth.uid() and not taskflow_private.is_owner(file.project_id) then
    raise exception using errcode = '42501', message = 'Only the uploader or project owner can remove this file';
  end if;
  delete from public.task_files where id = p_id;
  perform taskflow_private.log_activity(file.project_id, file.task_id, 'file_removed',
    jsonb_build_object('name', file.name, 'kind', file.kind));
  return file.path;
end;
$$;

-- Submit and review ---------------------------------------------------------------

create function public.tf_submit_task(p_id uuid, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
begin
  select * into task from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(task.project_id);
  if auth.uid() is distinct from task.assignee_id then
    raise exception using errcode = '42501', message = 'Only the assignee can submit this task';
  end if;
  if task.status in ('in_review', 'done') then
    raise exception using errcode = 'TF001', message = 'This task is already submitted';
  end if;
  if task.requires_submission and not exists (
    select 1 from public.task_files f where f.task_id = p_id and f.kind = 'submission'
  ) then
    raise exception using errcode = 'TF010', message = 'Upload your completed file before submitting';
  end if;
  update public.tasks set status = 'in_review' where id = p_id;
  if nullif(btrim(p_note), '') is not null then
    insert into public.comments(task_id, author_id, body) values (p_id, auth.uid(), btrim(p_note));
  end if;
  perform taskflow_private.log_activity(task.project_id, p_id, 'submitted');
end;
$$;

create function public.tf_review_task(p_id uuid, p_approve boolean, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
begin
  select * into task from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(task.project_id);
  if auth.uid() is distinct from task.assigned_by and not taskflow_private.is_owner(task.project_id) then
    raise exception using errcode = '42501', message = 'Only the person who assigned this task can review it';
  end if;
  if task.status <> 'in_review' then
    raise exception using errcode = 'TF001', message = 'This task is not waiting for review';
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then
    raise exception using errcode = '22023', message = 'Say what needs to change';
  end if;
  update public.tasks set status = case when p_approve then 'done' else 'in_progress' end::public.task_status
  where id = p_id;
  if nullif(btrim(p_note), '') is not null then
    insert into public.comments(task_id, author_id, body) values (p_id, auth.uid(), btrim(p_note));
  end if;
  perform taskflow_private.log_activity(task.project_id, p_id, case when p_approve then 'approved' else 'returned' end);
end;
$$;

-- Live updates reach company colleagues too ----------------------------------------

create or replace function taskflow_private.notify_workspace() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  row_data jsonb;
  pid uuid;
  member_id uuid;
  profile_id uuid;
begin
  row_data := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  case tg_table_name
    when 'profiles' then
      profile_id := (row_data->>'id')::uuid;
      for member_id in
        select distinct teammate.user_id
        from public.project_members mine
        join public.project_members teammate on teammate.project_id = mine.project_id
        where mine.user_id = profile_id
        union select cm.user_id from public.company_members mine
          join public.company_members cm on cm.company_id = mine.company_id
          where mine.user_id = profile_id
        union select profile_id
      loop
        perform taskflow_private.notify_user(member_id);
      end loop;
      return null;
    when 'projects' then pid := (row_data->>'id')::uuid;
    when 'comments' then
      select t.project_id into pid from public.tasks t where t.id = (row_data->>'task_id')::uuid;
    else pid := (row_data->>'project_id')::uuid;
  end case;

  if tg_table_name = 'project_members' and tg_op = 'DELETE' then
    perform taskflow_private.notify_user((row_data->>'user_id')::uuid);
  end if;
  for member_id in
    select m.user_id from public.project_members m where m.project_id = pid
    union
    select cm.user_id from public.projects p
    join public.company_members cm on cm.company_id = p.company_id
    where p.id = pid
  loop
    perform taskflow_private.notify_user(member_id);
  end loop;
  return null;
end;
$$;

create trigger taskflow_notice_task_file after insert or delete on public.task_files
for each row execute function taskflow_private.notify_workspace();

-- Workspace snapshot ------------------------------------------------------------

create or replace function public.tf_workspace() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'profiles', coalesce((select jsonb_agg(p) from public.profiles p), '[]'::jsonb),
    'projects', coalesce((select jsonb_agg(p) from public.projects p), '[]'::jsonb),
    'project_members', coalesce((select jsonb_agg(m) from public.project_members m), '[]'::jsonb),
    'sections', coalesce((select jsonb_agg(s) from public.sections s), '[]'::jsonb),
    'tasks', coalesce((select jsonb_agg(t) from public.tasks t), '[]'::jsonb),
    'comments', coalesce((select jsonb_agg(c) from public.comments c), '[]'::jsonb),
    'project_invites', coalesce((select jsonb_agg(i) from public.project_invites i), '[]'::jsonb),
    'companies', coalesce((select jsonb_agg(c) from public.companies c), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(b) from public.branches b), '[]'::jsonb),
    'departments', coalesce((select jsonb_agg(d) from public.departments d), '[]'::jsonb),
    'company_members', coalesce((select jsonb_agg(m) from public.company_members m), '[]'::jsonb),
    'company_invites', coalesce((select jsonb_agg(i) from public.company_invites i), '[]'::jsonb),
    'company_invite_links', coalesce((select jsonb_agg(l) from public.company_invite_links l), '[]'::jsonb),
    'labels', coalesce((select jsonb_agg(l) from public.labels l), '[]'::jsonb),
    'task_labels', coalesce((select jsonb_agg(tl) from public.task_labels tl), '[]'::jsonb),
    'task_files', coalesce((select jsonb_agg(f) from public.task_files f), '[]'::jsonb)
  );
$$;

-- Privileges ------------------------------------------------------------------

revoke all on function taskflow_private.project_role_for(uuid, uuid), taskflow_private.can_edit(uuid),
  taskflow_private.lock_project_view(uuid), taskflow_private.check_project_role(text),
  taskflow_private.needs_review(public.tasks), taskflow_private.path_project(text)
from public, anon, authenticated;
grant execute on function taskflow_private.project_role_for(uuid, uuid), taskflow_private.can_edit(uuid),
  taskflow_private.path_project(text) to authenticated;

revoke all on function public.tf_invite_as(uuid, text, text), public.tf_add_project_member(uuid, uuid, text),
  public.tf_set_project_role(uuid, uuid, text), public.tf_add_file(uuid, text, text, text, bigint, text),
  public.tf_delete_file(uuid), public.tf_submit_task(uuid, text), public.tf_review_task(uuid, boolean, text)
from public, anon, authenticated;
grant execute on function public.tf_invite_as(uuid, text, text), public.tf_add_project_member(uuid, uuid, text),
  public.tf_set_project_role(uuid, uuid, text), public.tf_add_file(uuid, text, text, text, bigint, text),
  public.tf_delete_file(uuid), public.tf_submit_task(uuid, text), public.tf_review_task(uuid, boolean, text)
to authenticated;
