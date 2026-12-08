-- Labels: coloured tags defined per project (for example Bug or Design) that tasks can carry.

create table public.labels (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 40 and name ~ '[^[:space:]]'),
  color text not null default 'blue'
    check (color in ('red', 'orange', 'yellow', 'green', 'teal', 'blue', 'purple', 'pink', 'grey')),
  created_at timestamptz not null default now(),
  unique (project_id, id)
);

create unique index labels_unique_name_idx on public.labels(project_id, lower(name));

create table public.task_labels (
  project_id uuid not null,
  task_id uuid not null,
  label_id uuid not null,
  primary key (task_id, label_id),
  foreign key (project_id, task_id) references public.tasks(project_id, id) on delete cascade,
  foreign key (project_id, label_id) references public.labels(project_id, id) on delete cascade
);

create index task_labels_by_label_idx on public.task_labels(label_id);

alter table public.labels enable row level security;
alter table public.task_labels enable row level security;

create policy labels_read on public.labels for select to authenticated
using (taskflow_private.is_member(project_id));
create policy task_labels_read on public.task_labels for select to authenticated
using (taskflow_private.is_member(project_id));

revoke all on table public.labels, public.task_labels from public, anon, authenticated;
grant select on table public.labels, public.task_labels to authenticated;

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
    'task_labels', coalesce((select jsonb_agg(tl) from public.task_labels tl), '[]'::jsonb)
  );
$$;

create function public.tf_add_label(p_project_id uuid, p_name text, p_color text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  label_id uuid;
begin
  perform taskflow_private.lock_project(p_project_id);
  if exists (select 1 from public.labels l where l.project_id = p_project_id and lower(l.name) = lower(btrim(p_name))) then
    raise exception using errcode = 'TF008', message = 'A label with this name already exists';
  end if;
  insert into public.labels(project_id, name, color)
  values (p_project_id, btrim(p_name), coalesce(nullif(p_color, ''), 'blue'))
  returning id into label_id;
  return label_id;
end;
$$;

create function public.tf_update_label(p_id uuid, p_name text, p_color text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid := (select l.project_id from public.labels l where l.id = p_id);
begin
  perform taskflow_private.lock_project(pid);
  if exists (select 1 from public.labels l
    where l.project_id = pid and l.id <> p_id and lower(l.name) = lower(btrim(p_name))) then
    raise exception using errcode = 'TF008', message = 'A label with this name already exists';
  end if;
  update public.labels set name = btrim(p_name), color = coalesce(nullif(p_color, ''), color) where id = p_id;
end;
$$;

create function public.tf_delete_label(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project((select l.project_id from public.labels l where l.id = p_id));
  delete from public.labels where id = p_id;
end;
$$;

-- Replaces a task's labels with the given set.
create function public.tf_set_task_labels(p_task_id uuid, p_label_ids uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid := (select t.project_id from public.tasks t where t.id = p_task_id);
begin
  perform taskflow_private.lock_project(pid);
  if exists (
    select 1 from unnest(coalesce(p_label_ids, '{}')) as wanted(id)
    where not exists (select 1 from public.labels l where l.id = wanted.id and l.project_id = pid)
  ) then
    raise exception using errcode = 'TF001', message = 'Choose labels from this project';
  end if;
  delete from public.task_labels tl
  where tl.task_id = p_task_id and not (tl.label_id = any(coalesce(p_label_ids, '{}')));
  insert into public.task_labels(project_id, task_id, label_id)
  select pid, p_task_id, wanted.id from unnest(coalesce(p_label_ids, '{}')) as wanted(id)
  on conflict do nothing;
end;
$$;

create trigger taskflow_notice_label after insert or update or delete on public.labels
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_task_label after insert or delete on public.task_labels
for each row execute function taskflow_private.notify_workspace();

revoke all on function public.tf_add_label(uuid, text, text), public.tf_update_label(uuid, text, text),
  public.tf_delete_label(uuid), public.tf_set_task_labels(uuid, uuid[])
from public, anon, authenticated;
grant execute on function public.tf_add_label(uuid, text, text), public.tf_update_label(uuid, text, text),
  public.tf_delete_label(uuid), public.tf_set_task_labels(uuid, uuid[])
to authenticated;
