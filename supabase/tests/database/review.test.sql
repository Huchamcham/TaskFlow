begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(26);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('f0000000-0000-4000-8000-000000000001', 'manager@review.test', now(), '{"full_name":"Manager"}'),
  ('f0000000-0000-4000-8000-000000000002', 'analyst@review.test', now(), '{"full_name":"Analyst"}'),
  ('f0000000-0000-4000-8000-000000000003', 'client@review.test', now(), '{"full_name":"Client"}'),
  ('f0000000-0000-4000-8000-000000000004', 'colleague@review.test', now(), '{"full_name":"Colleague"}');

set local role authenticated;

-- Manager owns a company project. Analyst and Colleague are in the company, not the project.
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000001';
do $$
declare
  cid uuid := tf_create_company('Acme');
  pid uuid := tf_create_project('Quarterly report', '');
begin
  perform tf_company_invite(cid, 'analyst@review.test', 'member');
  perform tf_company_invite(cid, 'colleague@review.test', 'member');
  perform tf_set_project_company(pid, cid, null, null);
  perform set_config('t.project', pid::text, true);
  perform set_config('t.todo', (select id from sections where project_id = pid and name = 'To Do')::text, true);
  perform tf_invite_as(pid, 'client@review.test', 'viewer');
end $$;

-- Company access
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000004';
select is(jsonb_array_length(tf_workspace()->'projects'), 1, 'Company colleagues see company projects');
select lives_ok($$select set_config('t.task', tf_add_task(current_setting('t.project')::uuid, 'Build the sales chart',
  current_setting('t.todo')::uuid, null)::text, true)$$, 'Company colleagues can add tasks without joining');
select lives_ok($$select tf_update_task(current_setting('t.task')::uuid,
  jsonb_build_object('assignee_id', 'f0000000-0000-4000-8000-000000000002', 'requires_submission', true))$$,
  'Company colleagues can assign anyone in the company');
select is((select role::text from project_members where project_id = current_setting('t.project')::uuid
  and user_id = 'f0000000-0000-4000-8000-000000000002'), 'member', 'The assignee joins the project');
select is((select assigned_by from tasks where id = current_setting('t.task')::uuid),
  'f0000000-0000-4000-8000-000000000004'::uuid, 'The task remembers who assigned it');
select throws_ok($$select tf_update_task(current_setting('t.task')::uuid,
  '{"assignee_id":"f0000000-0000-4000-8000-000000000003"}')$$, 'TF003', 'Viewers cannot be assigned tasks',
  'Viewers cannot be assigned');

-- Viewers
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000003';
select is(jsonb_array_length(tf_workspace()->'tasks'), 1, 'Viewers see the project''s tasks');
select throws_ok($$select tf_update_task(current_setting('t.task')::uuid, '{"title":"Changed"}')$$,
  '42501', 'Viewers can comment but not change tasks', 'Viewers cannot edit tasks');
select throws_ok($$select tf_add_task(current_setting('t.project')::uuid, 'Sneaky', current_setting('t.todo')::uuid, null)$$,
  '42501', 'Viewers can comment but not change tasks', 'Viewers cannot add tasks');
select lives_ok($$select tf_add_comment(current_setting('t.task')::uuid, 'Looking forward to this')$$,
  'Viewers can comment');
select ok(not taskflow_private.can_edit(current_setting('t.project')::uuid), 'Viewers have no edit rights');

-- Brief files: uploaded to storage, then recorded
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000004';
do $$ begin
  insert into storage.objects(bucket_id, name, owner_id)
  values ('task-files', current_setting('t.project') || '/' || current_setting('t.task') || '/a1-brief.pdf', auth.uid()::text);
  perform tf_add_file(current_setting('t.task')::uuid, 'brief', 'brief.pdf',
    current_setting('t.project') || '/' || current_setting('t.task') || '/a1-brief.pdf', 1200, 'application/pdf');
end $$;
select is((select count(*) from task_files where task_id = current_setting('t.task')::uuid and kind = 'brief'),
  1::bigint, 'An editor can attach a brief file');
select throws_ok($$select tf_add_file(current_setting('t.task')::uuid, 'brief', 'ghost.csv',
  current_setting('t.project') || '/' || current_setting('t.task') || '/missing.csv', 10, 'text/csv')$$,
  'TF001', 'Upload the file before attaching it', 'Only uploaded files can be recorded');

set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000003';
select is((select count(*) from storage.objects where bucket_id = 'task-files'), 1::bigint,
  'Viewers can download project files');
select throws_ok($$insert into storage.objects(bucket_id, name, owner_id) values ('task-files',
  current_setting('t.project') || '/' || current_setting('t.task') || '/v-x.txt', auth.uid()::text)$$,
  '42501', null, 'Viewers cannot upload files');

-- Submitting
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000002';
select throws_ok($$select tf_update_task(current_setting('t.task')::uuid, '{"status":"done"}')$$,
  'TF009', 'Submit this task for review instead', 'The assignee cannot mark it done directly');
select throws_ok($$select tf_submit_task(current_setting('t.task')::uuid, null)$$,
  'TF010', 'Upload your completed file before submitting', 'A required file must be uploaded first');
do $$ begin
  insert into storage.objects(bucket_id, name, owner_id)
  values ('task-files', current_setting('t.project') || '/' || current_setting('t.task') || '/b2-sales.csv', auth.uid()::text);
  perform tf_add_file(current_setting('t.task')::uuid, 'submission', 'sales.csv',
    current_setting('t.project') || '/' || current_setting('t.task') || '/b2-sales.csv', 5400, 'text/csv');
  perform tf_submit_task(current_setting('t.task')::uuid, 'Chart attached');
end $$;
select is((select status::text from tasks where id = current_setting('t.task')::uuid), 'in_review',
  'Submitting moves the task to review');

-- Only the assigner (or owner) reviews
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000002';
select throws_ok($$select tf_review_task(current_setting('t.task')::uuid, true, null)$$,
  '42501', 'Only the person who assigned this task can review it', 'The assignee cannot approve their own work');
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000004';
select throws_ok($$select tf_review_task(current_setting('t.task')::uuid, false, '  ')$$,
  '22023', 'Say what needs to change', 'Sending back needs a note');
do $$ begin perform tf_review_task(current_setting('t.task')::uuid, false, 'Please add Q3 numbers'); end $$;
select is((select status::text from tasks where id = current_setting('t.task')::uuid), 'in_progress',
  'Sending back reopens the task');
select ok(exists (select 1 from comments where task_id = current_setting('t.task')::uuid
  and body = 'Please add Q3 numbers'), 'The review note is posted as a comment');

set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000002';
do $$ begin perform tf_submit_task(current_setting('t.task')::uuid, null); end $$;
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000004';
do $$ begin perform tf_review_task(current_setting('t.task')::uuid, true, null); end $$;
select ok((select status = 'done' and completed_at is not null from tasks where id = current_setting('t.task')::uuid),
  'Approving completes the task');
select ok((select array_agg(kind) from task_activity where task_id = current_setting('t.task')::uuid)
  @> array['file_added', 'submitted', 'returned', 'approved'], 'Files and reviews appear in the history');

-- Owner changes the viewer to a member, and members leave
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000001';
do $$ begin perform tf_set_project_role(current_setting('t.project')::uuid, 'f0000000-0000-4000-8000-000000000003', 'member'); end $$;
set local "request.jwt.claim.sub" = 'f0000000-0000-4000-8000-000000000003';
select ok(taskflow_private.can_edit(current_setting('t.project')::uuid), 'A viewer promoted to member can edit');
select lives_ok($$select tf_remove_member(current_setting('t.project')::uuid, auth.uid())$$, 'Members can leave');

select * from finish();
rollback;
