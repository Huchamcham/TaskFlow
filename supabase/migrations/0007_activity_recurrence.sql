-- Task activity history, and recurring tasks.

-- Activity ---------------------------------------------------------------------

create table public.task_activity (
  id bigint generated always as identity primary key,
  project_id uuid not null,
  task_id uuid not null,
  actor_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in (
    'created', 'renamed', 'described', 'status', 'assigned', 'due', 'priority', 'moved',
    'commented', 'labeled', 'unlabeled', 'recurrence', 'repeated'
  )),
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  foreign key (project_id, task_id) references public.tasks(project_id, id) on delete cascade
);

create index task_activity_by_task_idx on public.task_activity(task_id, created_at desc);

alter table public.task_activity enable row level security;
create policy task_activity_read on public.task_activity for select to authenticated
using (taskflow_private.is_member(project_id));
revoke all on table public.task_activity from public, anon, authenticated;
grant select on table public.task_activity to authenticated;

create function taskflow_private.log_activity(
  p_project_id uuid, p_task_id uuid, p_kind text, p_detail jsonb default '{}'::jsonb
) returns void language plpgsql set search_path = '' as $$
begin
  -- Rows removed along with a deleted task have nothing left to describe.
  if exists (select 1 from public.tasks t where t.id = p_task_id) then
    insert into public.task_activity(project_id, task_id, actor_id, kind, detail)
    values (p_project_id, p_task_id, auth.uid(), p_kind, coalesce(p_detail, '{}'::jsonb));
  end if;
end;
$$;

create function taskflow_private.track_task() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform taskflow_private.log_activity(new.project_id, new.id, 'created');
    return null;
  end if;
  if new.title is distinct from old.title then
    perform taskflow_private.log_activity(new.project_id, new.id, 'renamed',
      jsonb_build_object('from', old.title, 'to', new.title));
  end if;
  if new.description is distinct from old.description then
    perform taskflow_private.log_activity(new.project_id, new.id, 'described');
  end if;
  if new.status is distinct from old.status then
    perform taskflow_private.log_activity(new.project_id, new.id, 'status',
      jsonb_build_object('from', old.status, 'to', new.status));
  end if;
  if new.assignee_id is distinct from old.assignee_id then
    perform taskflow_private.log_activity(new.project_id, new.id, 'assigned',
      jsonb_build_object('from', old.assignee_id, 'to', new.assignee_id));
  end if;
  if new.due_date is distinct from old.due_date then
    perform taskflow_private.log_activity(new.project_id, new.id, 'due',
      jsonb_build_object('from', old.due_date, 'to', new.due_date));
  end if;
  if new.priority is distinct from old.priority then
    perform taskflow_private.log_activity(new.project_id, new.id, 'priority',
      jsonb_build_object('from', old.priority, 'to', new.priority));
  end if;
  if new.recurrence is distinct from old.recurrence and new.status <> 'done' then
    perform taskflow_private.log_activity(new.project_id, new.id, 'recurrence',
      jsonb_build_object('to', new.recurrence));
  end if;
  if new.section_id is distinct from old.section_id then
    perform taskflow_private.log_activity(new.project_id, new.id, 'moved', jsonb_build_object(
      'from', (select s.name from public.sections s where s.id = old.section_id),
      'to', (select s.name from public.sections s where s.id = new.section_id)));
  end if;
  return null;
end;
$$;

create function taskflow_private.track_comment() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.log_activity(
    (select t.project_id from public.tasks t where t.id = new.task_id), new.task_id, 'commented');
  return null;
end;
$$;

create function taskflow_private.track_label() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  link record;
begin
  if tg_op = 'DELETE' then link := old; else link := new; end if;
  perform taskflow_private.log_activity(link.project_id, link.task_id,
    case when tg_op = 'DELETE' then 'unlabeled' else 'labeled' end,
    jsonb_build_object('label', (select l.name from public.labels l where l.id = link.label_id)));
  return null;
end;
$$;

-- Recurring tasks ----------------------------------------------------------------

alter table public.tasks add column recurrence text
  check (recurrence in ('daily', 'weekdays', 'weekly', 'monthly', 'yearly'));

create function taskflow_private.next_due(p_from date, p_rule text) returns date
language plpgsql immutable set search_path = '' as $$
declare
  result date := case p_rule
    when 'daily' then p_from + 1
    when 'weekdays' then p_from + 1
    when 'weekly' then p_from + 7
    when 'monthly' then (p_from + interval '1 month')::date
    when 'yearly' then (p_from + interval '1 year')::date
  end;
begin
  if p_rule = 'weekdays' then
    while extract(isodow from result) > 5 loop result := result + 1; end loop;
  end if;
  return result;
end;
$$;

-- Completing a recurring task creates the next one. The rule moves to the new task, so
-- reopening and completing the old one again does not create duplicates.
create function taskflow_private.repeat_task() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  next_id uuid;
  next_due date;
begin
  if new.recurrence is null or new.parent_task_id is not null
    or new.status <> 'done' or old.status = 'done' then
    return null;
  end if;
  next_due := taskflow_private.next_due(coalesce(new.due_date, current_date), new.recurrence);
  while next_due < current_date loop
    next_due := taskflow_private.next_due(next_due, new.recurrence);
  end loop;

  insert into public.tasks(project_id, section_id, title, description, assignee_id, created_by,
    priority, due_date, recurrence, position)
  select new.project_id, new.section_id, new.title, new.description, new.assignee_id, auth.uid(),
    new.priority, next_due, new.recurrence, coalesce(max(t.position), 0) + 1000
  from public.tasks t where t.section_id = new.section_id
  returning id into next_id;

  insert into public.task_labels(project_id, task_id, label_id)
  select tl.project_id, next_id, tl.label_id from public.task_labels tl where tl.task_id = new.id;

  update public.tasks set recurrence = null where id = new.id;
  perform taskflow_private.log_activity(new.project_id, new.id, 'repeated',
    jsonb_build_object('next_task_id', next_id, 'due', next_due));
  return null;
end;
$$;

create trigger taskflow_track_task after insert or update on public.tasks
for each row execute function taskflow_private.track_task();
create trigger taskflow_track_comment after insert on public.comments
for each row execute function taskflow_private.track_comment();
create trigger taskflow_track_label after insert or delete on public.task_labels
for each row execute function taskflow_private.track_label();
create trigger taskflow_zrepeat_task after update of status on public.tasks
for each row execute function taskflow_private.repeat_task();

-- The recurrence rule is editable like any other task field.
create or replace function public.tf_update_task(p_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  assignee uuid;
begin
  select t.project_id into pid from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(pid);
  if jsonb_typeof(p_patch) is distinct from 'object' or
    p_patch - array['title', 'description', 'assignee_id', 'priority', 'status', 'due_date', 'recurrence'] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid task update';
  end if;
  assignee := (p_patch->>'assignee_id')::uuid;
  if assignee is not null and not exists (
    select 1 from public.project_members m where m.project_id = pid and m.user_id = assignee
  ) then
    raise exception using errcode = 'TF003', message = 'Assignee must be a project member';
  end if;
  if p_patch ? 'recurrence' and p_patch->>'recurrence' is not null
    and exists (select 1 from public.tasks t where t.id = p_id and t.parent_task_id is not null) then
    raise exception using errcode = '22023', message = 'Subtasks cannot repeat';
  end if;
  update public.tasks t set
    title = case when p_patch ? 'title' then btrim(p_patch->>'title') else t.title end,
    description = case when p_patch ? 'description' then coalesce(p_patch->>'description', '') else t.description end,
    assignee_id = case when p_patch ? 'assignee_id' then assignee else t.assignee_id end,
    priority = case when p_patch ? 'priority' then (p_patch->>'priority')::public.task_priority else t.priority end,
    status = case when p_patch ? 'status' then (p_patch->>'status')::public.task_status else t.status end,
    due_date = case when p_patch ? 'due_date' then (p_patch->>'due_date')::date else t.due_date end,
    recurrence = case when p_patch ? 'recurrence' then nullif(p_patch->>'recurrence', '') else t.recurrence end
  where t.id = p_id;
  if not found then raise exception using errcode = 'TF001', message = 'Task is unavailable'; end if;
end;
$$;

-- Activity is loaded on demand for one task, newest first.
create function public.tf_task_activity(p_task_id uuid) returns jsonb
language sql stable security invoker set search_path = '' as $$
  select coalesce(jsonb_agg(a order by a.created_at desc, a.id desc), '[]'::jsonb)
  from (select * from public.task_activity where task_id = p_task_id order by created_at desc, id desc limit 100) a;
$$;

revoke all on function taskflow_private.log_activity(uuid, uuid, text, jsonb), taskflow_private.track_task(),
  taskflow_private.track_comment(), taskflow_private.track_label(), taskflow_private.next_due(date, text),
  taskflow_private.repeat_task()
from public, anon, authenticated;
revoke all on function public.tf_task_activity(uuid) from public, anon, authenticated;
grant execute on function public.tf_task_activity(uuid) to authenticated;
