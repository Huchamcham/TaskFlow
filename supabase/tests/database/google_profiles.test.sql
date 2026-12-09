begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(4);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('e0000000-0000-4000-8000-000000000001', 'google@profiles.test', now(),
   '{"name":"Layla Google","picture":"https://lh3.googleusercontent.com/a/photo=s96-c"}'),
  ('e0000000-0000-4000-8000-000000000002', 'odd@profiles.test', now(),
   '{"full_name":"Odd Photo","avatar_url":"javascript:alert(1)"}'),
  ('e0000000-0000-4000-8000-000000000003', 'plain@profiles.test', now(), '{"full_name":"Plain Email"}');

select is((select full_name from profiles where id = 'e0000000-0000-4000-8000-000000000001'),
  'Layla Google', 'Google names fill the profile');
select is((select avatar_url from profiles where id = 'e0000000-0000-4000-8000-000000000001'),
  'https://lh3.googleusercontent.com/a/photo=s96-c', 'Google photos fill the profile');
select is((select avatar_url from profiles where id = 'e0000000-0000-4000-8000-000000000002'),
  null, 'Photos that are not HTTPS links are ignored');
select is((select full_name from profiles where id = 'e0000000-0000-4000-8000-000000000003'),
  'Plain Email', 'Email sign-ups keep their name');

select * from finish();
rollback;
