begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('d0000000-0000-4000-8000-000000000001', 'lead@labels.test', now(), '{"full_name":"Lead"}'),
  ('d0000000-0000-4000-8000-000000000002', 'outside@labels.test', now(), '{"full_name":"Outside"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000001';
do $$
declare
  pid uuid := tf_create_project('Labels', '');
  other uuid := tf_create_project('Other', '');
  sid uuid := (select id from sections where project_id = pid order by position limit 1);
  task uuid := tf_add_task(pid, 'Fix login', sid, null);
begin
  perform set_config('t.project', pid::text, true);
  perform set_config('t.task', task::text, true);
  perform set_config('t.bug', tf_add_label(pid, 'Bug', 'red')::text, true);
  perform set_config('t.ui', tf_add_label(pid, 'UI', 'purple')::text, true);
  perform set_config('t.foreign', tf_add_label(other, 'Elsewhere', 'grey')::text, true);
end $$;

select is((select count(*) from labels where project_id = current_setting('t.project')::uuid), 2::bigint,
  'A member can create labels');
select throws_ok($$select tf_add_label(current_setting('t.project')::uuid, ' bug ', 'blue')$$,
  'TF008', 'A label with this name already exists', 'Label names are unique per project, ignoring case');
select throws_ok($$select tf_add_label(current_setting('t.project')::uuid, 'Chartreuse', 'chartreuse')$$,
  '23514', null, 'Only palette colours are accepted');

select lives_ok($$select tf_set_task_labels(current_setting('t.task')::uuid,
  array[current_setting('t.bug')::uuid, current_setting('t.ui')::uuid])$$, 'A task can carry several labels');
select is((select count(*) from task_labels where task_id = current_setting('t.task')::uuid), 2::bigint,
  'Both labels are attached');
select lives_ok($$select tf_set_task_labels(current_setting('t.task')::uuid, array[current_setting('t.ui')::uuid])$$,
  'Setting labels replaces the previous set');
select is((select array_agg(label_id) from task_labels where task_id = current_setting('t.task')::uuid),
  array[current_setting('t.ui')::uuid], 'Only the remaining label is attached');
select throws_ok($$select tf_set_task_labels(current_setting('t.task')::uuid, array[current_setting('t.foreign')::uuid])$$,
  'TF001', 'Choose labels from this project', 'Labels from another project are rejected');

set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000002';
select is(jsonb_array_length(tf_workspace()->'labels'), 0, 'Outsiders see no labels');

set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000001';
do $$ begin perform tf_delete_label(current_setting('t.ui')::uuid); end $$;
select is((select count(*) from task_labels where task_id = current_setting('t.task')::uuid), 0::bigint,
  'Deleting a label removes it from tasks');

select * from finish();
rollback;
