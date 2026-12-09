begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(5);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('a1000000-0000-4000-8000-000000000001', 'asker@assistant.test', now(), '{"full_name":"Asker"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'a1000000-0000-4000-8000-000000000001';

select is(tf_assistant_remaining(), 30, 'Everyone starts the day with 30 messages');
select is(tf_assistant_spend(), 29, 'Each message spends one');
do $$ begin
  for i in 1..29 loop perform tf_assistant_spend(); end loop;
end $$;
select is(tf_assistant_remaining(), 0, 'The allowance can be used up');
select throws_ok($$select tf_assistant_spend()$$, 'TF011', null, 'A 31st message is refused');
select throws_ok($$select count(*) from taskflow_private.assistant_usage$$, '42501', null,
  'Usage records are private');

select * from finish();
rollback;
