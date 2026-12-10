begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(14);

insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data) values
  ('d0000000-0000-4000-8000-000000000001', 'lead@push.test', now(), '{"full_name":"Lead"}'),
  ('d0000000-0000-4000-8000-000000000002', 'maker@push.test', now(), '{"full_name":"Maker"}'),
  ('d0000000-0000-4000-8000-000000000003', 'helper@push.test', now(), '{"full_name":"Helper"}');

set local role authenticated;
set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000001';
do $$
declare
  cid uuid := tf_create_company('Push Co');
  pid uuid := tf_create_project('Launch', '');
  tid uuid;
begin
  perform tf_company_invite(cid, 'maker@push.test', 'member');
  perform tf_company_invite(cid, 'helper@push.test', 'member');
  perform tf_set_project_company(pid, cid, null, null);
  tid := tf_add_task(pid, 'Write the post',
    (select id from sections where project_id = pid and name = 'To Do'), null);
  perform set_config('t.task', tid::text, true);
  perform tf_update_task(tid, jsonb_build_object('assignee_id', 'd0000000-0000-4000-8000-000000000002'));
  perform tf_register_push_token('lead-phone-token-123', 'android');
end $$;

reset role;
select is((select title from push_outbox where user_id = 'd0000000-0000-4000-8000-000000000002'),
  'Lead assigned you a task', 'Assigning someone notifies them');
select is((select body from push_outbox where user_id = 'd0000000-0000-4000-8000-000000000002'),
  'Write the post · Launch', 'The notification names the task and project');

set local role authenticated;
set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000002';
select lives_ok($$select tf_register_push_token('maker-phone-token-456')$$, 'People can register their phone');
select lives_ok($$select tf_add_comment_with_mentions(current_setting('t.task')::uuid, 'Can you  check
  the intro?', array['d0000000-0000-4000-8000-000000000003'::uuid])$$, 'The assignee comments with a mention');
select lives_ok($$select tf_submit_task(current_setting('t.task')::uuid, 'Ready')$$, 'The assignee submits');
select throws_ok($$select tf_push_claim(10)$$, '42501', null, 'Apps cannot read the push queue');

set local "request.jwt.claim.sub" = 'd0000000-0000-4000-8000-000000000001';
select lives_ok($$select tf_review_task(current_setting('t.task')::uuid, false, 'Shorter please')$$,
  'The lead sends the work back');
select lives_ok($$select tf_add_comment(current_setting('t.task')::uuid, 'See my note')$$, 'The lead comments');

reset role;
select results_eq(
  $$select user_id::text, title, body from push_outbox where user_id::text like 'd0000000%' order by id$$,
  $$values
    ('d0000000-0000-4000-8000-000000000002', 'Lead assigned you a task', 'Write the post · Launch'),
    ('d0000000-0000-4000-8000-000000000003', 'Maker mentioned you on Write the post', 'Can you check the intro?'),
    ('d0000000-0000-4000-8000-000000000001', 'Maker submitted work for review', 'Write the post: Ready'),
    ('d0000000-0000-4000-8000-000000000002', 'Lead sent your work back', 'Write the post: Shorter please'),
    ('d0000000-0000-4000-8000-000000000002', 'Lead commented on Write the post', 'See my note')$$,
  'Each event reaches the right person once, and nobody hears about their own actions');
select is((select body from push_outbox where user_id = 'd0000000-0000-4000-8000-000000000003'),
  'Can you check the intro?', 'Comment text is tidied for the notification');

set local role service_role;
create temp table first_claim as select * from tf_push_claim(500);
create temp table second_claim as select * from tf_push_claim(500);
select tf_push_done((select array_agg(id) from first_claim), array['lead-phone-token-123']);
reset role;
select is((select array_agg(tokens[1] order by id) from first_claim where cardinality(tokens) > 0),
  array['maker-phone-token-456', 'lead-phone-token-123', 'maker-phone-token-456', 'maker-phone-token-456'],
  'The push function gets each person''s phones');
select is((select count(*)::int from second_claim), 0, 'Claimed notifications are not sent twice');
select is((select count(*)::int from push_outbox where sent_at is null), 0, 'Sent notifications are marked');
select is((select count(*)::int from push_tokens), 1, 'Phones Firebase no longer knows are removed');

select * from finish();
rollback;
