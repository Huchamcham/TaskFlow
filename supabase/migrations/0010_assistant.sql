-- Daily allowance for the AI assistant. The assistant's server function spends one message
-- per request by calling tf_assistant_spend() as the signed-in person.

create table taskflow_private.assistant_usage (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day date not null,
  messages integer not null default 0 check (messages >= 0),
  primary key (user_id, day)
);

create function public.tf_assistant_spend() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  daily_limit constant integer := 30;
  used integer;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Sign in to use the assistant';
  end if;
  insert into taskflow_private.assistant_usage as u (user_id, day, messages)
  values (auth.uid(), current_date, 1)
  on conflict (user_id, day) do update set messages = u.messages + 1
  where u.messages < daily_limit
  returning messages into used;
  if used is null then
    raise exception using errcode = 'TF011',
      message = 'You have used today''s ' || daily_limit || ' assistant messages. Try again tomorrow';
  end if;
  return daily_limit - used;
end;
$$;

-- How many messages are left today, for showing in the app.
create function public.tf_assistant_remaining() returns integer
language sql stable security definer set search_path = '' as $$
  select 30 - coalesce((
    select u.messages from taskflow_private.assistant_usage u
    where u.user_id = (select auth.uid()) and u.day = current_date
  ), 0);
$$;

revoke all on table taskflow_private.assistant_usage from public, anon, authenticated;
revoke all on function public.tf_assistant_spend(), public.tf_assistant_remaining() from public, anon, authenticated;
grant execute on function public.tf_assistant_spend(), public.tf_assistant_remaining() to authenticated;
