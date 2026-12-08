create function public.tf_workspace() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'profiles', coalesce((select jsonb_agg(p) from public.profiles p), '[]'::jsonb),
    'projects', coalesce((select jsonb_agg(p) from public.projects p), '[]'::jsonb),
    'project_members', coalesce((select jsonb_agg(m) from public.project_members m), '[]'::jsonb),
    'sections', coalesce((select jsonb_agg(s) from public.sections s), '[]'::jsonb),
    'tasks', coalesce((select jsonb_agg(t) from public.tasks t), '[]'::jsonb),
    'comments', coalesce((select jsonb_agg(c) from public.comments c), '[]'::jsonb),
    'project_invites', coalesce((select jsonb_agg(i) from public.project_invites i), '[]'::jsonb)
  );
$$;

-- Writers serialize per project so ordering, assignments, and membership stay consistent.
create function taskflow_private.lock_project(p_project_id uuid, p_require_owner boolean default false)
returns void language plpgsql set search_path = '' as $$
begin
  if auth.uid() is null or not taskflow_private.is_member(p_project_id) then
    raise exception using errcode = '42501', message = 'Project access required';
  end if;
  perform 1 from public.projects p where p.id = p_project_id for no key update;
  if not found or not taskflow_private.is_member(p_project_id)
    or (p_require_owner and not taskflow_private.is_owner(p_project_id)) then
    raise exception using errcode = '42501', message = 'Project role does not allow this action';
  end if;
end;
$$;

create function public.tf_create_project(p_name text, p_description text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  project_id uuid;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Sign in to create a project';
  end if;
  insert into public.projects(owner_id, name, description)
  values (auth.uid(), btrim(p_name), coalesce(p_description, '')) returning id into project_id;
  return project_id;
end;
$$;

create function public.tf_update_project(p_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project(p_id, true);
  if jsonb_typeof(p_patch) is distinct from 'object'
    or p_patch - array['name', 'description', 'is_archived'] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid project update';
  end if;
  update public.projects p set
    name = case when p_patch ? 'name' then btrim(p_patch->>'name') else p.name end,
    description = case when p_patch ? 'description' then coalesce(p_patch->>'description', '') else p.description end,
    is_archived = case when p_patch ? 'is_archived' then (p_patch->>'is_archived')::boolean else p.is_archived end
  where p.id = p_id;
end;
$$;

create function public.tf_delete_project(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project(p_id, true);
  delete from public.projects where id = p_id;
end;
$$;

create function public.tf_add_section(p_project_id uuid, p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  section_id uuid;
begin
  perform taskflow_private.lock_project(p_project_id);
  insert into public.sections(project_id, name, position)
  select p_project_id, btrim(p_name), coalesce(max(s.position), 0) + 1000
  from public.sections s where s.project_id = p_project_id returning id into section_id;
  return section_id;
end;
$$;

create function public.tf_rename_section(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project((select s.project_id from public.sections s where s.id = p_id));
  update public.sections set name = btrim(p_name) where id = p_id;
  if not found then raise exception using errcode = 'TF001', message = 'Section is unavailable'; end if;
end;
$$;

create function public.tf_shift_section(p_id uuid, p_direction integer) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  current_position double precision;
  sibling_id uuid;
  sibling_position double precision;
begin
  if p_direction is null or p_direction not in (-1, 1) then
    raise exception using errcode = '22023', message = 'Invalid section direction';
  end if;
  select s.project_id into pid from public.sections s where s.id = p_id;
  perform taskflow_private.lock_project(pid);
  select s.position into current_position from public.sections s where s.id = p_id;
  if not found then raise exception using errcode = 'TF001', message = 'Section is unavailable'; end if;

  select s.id, s.position into sibling_id, sibling_position
  from public.sections s
  where s.project_id = pid and (s.position - current_position) * p_direction > 0
  order by s.position * p_direction, s.id limit 1;
  if sibling_id is not null then
    update public.sections s set position = case when s.id = p_id then sibling_position else current_position end
    where s.id in (p_id, sibling_id);
  end if;
end;
$$;

create function public.tf_delete_section(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  destination uuid;
  last_position double precision;
begin
  select s.project_id into pid from public.sections s where s.id = p_id;
  perform taskflow_private.lock_project(pid);
  if not exists (select 1 from public.sections where id = p_id) then
    raise exception using errcode = 'TF001', message = 'Section is unavailable';
  end if;
  select s.id into destination from public.sections s
  where s.project_id = pid and s.id <> p_id order by s.position, s.id limit 1;
  if destination is null then
    raise exception using errcode = 'TF002', message = 'The last section cannot be deleted';
  end if;
  select coalesce(max(t.position), 0) into last_position from public.tasks t where t.section_id = destination;
  with moved as (
    select t.id, row_number() over (order by t.position, t.id) as rank
    from public.tasks t where t.section_id = p_id
  )
  update public.tasks t set section_id = destination, position = last_position + moved.rank * 1000
  from moved where t.id = moved.id;
  delete from public.sections where id = p_id;
end;
$$;

create function public.tf_add_task(p_project_id uuid, p_title text, p_section_id uuid, p_parent_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  task_id uuid;
  next_position double precision;
begin
  perform taskflow_private.lock_project(p_project_id);
  if p_parent_id is null then
    if not exists (select 1 from public.sections s where s.id = p_section_id and s.project_id = p_project_id) then
      raise exception using errcode = 'TF001', message = 'Choose a section in this project';
    end if;
    select coalesce(max(t.position), 0) + 1000 into next_position
    from public.tasks t where t.section_id = p_section_id;
  else
    if p_section_id is not null or not exists (
      select 1 from public.tasks t where t.id = p_parent_id and t.project_id = p_project_id and t.parent_task_id is null
    ) then
      raise exception using errcode = 'TF004', message = 'Choose a main task in this project';
    end if;
    select coalesce(max(t.position), 0) + 1000 into next_position
    from public.tasks t where t.parent_task_id = p_parent_id;
  end if;
  insert into public.tasks(project_id, section_id, parent_task_id, title, created_by, position)
  values (p_project_id, p_section_id, p_parent_id, btrim(p_title), auth.uid(), next_position)
  returning id into task_id;
  return task_id;
end;
$$;

create function public.tf_update_task(p_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  assignee uuid;
begin
  select t.project_id into pid from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(pid);
  if jsonb_typeof(p_patch) is distinct from 'object' or
    p_patch - array['title', 'description', 'assignee_id', 'priority', 'status', 'due_date'] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid task update';
  end if;
  assignee := (p_patch->>'assignee_id')::uuid;
  if assignee is not null and not exists (
    select 1 from public.project_members m where m.project_id = pid and m.user_id = assignee
  ) then
    raise exception using errcode = 'TF003', message = 'Assignee must be a project member';
  end if;
  update public.tasks t set
    title = case when p_patch ? 'title' then btrim(p_patch->>'title') else t.title end,
    description = case when p_patch ? 'description' then coalesce(p_patch->>'description', '') else t.description end,
    assignee_id = case when p_patch ? 'assignee_id' then assignee else t.assignee_id end,
    priority = case when p_patch ? 'priority' then (p_patch->>'priority')::public.task_priority else t.priority end,
    status = case when p_patch ? 'status' then (p_patch->>'status')::public.task_status else t.status end,
    due_date = case when p_patch ? 'due_date' then (p_patch->>'due_date')::date else t.due_date end
  where t.id = p_id;
  if not found then raise exception using errcode = 'TF001', message = 'Task is unavailable'; end if;
end;
$$;

create function public.tf_move_task(p_id uuid, p_section_id uuid, p_before_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  lower_position double precision;
  upper_position double precision;
  new_position double precision;
begin
  select t.project_id into pid from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(pid);
  if not exists (select 1 from public.tasks t where t.id = p_id and t.parent_task_id is null)
    or not exists (select 1 from public.sections s where s.id = p_section_id and s.project_id = pid) then
    raise exception using errcode = 'TF001', message = 'Choose a task and section in this project';
  end if;
  if p_before_id = p_id then return; end if;

  if p_before_id is null then
    select coalesce(max(t.position), 0) + 1000 into new_position
    from public.tasks t where t.section_id = p_section_id and t.id <> p_id;
  else
    for attempt in 1..2 loop
      select t.position into upper_position from public.tasks t where t.id = p_before_id and t.section_id = p_section_id;
      if not found then raise exception using errcode = 'TF001', message = 'The destination card moved'; end if;
      select t.position into lower_position from public.tasks t
      where t.section_id = p_section_id and t.id <> p_id and (t.position, t.id) < (upper_position, p_before_id)
      order by t.position desc, t.id desc limit 1;
      if lower_position is null or upper_position - lower_position >= 0.0001 then exit; end if;

      with ranked as (
        select t.id, row_number() over (order by t.position, t.id) as rank
        from public.tasks t where t.section_id = p_section_id
      )
      update public.tasks t set position = ranked.rank * 1000 from ranked where t.id = ranked.id;
    end loop;
    new_position := case when lower_position is null then upper_position - 1000
      else lower_position + (upper_position - lower_position) / 2 end;
  end if;
  update public.tasks set section_id = p_section_id, position = new_position where id = p_id;
end;
$$;

create function public.tf_delete_task(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project((select t.project_id from public.tasks t where t.id = p_id));
  delete from public.tasks where id = p_id;
end;
$$;

create function public.tf_add_comment(p_id uuid, p_body text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  comment_id uuid;
begin
  perform taskflow_private.lock_project((select t.project_id from public.tasks t where t.id = p_id));
  if not exists (select 1 from public.tasks where id = p_id) then
    raise exception using errcode = 'TF001', message = 'Task is unavailable';
  end if;
  insert into public.comments(task_id, author_id, body) values (p_id, auth.uid(), btrim(p_body))
  returning id into comment_id;
  return comment_id;
end;
$$;

create function taskflow_private.lock_comment_project(p_id uuid) returns void
language plpgsql set search_path = '' as $$
begin
  perform taskflow_private.lock_project((
    select t.project_id from public.comments c join public.tasks t on t.id = c.task_id
    where c.id = p_id and c.author_id = auth.uid()
  ));
end;
$$;

create function public.tf_update_comment(p_id uuid, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_comment_project(p_id);
  update public.comments c set body = btrim(p_body) where c.id = p_id and c.author_id = auth.uid();
  if not found then raise exception using errcode = 'TF001', message = 'Comment is unavailable'; end if;
end;
$$;

create function public.tf_delete_comment(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_comment_project(p_id);
  delete from public.comments c where c.id = p_id and c.author_id = auth.uid();
end;
$$;

create function public.tf_invite(p_project_id uuid, p_email text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(p_email));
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
    insert into public.project_members(project_id, user_id) values (p_project_id, target_user)
    on conflict (project_id, user_id) do nothing;
    if found then return 'added'; end if;
    return 'already_member';
  end if;

  insert into public.project_invites(project_id, email, invited_by)
  values (p_project_id, normalized_email, auth.uid()) on conflict (project_id, email) do nothing;
  return 'pending';
end;
$$;

create function public.tf_remove_member(p_project_id uuid, p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project(p_project_id);
  if p_user_id is distinct from auth.uid() and not taskflow_private.is_owner(p_project_id) then
    raise exception using errcode = '42501', message = 'Only the owner can remove teammates';
  end if;
  if exists (select 1 from public.projects p where p.id = p_project_id and p.owner_id = p_user_id) then
    raise exception using errcode = 'TF005', message = 'The owner must stay in the project';
  end if;
  delete from public.project_members m where m.project_id = p_project_id and m.user_id = p_user_id;
end;
$$;

create function public.tf_revoke_invite(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project((select i.project_id from public.project_invites i where i.id = p_id), true);
  delete from public.project_invites where id = p_id;
end;
$$;

create function public.tf_update_profile(p_name text, p_avatar_url text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception using errcode = '42501', message = 'Sign in to edit your profile'; end if;
  if coalesce(p_name, '') !~ '[^[:space:]]' then
    raise exception using errcode = '22023', message = 'Enter your name';
  end if;
  update public.profiles set full_name = btrim(p_name), avatar_url = nullif(btrim(p_avatar_url), '')
  where id = auth.uid();
end;
$$;

revoke all on function taskflow_private.lock_project(uuid, boolean), taskflow_private.lock_comment_project(uuid)
from public, anon, authenticated;

revoke all on function public.tf_workspace(), public.tf_create_project(text, text),
  public.tf_update_project(uuid, jsonb), public.tf_delete_project(uuid), public.tf_add_section(uuid, text),
  public.tf_rename_section(uuid, text), public.tf_shift_section(uuid, integer), public.tf_delete_section(uuid),
  public.tf_add_task(uuid, text, uuid, uuid), public.tf_update_task(uuid, jsonb), public.tf_move_task(uuid, uuid, uuid),
  public.tf_delete_task(uuid), public.tf_add_comment(uuid, text), public.tf_update_comment(uuid, text),
  public.tf_delete_comment(uuid), public.tf_invite(uuid, text), public.tf_remove_member(uuid, uuid),
  public.tf_revoke_invite(uuid), public.tf_update_profile(text, text)
from public, anon, authenticated;

grant execute on function public.tf_workspace(), public.tf_create_project(text, text),
  public.tf_update_project(uuid, jsonb), public.tf_delete_project(uuid), public.tf_add_section(uuid, text),
  public.tf_rename_section(uuid, text), public.tf_shift_section(uuid, integer), public.tf_delete_section(uuid),
  public.tf_add_task(uuid, text, uuid, uuid), public.tf_update_task(uuid, jsonb), public.tf_move_task(uuid, uuid, uuid),
  public.tf_delete_task(uuid), public.tf_add_comment(uuid, text), public.tf_update_comment(uuid, text),
  public.tf_delete_comment(uuid), public.tf_invite(uuid, text), public.tf_remove_member(uuid, uuid),
  public.tf_revoke_invite(uuid), public.tf_update_profile(text, text)
to authenticated;
