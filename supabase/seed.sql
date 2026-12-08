-- Local development accounts. The hosted setup only applies migrations.
create extension if not exists pgcrypto with schema extensions;

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, recovery_token, email_change, email_change_token_new
)
select '00000000-0000-0000-0000-000000000000', id, 'authenticated', 'authenticated',
  email, extensions.crypt('TaskFlowDemo123!', extensions.gen_salt('bf')), now(),
  '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', name),
  now(), now(), '', '', '', ''
from (values
  ('a0000000-0000-4000-8000-000000000001'::uuid, 'alex@taskflow.example', 'Alex Rivera'),
  ('a0000000-0000-4000-8000-000000000002'::uuid, 'sam@taskflow.example', 'Sam Lee'),
  ('a0000000-0000-4000-8000-000000000003'::uuid, 'jules@taskflow.example', 'Jules Park')
) as demo(id, email, name)
on conflict (id) do nothing;

insert into auth.identities(provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
select u.id::text, u.id, jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true),
  'email', now(), now(), now()
from auth.users u where u.id in (
  'a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000003'
)
on conflict (provider_id, provider) do nothing;

insert into public.projects(id, owner_id, name, description)
values ('a1000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
  'Product launch', 'Prepare the announcement, release checklist, and creative assets.')
on conflict (id) do nothing;

insert into public.project_members(project_id, user_id)
values ('a1000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002')
on conflict (project_id, user_id) do nothing;

insert into public.tasks(id, project_id, section_id, title, description, assignee_id, created_by, status, priority, due_date, position)
select 'a2000000-0000-4000-8000-000000000001', s.project_id, s.id,
  'Draft launch announcement', 'Prepare an email and an in-app announcement for review.',
  'a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
  'in_progress', 'high', current_date + 1, 1000
from public.sections s where s.project_id = 'a1000000-0000-4000-8000-000000000001' and s.name = 'In Progress'
on conflict (id) do nothing;

insert into public.tasks(id, project_id, section_id, title, assignee_id, created_by, due_date, position)
select 'a2000000-0000-4000-8000-000000000002', s.project_id, s.id,
  'Schedule launch posts', 'a0000000-0000-4000-8000-000000000002',
  'a0000000-0000-4000-8000-000000000001', current_date + 3, 1000
from public.sections s where s.project_id = 'a1000000-0000-4000-8000-000000000001' and s.name = 'To Do'
on conflict (id) do nothing;

insert into public.comments(id, task_id, author_id, body)
values ('a3000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000001',
  'a0000000-0000-4000-8000-000000000002', 'I added the launch date to the brief.')
on conflict (id) do nothing;
