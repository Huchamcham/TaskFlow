begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(24);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('b0000000-0000-4000-8000-000000000001', 'owner@taskflow.test', now(), '{"full_name":"Owner"}'),
  ('b0000000-0000-4000-8000-000000000002', 'member@taskflow.test', now(), '{"full_name":"Member"}'),
  ('b0000000-0000-4000-8000-000000000003', 'outsider@taskflow.test', now(), '{"full_name":"Outsider"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000001';
do $$ begin
  perform set_config('taskflow.test_project', tf_create_project('Release review', 'Local RLS test')::text, true);
end $$;

select is((select role::text from project_members where project_id = current_setting('taskflow.test_project')::uuid),
  'owner', 'Creating a project creates an owner membership');
select is((select count(*) from sections where project_id = current_setting('taskflow.test_project')::uuid),
  3::bigint, 'Creating a project adds three sections');
select is(tf_invite(current_setting('taskflow.test_project')::uuid, ' MEMBER@taskflow.test '),
  'added', 'The owner can add a verified account by normalized email');
select is(tf_invite(current_setting('taskflow.test_project')::uuid, 'member@taskflow.test'),
  'already_member', 'Inviting the same member twice is idempotent');
select is(tf_invite(current_setting('taskflow.test_project')::uuid, 'new@taskflow.test'),
  'pending', 'A new address is stored as a pending invitation');
select ok(not has_table_privilege('authenticated', 'public.tasks', 'INSERT'),
  'Task writes use the checked workspace API');

set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000003';
select is(jsonb_array_length(tf_workspace()->'projects'), 0, 'An outsider sees no project in the workspace API');
select is(jsonb_array_length(tf_workspace()->'profiles'), 1, 'An outsider sees their own profile only');

reset role;
insert into auth.users(id, email, raw_user_meta_data)
values ('b0000000-0000-4000-8000-000000000004', 'new@taskflow.test', '{"full_name":"New teammate"}');
set local role authenticated;
set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000004';
select is(jsonb_array_length(tf_workspace()->'projects'), 0, 'An unverified address cannot claim an invitation');
reset role;
update auth.users set email_confirmed_at = now() where id = 'b0000000-0000-4000-8000-000000000004';
set local role authenticated;
select is(jsonb_array_length(tf_workspace()->'projects'), 1, 'Email confirmation claims the matching invitation');

set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000001';
do $$ begin
  perform tf_invite(current_setting('taskflow.test_project')::uuid, 'pending@taskflow.test');
end $$;
set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000002';
select is(jsonb_array_length(tf_workspace()->'project_invites'), 0, 'Pending addresses are visible to the owner only');
select throws_ok($$select tf_update_project(current_setting('taskflow.test_project')::uuid, '{"name":"Changed"}')$$,
  '42501', 'Project role does not allow this action', 'A member cannot rename the project');

do $$
declare
  pid uuid := current_setting('taskflow.test_project')::uuid;
  source uuid := (select id from sections where project_id = pid and name = 'To Do');
  destination uuid := (select id from sections where project_id = pid and name = 'In Progress');
  card uuid := tf_add_task(pid, 'Release checklist', source, null);
  child uuid := tf_add_task(pid, 'Draft checklist', null, card);
  note uuid := tf_add_comment_with_mentions(card, 'First draft ready', array['b0000000-0000-4000-8000-000000000001'::uuid]);
begin
  perform set_config('taskflow.test_source', source::text, true);
  perform set_config('taskflow.test_destination', destination::text, true);
  perform set_config('taskflow.test_task', card::text, true);
  perform set_config('taskflow.test_subtask', child::text, true);
  perform set_config('taskflow.test_comment', note::text, true);
  perform tf_update_task(card, jsonb_build_object('status', 'done', 'assignee_id', auth.uid()));
end $$;

select is((select title from tasks where id = current_setting('taskflow.test_task')::uuid),
  'Release checklist', 'A project member can create a task');
select ok((select completed_at is not null and status = 'done' from tasks where id = current_setting('taskflow.test_task')::uuid),
  'Completion sets its timestamp in the database');
do $$ begin
  perform tf_update_task(current_setting('taskflow.test_task')::uuid, '{"status":"todo"}');
  perform tf_move_task(current_setting('taskflow.test_task')::uuid, current_setting('taskflow.test_destination')::uuid, null);
  perform tf_update_comment(current_setting('taskflow.test_comment')::uuid, 'Draft ready for review');
end $$;
select ok((select completed_at is null from tasks where id = current_setting('taskflow.test_task')::uuid),
  'Reopening clears the completion timestamp');
select ok((select section_id = current_setting('taskflow.test_destination')::uuid and status = 'todo'
  from tasks where id = current_setting('taskflow.test_task')::uuid), 'Moving a card preserves its status');
select is((select body from comments where id = current_setting('taskflow.test_comment')::uuid),
  'Draft ready for review', 'The comment author can edit their comment');
select ok((select mention_ids = array['b0000000-0000-4000-8000-000000000001'::uuid]
  from comments where id = current_setting('taskflow.test_comment')::uuid), 'Editing a comment preserves the mentioned teammate');

set local "request.jwt.claim.sub" = 'b0000000-0000-4000-8000-000000000001';
select throws_ok($$select tf_update_comment(current_setting('taskflow.test_comment')::uuid, 'Another edit')$$,
  '42501', 'Project access required', 'Even the owner cannot edit another author’s comment');
do $$ begin
  perform tf_remove_member(current_setting('taskflow.test_project')::uuid, 'b0000000-0000-4000-8000-000000000002');
  perform tf_delete_section(current_setting('taskflow.test_destination')::uuid);
end $$;
select ok((select assignee_id is null from tasks where id = current_setting('taskflow.test_task')::uuid),
  'Removing a member clears their assignment');
select is((select section_id from tasks where id = current_setting('taskflow.test_task')::uuid),
  current_setting('taskflow.test_source')::uuid, 'Deleting a section moves its cards');
do $$ begin
  perform tf_delete_section((select id from sections where project_id = current_setting('taskflow.test_project')::uuid and name = 'Done'));
end $$;
select throws_ok($$select tf_delete_section(current_setting('taskflow.test_source')::uuid)$$,
  'TF002', 'The last section cannot be deleted', 'A project always has a section');
select throws_ok($$select tf_add_task(current_setting('taskflow.test_project')::uuid, 'Second level', null,
  current_setting('taskflow.test_subtask')::uuid)$$, 'TF004', 'Choose a main task in this project', 'Subtasks stay one level deep');

do $$ begin
  perform tf_delete_project(current_setting('taskflow.test_project')::uuid);
end $$;
reset role;
set constraints all immediate;
select ok(not exists (select 1 from tasks where project_id = current_setting('taskflow.test_project')::uuid)
  and not exists (select 1 from comments where id = current_setting('taskflow.test_comment')::uuid),
  'Project deletion removes tasks and comments');

select * from finish();
rollback;
