begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(7);

insert into auth.users(id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data) values
  ('e0000000-0000-4000-8000-000000000001', 'google@profiles.test', now(), '{"provider":"google"}',
   '{"full_name":"Layla Google","picture":"https://lh3.googleusercontent.com/a/photo=s96-c"}'),
  ('e0000000-0000-4000-8000-000000000002', 'odd@profiles.test', now(), '{"provider":"google"}',
   '{"full_name":"Odd Photo","avatar_url":"javascript:alert(1)"}'),
  ('e0000000-0000-4000-8000-000000000003', 'plain@profiles.test', now(), '{"provider":"email"}',
   '{"full_name":"Plain Email"}');

select is((select full_name from profiles where id = 'e0000000-0000-4000-8000-000000000001'),
  '', 'Google accounts choose their own name in the app');
select is((select avatar_url from profiles where id = 'e0000000-0000-4000-8000-000000000001'),
  'https://lh3.googleusercontent.com/a/photo=s96-c', 'Google photos fill the profile');
select is((select avatar_url from profiles where id = 'e0000000-0000-4000-8000-000000000002'),
  null, 'Photos that are not HTTPS links are ignored');
select is((select full_name from profiles where id = 'e0000000-0000-4000-8000-000000000003'),
  'Plain Email', 'Email sign-ups keep their name');

set local role authenticated;
set local "request.jwt.claim.sub" = 'e0000000-0000-4000-8000-000000000001';
select lives_ok($$insert into storage.objects(bucket_id, name, owner_id)
  values ('avatars', 'e0000000-0000-4000-8000-000000000001/photo.jpg', 'e0000000-0000-4000-8000-000000000001')$$,
  'People can upload their own photo');
select throws_ok($$insert into storage.objects(bucket_id, name, owner_id)
  values ('avatars', 'e0000000-0000-4000-8000-000000000003/photo.jpg', 'e0000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'People cannot upload into someone else''s photo folder');
reset role;
-- Supabase blocks deleting straight from storage tables (files are removed through the
-- Storage API), so check the rule that limits removal to the photo's owner instead.
select ok(exists(
  select 1 from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and policyname = 'avatars_remove'
    and cmd = 'DELETE' and qual like '%split_part(name%auth.uid()%'
), 'Only the owner can remove their photo');

select * from finish();
rollback;
