-- New Google accounts choose their own name in the app.
create or replace function taskflow_private.sync_account() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(new.email));
  invite record;
  photo text;
begin
  -- Email sign-ups type their name. Other providers (Google) leave it empty, so the
  -- app asks the person to choose one. Their photo is still used as a start.
  photo := btrim(coalesce(new.raw_user_meta_data->>'avatar_url', new.raw_user_meta_data->>'picture', ''));
  if char_length(photo) > 2048 or photo !~ '^https://[^/[:space:]]+' or photo ~ '[[:space:]]' then
    photo := null;
  end if;
  insert into public.profiles(id, full_name, avatar_url)
  values (
    new.id,
    case when coalesce(new.raw_app_meta_data->>'provider', 'email') = 'email'
      then left(btrim(coalesce(new.raw_user_meta_data->>'full_name', '')), 80)
      else '' end,
    photo
  )
  on conflict (id) do nothing;

  if normalized_email is null or new.email_confirmed_at is null then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  for invite in
    select i.project_id, i.role from public.project_invites i
    where i.email = normalized_email order by i.project_id
  loop
    perform 1 from public.projects p where p.id = invite.project_id for no key update;
    if found then
      delete from public.project_invites i where i.project_id = invite.project_id and i.email = normalized_email;
      if found then
        insert into public.project_members(project_id, user_id, role) values (invite.project_id, new.id, invite.role)
        on conflict (project_id, user_id) do nothing;
      end if;
    end if;
  end loop;
  return new;
end;
$$;

-- Profile photos uploaded from Edit profile. Photos are public links, like the
-- Google photos profiles already use; only the owner can add or remove theirs.
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp', 'image/gif'])
on conflict (id) do nothing;

create policy avatars_read_own on storage.objects for select to authenticated
using (bucket_id = 'avatars' and split_part(name, '/', 1) = (select auth.uid())::text);
create policy avatars_upload on storage.objects for insert to authenticated
with check (bucket_id = 'avatars' and split_part(name, '/', 1) = (select auth.uid())::text);
create policy avatars_remove on storage.objects for delete to authenticated
using (bucket_id = 'avatars' and split_part(name, '/', 1) = (select auth.uid())::text);
