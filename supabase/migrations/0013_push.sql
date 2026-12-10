-- Push notifications. The database decides who hears about what and queues it in
-- push_outbox; the `push` Edge Function sends the queue through Firebase.

-- One row per phone. A phone belongs to the account that is active on it.
create table public.push_tokens (
  token text primary key check (char_length(token) between 10 and 4096),
  user_id uuid not null references public.profiles(id) on delete cascade,
  platform text not null default 'android' check (platform in ('android', 'ios')),
  updated_at timestamptz not null default now()
);
create index push_tokens_user_idx on public.push_tokens(user_id);
alter table public.push_tokens enable row level security;

create table public.push_outbox (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  body text not null,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  attempts int not null default 0,
  sent_at timestamptz
);
create index push_outbox_pending_idx on public.push_outbox(created_at) where sent_at is null;
alter table public.push_outbox enable row level security;
-- No policies: only security-definer functions and the service role touch these tables.

create function public.tf_register_push_token(p_token text, p_platform text default 'android')
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Sign in to turn on notifications';
  end if;
  insert into public.push_tokens(token, user_id, platform)
  values (btrim(p_token), auth.uid(), coalesce(nullif(p_platform, ''), 'android'))
  on conflict (token) do update set user_id = excluded.user_id, platform = excluded.platform, updated_at = now();
end;
$$;

create function public.tf_unregister_push_token(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from public.push_tokens where token = btrim(p_token) and user_id = auth.uid();
$$;

-- Queues one notification, unless it would go to the person who caused it.
create function taskflow_private.queue_push(
  p_user_id uuid, p_title text, p_body text, p_project_id uuid, p_task_id uuid
) returns bigint language plpgsql security definer set search_path = '' as $$
declare
  queued bigint;
begin
  if p_user_id is null or p_user_id = auth.uid() then return null; end if;
  insert into public.push_outbox(user_id, title, body, data)
  values (p_user_id, left(p_title, 120), left(p_body, 200),
    jsonb_build_object('project', p_project_id, 'task', p_task_id))
  returning id into queued;
  return queued;
end;
$$;

create function taskflow_private.actor_name() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(btrim(p.full_name), ''), 'Someone') from public.profiles p where p.id = auth.uid();
$$;

-- Assignments, submissions, and reviews come from the activity log.
create function taskflow_private.push_for_activity() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
  actor text := coalesce(taskflow_private.actor_name(), 'Someone');
  project text;
  recipient uuid;
  heading text;
  note text;
  last jsonb;
begin
  if new.kind not in ('assigned', 'submitted', 'approved', 'returned') then return null; end if;
  select * into task from public.tasks t where t.id = new.task_id;
  if not found then return null; end if;
  select p.name into project from public.projects p where p.id = task.project_id;
  if new.kind = 'assigned' then
    recipient := (new.detail->>'to')::uuid;
    heading := actor || ' assigned you a task';
  elsif new.kind = 'submitted' then
    recipient := task.assigned_by;
    heading := actor || ' submitted work for review';
  elsif new.kind = 'approved' then
    recipient := task.assignee_id;
    heading := actor || ' approved your work';
  else
    recipient := task.assignee_id;
    heading := actor || ' sent your work back';
  end if;
  if new.kind <> 'assigned' then
    -- A note sent with a submission or review is saved as a comment just before this.
    -- Fold it into this notification instead of sending two.
    last := nullif(current_setting('taskflow.last_comment', true), '')::jsonb;
    if last->>'task' = task.id::text and last->>'author' = auth.uid()::text then
      note := last->>'body';
      delete from public.push_outbox o
      where o.id = any(array(select jsonb_array_elements_text(last->'queued'))::bigint[])
        and o.user_id = recipient;
    end if;
    perform set_config('taskflow.last_comment', '', true);
  end if;
  perform taskflow_private.queue_push(recipient, heading,
    case when note is null then task.title || ' · ' || project else task.title || ': ' || note end,
    task.project_id, task.id);
  return null;
end;
$$;

create trigger taskflow_push_activity after insert on public.task_activity
for each row execute function taskflow_private.push_for_activity();

-- Comments reach the people mentioned, and the assignee if they were not mentioned.
create function taskflow_private.push_for_comment() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  task public.tasks;
  actor text := coalesce(taskflow_private.actor_name(), 'Someone');
  mentioned uuid;
  text_body text := regexp_replace(btrim(new.body), '\s+', ' ', 'g');
  queued bigint[] := '{}';
begin
  select * into task from public.tasks t where t.id = new.task_id;
  if not found then return null; end if;
  foreach mentioned in array coalesce(new.mention_ids, '{}') loop
    perform taskflow_private.queue_push(mentioned,
      actor || ' mentioned you on ' || task.title, text_body, task.project_id, task.id);
  end loop;
  if task.assignee_id is not null and not task.assignee_id = any(coalesce(new.mention_ids, '{}')) then
    queued := array_append(queued, taskflow_private.queue_push(task.assignee_id,
      actor || ' commented on ' || task.title, text_body, task.project_id, task.id));
  end if;
  -- Lets a submission or review in this same request reuse the comment as its note.
  perform set_config('taskflow.last_comment', jsonb_build_object(
    'task', task.id, 'author', auth.uid(), 'body', text_body,
    'queued', array_remove(queued, null))::text, true);
  return null;
end;
$$;

create trigger taskflow_push_comment after insert on public.comments
for each row execute function taskflow_private.push_for_comment();

-- Used by the push function (service role only). Claims a batch to send, with the
-- recipient's phones. A claim that is not finished within two minutes is retried.
create function public.tf_push_claim(p_limit int default 100)
returns table(id bigint, title text, body text, data jsonb, tokens text[])
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.push_outbox o where o.sent_at < now() - interval '7 days'
    or (o.sent_at is null and o.attempts >= 3 and o.created_at < now() - interval '7 days');
  return query
  with batch as (
    select o.id from public.push_outbox o
    where o.sent_at is null and o.attempts < 3
      and (o.claimed_at is null or o.claimed_at < now() - interval '2 minutes')
    order by o.id
    limit greatest(1, least(p_limit, 500))
    for update skip locked
  ), claimed as (
    update public.push_outbox o set claimed_at = now(), attempts = o.attempts + 1
    from batch where o.id = batch.id
    returning o.id, o.user_id, o.title, o.body, o.data
  )
  select c.id, c.title, c.body, c.data,
    coalesce(array(select t.token from public.push_tokens t where t.user_id = c.user_id), '{}')
  from claimed c order by c.id;
end;
$$;

create function public.tf_push_done(p_sent bigint[], p_dead_tokens text[]) returns void
language sql security definer set search_path = '' as $$
  update public.push_outbox set sent_at = now() where id = any(coalesce(p_sent, '{}'));
  delete from public.push_tokens where token = any(coalesce(p_dead_tokens, '{}'));
$$;

revoke all on function public.tf_register_push_token(text, text), public.tf_unregister_push_token(text),
  public.tf_push_claim(int), public.tf_push_done(bigint[], text[]),
  taskflow_private.queue_push(uuid, text, text, uuid, uuid), taskflow_private.actor_name(),
  taskflow_private.push_for_activity(), taskflow_private.push_for_comment()
from public, anon, authenticated;
grant execute on function public.tf_register_push_token(text, text), public.tf_unregister_push_token(text)
to authenticated;
grant execute on function public.tf_push_claim(int), public.tf_push_done(bigint[], text[]) to service_role;
