-- Realtime signals carry no row contents. The app reloads through the RLS-protected API.
create policy taskflow_receive_workspace_changes on realtime.messages
for select to authenticated
using (extension = 'broadcast' and (select realtime.topic()) = 'workspace:' || (select auth.uid())::text);

create function taskflow_private.notify_user(p_user_id uuid) returns void
language plpgsql set search_path = '' as $$
begin
  if p_user_id is not null then
    perform realtime.send('{}'::jsonb, 'workspace_changed', 'workspace:' || p_user_id::text, true);
  end if;
end;
$$;

create function taskflow_private.notify_workspace() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  row_data jsonb;
  pid uuid;
  member_id uuid;
  profile_id uuid;
begin
  row_data := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  case tg_table_name
    when 'profiles' then
      profile_id := (row_data->>'id')::uuid;
      for member_id in
        select distinct teammate.user_id
        from public.project_members mine
        join public.project_members teammate on teammate.project_id = mine.project_id
        where mine.user_id = profile_id
        union select profile_id
      loop
        perform taskflow_private.notify_user(member_id);
      end loop;
      return null;
    when 'projects' then pid := (row_data->>'id')::uuid;
    when 'comments' then
      select t.project_id into pid from public.tasks t where t.id = (row_data->>'task_id')::uuid;
    else pid := (row_data->>'project_id')::uuid;
  end case;

  if tg_table_name = 'project_members' and tg_op = 'DELETE' then
    perform taskflow_private.notify_user((row_data->>'user_id')::uuid);
  end if;
  for member_id in select m.user_id from public.project_members m where m.project_id = pid loop
    perform taskflow_private.notify_user(member_id);
  end loop;
  return null;
end;
$$;

create trigger taskflow_notice_profile after update on public.profiles
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_project after update on public.projects
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_member after insert or delete on public.project_members
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_invite after insert or delete on public.project_invites
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_section after insert or update or delete on public.sections
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_task after insert or update or delete on public.tasks
for each row execute function taskflow_private.notify_workspace();
create trigger taskflow_notice_comment after insert or update or delete on public.comments
for each row execute function taskflow_private.notify_workspace();

revoke all on function taskflow_private.notify_user(uuid), taskflow_private.notify_workspace()
from public, anon, authenticated;
