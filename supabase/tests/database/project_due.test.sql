begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(5);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('c1000000-0000-4000-8000-000000000001', 'owner@due.test', now(), '{"full_name":"Owner"}'),
  ('c1000000-0000-4000-8000-000000000002', 'outsider@due.test', now(), '{"full_name":"Outsider"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'c1000000-0000-4000-8000-000000000001';
select set_config('t.project', tf_create_project('Launch', '')::text, true);

select lives_ok($$select tf_update_project(current_setting('t.project')::uuid, '{"due_date":"2027-01-15"}')$$,
  'Owners can set a due date');
select is((select (p->>'due_date') from jsonb_array_elements(tf_workspace()->'projects') p
  where p->>'id' = current_setting('t.project')), '2027-01-15', 'The workspace includes the due date');
select lives_ok($$select tf_update_project(current_setting('t.project')::uuid, '{"due_date":null}')$$,
  'The due date can be cleared');
select is((select due_date from projects where id = current_setting('t.project')::uuid), null, 'Cleared');

set local "request.jwt.claim.sub" = 'c1000000-0000-4000-8000-000000000002';
select throws_ok($$select tf_update_project(current_setting('t.project')::uuid, '{"due_date":"2027-01-15"}')$$,
  '42501', null, 'People outside the project cannot change it');

select * from finish();
rollback;
