alter table public.comments add column mention_ids uuid[] not null default '{}';

create function public.tf_add_comment_with_mentions(p_id uuid, p_body text, p_mention_ids uuid[])
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  pid uuid;
  comment_id uuid;
begin
  select t.project_id into pid from public.tasks t where t.id = p_id;
  perform taskflow_private.lock_project(pid);
  if not exists (select 1 from public.tasks where id = p_id) then
    raise exception using errcode = 'TF001', message = 'Task is unavailable';
  end if;
  if exists (
    select 1 from unnest(p_mention_ids) as mention(user_id)
    where not exists (
      select 1 from public.project_members m where m.project_id = pid and m.user_id = mention.user_id
    )
  ) then
    raise exception using errcode = 'TF003', message = 'Only project members can be mentioned';
  end if;
  insert into public.comments(task_id, author_id, body, mention_ids)
  values (p_id, auth.uid(), btrim(p_body), array(select distinct id from unnest(p_mention_ids) as ids(id)))
  returning id into comment_id;
  return comment_id;
end;
$$;

revoke all on function public.tf_add_comment_with_mentions(uuid, text, uuid[]) from public, anon, authenticated;
grant execute on function public.tf_add_comment_with_mentions(uuid, text, uuid[]) to authenticated;
