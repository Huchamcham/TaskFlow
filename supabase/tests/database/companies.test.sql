begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(30);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('c0000000-0000-4000-8000-000000000001', 'boss@company.test', now(), '{"full_name":"Boss"}'),
  ('c0000000-0000-4000-8000-000000000002', 'admin@company.test', now(), '{"full_name":"Admin"}'),
  ('c0000000-0000-4000-8000-000000000003', 'staff@company.test', now(), '{"full_name":"Staff"}'),
  ('c0000000-0000-4000-8000-000000000004', 'stranger@company.test', now(), '{"full_name":"Stranger"}'),
  ('c0000000-0000-4000-8000-000000000005', 'linked@company.test', now(), '{"full_name":"Linked"}');

set local role authenticated;

-- Owner creates the company, a branch, a department, and invites people
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000001';
do $$
declare
  cid uuid := tf_create_company('Northwind');
begin
  perform set_config('t.company', cid::text, true);
  perform set_config('t.riyadh', tf_add_branch(cid, 'Riyadh', 'Saudi Arabia')::text, true);
  perform set_config('t.kl', tf_add_branch(cid, 'Kuala Lumpur', 'Malaysia')::text, true);
  perform set_config('t.eng', tf_add_department(cid, 'Engineering')::text, true);
end $$;

select is((select role::text from company_members where company_id = current_setting('t.company')::uuid
  and user_id = auth.uid()), 'owner', 'Creating a company makes the creator its owner');
select is(tf_company_invite(current_setting('t.company')::uuid, 'ADMIN@company.test ', 'admin'), 'added',
  'The owner can add an existing account as admin');
select is(tf_company_invite(current_setting('t.company')::uuid, 'staff@company.test', 'member'), 'added',
  'The owner can add an existing account as member');
select is(tf_company_invite(current_setting('t.company')::uuid, 'future@company.test', null), 'pending',
  'A new address is saved as a pending company invitation');
select throws_ok($$select tf_company_invite(current_setting('t.company')::uuid, 'x@company.test', 'owner')$$,
  '22023', 'Choose the admin or member role', 'Nobody can be invited as owner');
select ok(not has_table_privilege('authenticated', 'public.company_members', 'INSERT'),
  'Company writes go through the checked API');

-- Admin powers and limits
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000002';
select throws_ok($$select tf_company_invite(current_setting('t.company')::uuid, 'y@company.test', 'admin')$$,
  '42501', 'Only the company owner can make admins', 'Admins cannot create other admins');
select lives_ok($$select tf_update_company_member(current_setting('t.company')::uuid,
  'c0000000-0000-4000-8000-000000000003',
  jsonb_build_object('branch_id', current_setting('t.kl'), 'department_id', current_setting('t.eng'), 'job_title', 'Designer'))$$,
  'An admin can place a member in a branch and department');
select throws_ok($$select tf_update_company_member(current_setting('t.company')::uuid,
  'c0000000-0000-4000-8000-000000000003', '{"role":"admin"}')$$,
  '42501', 'Only the company owner can change roles', 'Admins cannot change roles');
select throws_ok($$select tf_remove_company_member(current_setting('t.company')::uuid,
  'c0000000-0000-4000-8000-000000000001')$$,
  'TF005', 'The company owner must stay in the company', 'The owner cannot be removed');
select is((select count(*) from company_invites where company_id = current_setting('t.company')::uuid),
  1::bigint, 'Admins can see pending invitations');

-- Member view
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000003';
select is((select branch_id from company_members where user_id = auth.uid()),
  current_setting('t.kl')::uuid, 'The member is placed in the Kuala Lumpur branch');
select is((select count(*) from company_invites), 0::bigint, 'Members cannot see pending invitations');
select is((select count(*) from company_invite_links), 0::bigint, 'Members cannot see invite codes');
select is(jsonb_array_length(tf_workspace()->'company_members'), 3, 'Members see everyone in the company');
select is((select count(*) from profiles), 3::bigint, 'Company teammates can see each other''s profiles');
select lives_ok($$select tf_update_company_member(current_setting('t.company')::uuid, auth.uid(),
  jsonb_build_object('branch_id', current_setting('t.riyadh')))$$, 'A member can change their own branch');
select throws_ok($$select tf_update_company_member(current_setting('t.company')::uuid,
  'c0000000-0000-4000-8000-000000000002', '{"job_title":"Intern"}')$$,
  '42501', 'Company role does not allow this action', 'A member cannot edit someone else');
select throws_ok($$select tf_add_branch(current_setting('t.company')::uuid, 'Dubai', '')$$,
  '42501', 'Company role does not allow this action', 'A member cannot add branches');

-- Outsider sees nothing and cannot act
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000004';
select is(jsonb_array_length(tf_workspace()->'companies'), 0, 'An outsider sees no company');
select throws_ok($$select tf_add_department(current_setting('t.company')::uuid, 'Sales')$$,
  '42501', 'Company access required', 'An outsider cannot change the company');

-- Invite codes
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000001';
do $$ begin
  perform set_config('t.code', tf_create_company_link(current_setting('t.company')::uuid, 'member', 7), true);
end $$;
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000005';
select is(tf_join_company(current_setting('t.code')), current_setting('t.company')::uuid,
  'Anyone signed in can join with a valid invite code');
select is((select role::text from company_members where user_id = auth.uid()), 'member',
  'The code grants its role');
select throws_ok($$select tf_join_company('not-a-real-code-at-all')$$, 'TF006',
  'This invite code is invalid or has expired', 'An unknown code is rejected');

-- Email invitation claimed on confirmation
reset role;
insert into auth.users(id, email, raw_user_meta_data)
values ('c0000000-0000-4000-8000-000000000006', 'future@company.test', '{"full_name":"Future"}');
update auth.users set email_confirmed_at = now() where id = 'c0000000-0000-4000-8000-000000000006';
set local role authenticated;
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000006';
select is(jsonb_array_length(tf_workspace()->'companies'), 1, 'Confirming the email claims the company invitation');

-- Company projects
set local "request.jwt.claim.sub" = 'c0000000-0000-4000-8000-000000000001';
do $$
declare
  pid uuid := tf_create_project('Store opening', '');
begin
  perform set_config('t.project', pid::text, true);
  perform tf_set_project_company(pid, current_setting('t.company')::uuid, current_setting('t.riyadh')::uuid, null);
  perform tf_add_project_member(pid, 'c0000000-0000-4000-8000-000000000003');
end $$;
select is((select branch_id from projects where id = current_setting('t.project')::uuid),
  current_setting('t.riyadh')::uuid, 'A project can belong to a company branch');
select throws_ok($$select tf_add_project_member(current_setting('t.project')::uuid,
  'c0000000-0000-4000-8000-000000000004')$$, 'TF007',
  'Only people in this project''s company can be added', 'Only company people can be added directly');
do $$ begin
  perform tf_remove_company_member(current_setting('t.company')::uuid, 'c0000000-0000-4000-8000-000000000003');
end $$;
select ok(not exists (select 1 from project_members where project_id = current_setting('t.project')::uuid
  and user_id = 'c0000000-0000-4000-8000-000000000003'), 'Leaving a company removes access to its projects');
do $$ begin
  perform tf_delete_branch(current_setting('t.riyadh')::uuid);
end $$;
select ok((select branch_id is null and company_id is not null from projects where id = current_setting('t.project')::uuid),
  'Deleting a branch keeps the project in the company');
do $$ begin
  perform tf_delete_company(current_setting('t.company')::uuid);
end $$;
select ok((select company_id is null from projects where id = current_setting('t.project')::uuid),
  'Deleting a company keeps its projects as personal projects');

select * from finish();
rollback;
