begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(14);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('e0000000-0000-4000-8000-000000000001', 'planner@repeat.test', now(), '{"full_name":"Planner"}'),
  ('e0000000-0000-4000-8000-000000000002', 'outside@repeat.test', now(), '{"full_name":"Outside"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'e0000000-0000-4000-8000-000000000001';
do $$
declare
  pid uuid := tf_create_project('Routines', '');
  todo uuid := (select id from sections where project_id = pid and name = 'To Do');
  doing uuid := (select id from sections where project_id = pid and name = 'In Progress');
  task uuid := tf_add_task(pid, 'Send weekly report', todo, null);
  label uuid := tf_add_label(pid, 'Reports', 'teal');
begin
  perform set_config('t.project', pid::text, true);
  perform set_config('t.task', task::text, true);
  perform tf_set_task_labels(task, array[label]);
  perform tf_update_task(task, jsonb_build_object('title', 'Send the weekly report', 'priority', 'high',
    'due_date', '2026-12-07', 'recurrence', 'weekly'));
  perform tf_move_task(task, doing, null);
  perform tf_add_comment(task, 'Drafting now');
end $$;

select ok((select array_agg(kind order by id) from task_activity where task_id = current_setting('t.task')::uuid)
  @> array['created', 'labeled', 'renamed', 'priority', 'due', 'recurrence', 'moved', 'commented'],
  'Creating, labelling, editing, moving, and commenting are all recorded');
select is((select detail->>'to' from task_activity where task_id = current_setting('t.task')::uuid and kind = 'moved'),
  'In Progress', 'A move records the destination section');
select is((select actor_id from task_activity where task_id = current_setting('t.task')::uuid and kind = 'renamed'),
  'e0000000-0000-4000-8000-000000000001'::uuid, 'Each entry records who made the change');
select is(jsonb_array_length(tf_task_activity(current_setting('t.task')::uuid)) > 0, true,
  'Members can load a task''s activity');

-- Completing a weekly task creates next week's copy
do $$ begin
  perform tf_update_task(current_setting('t.task')::uuid, '{"status":"done"}');
end $$;
select is((select count(*) from tasks where project_id = current_setting('t.project')::uuid), 2::bigint,
  'Completing a recurring task creates the next one');
select is((select recurrence from tasks where id = current_setting('t.task')::uuid), null,
  'The completed task stops repeating');
select ok((select status = 'todo' and recurrence = 'weekly' and title = 'Send the weekly report' and priority = 'high'
  from tasks where project_id = current_setting('t.project')::uuid and id <> current_setting('t.task')::uuid),
  'The next task copies the title, priority, and rule, and starts open');
select ok((select due_date >= current_date and extract(isodow from due_date) = 1
  from tasks where project_id = current_setting('t.project')::uuid and id <> current_setting('t.task')::uuid),
  'An overdue weekly task moves to the next future Monday');
select is((select count(*) from task_labels tl join tasks t on t.id = tl.task_id
  where t.project_id = current_setting('t.project')::uuid and t.id <> current_setting('t.task')::uuid), 1::bigint,
  'The next task keeps the labels');
do $$ begin
  perform tf_update_task(current_setting('t.task')::uuid, '{"status":"todo"}');
  perform tf_update_task(current_setting('t.task')::uuid, '{"status":"done"}');
end $$;
select is((select count(*) from tasks where project_id = current_setting('t.project')::uuid), 2::bigint,
  'Reopening and completing again does not create duplicates');

reset role;
select is(taskflow_private.next_due('2026-12-11', 'weekdays'), '2026-12-14'::date, 'Weekdays skip the weekend');
select is(taskflow_private.next_due('2026-01-31', 'monthly'), '2026-02-28'::date, 'Monthly clamps to the month end');
set local role authenticated;

set local "request.jwt.claim.sub" = 'e0000000-0000-4000-8000-000000000002';
select is(jsonb_array_length(tf_task_activity(current_setting('t.task')::uuid)), 0, 'Outsiders see no activity');

set local "request.jwt.claim.sub" = 'e0000000-0000-4000-8000-000000000001';
select lives_ok($$select tf_delete_task(current_setting('t.task')::uuid)$$,
  'Deleting a labelled task with history works');

select * from finish();
rollback;
