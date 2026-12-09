-- Accounts created with Google sign-in start with their Google name and photo.
create or replace function taskflow_private.sync_account() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(new.email));
  invite record;
  photo text;
begin
  -- Google sends full_name or name, and a photo as avatar_url or picture.
  photo := btrim(coalesce(new.raw_user_meta_data->>'avatar_url', new.raw_user_meta_data->>'picture', ''));
  if char_length(photo) > 2048 or photo !~ '^https://[^/[:space:]]+' or photo ~ '[[:space:]]' then
    photo := null;
  end if;
  insert into public.profiles(id, full_name, avatar_url)
  values (
    new.id,
    left(btrim(coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', '')), 80),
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
