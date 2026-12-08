-- Companies: optional organizations with branches (locations or regions), departments,
-- Owner/Admin/Member roles, email invitations, and shareable invite codes.
-- Projects can optionally belong to a company, and to one of its branches or departments.

create type public.company_role as enum ('owner', 'admin', 'member');

create table public.companies (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  name text not null check (char_length(name) between 1 and 80 and name ~ '[^[:space:]]'),
  created_at timestamptz not null default now()
);

create table public.branches (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80 and name ~ '[^[:space:]]'),
  location text not null default '' check (char_length(location) <= 120),
  created_at timestamptz not null default now(),
  unique (company_id, id)
);

create table public.departments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80 and name ~ '[^[:space:]]'),
  created_at timestamptz not null default now(),
  unique (company_id, id)
);

create table public.company_members (
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.company_role not null default 'member',
  branch_id uuid,
  department_id uuid,
  job_title text not null default '' check (char_length(job_title) <= 80),
  joined_at timestamptz not null default now(),
  primary key (company_id, user_id),
  foreign key (company_id, branch_id) references public.branches(company_id, id) on delete set null (branch_id),
  foreign key (company_id, department_id) references public.departments(company_id, id) on delete set null (department_id)
);

create unique index company_one_owner_idx on public.company_members(company_id) where role = 'owner';
create index company_members_by_user_idx on public.company_members(user_id, company_id);
create index branches_by_company_idx on public.branches(company_id, name);
create index departments_by_company_idx on public.departments(company_id, name);

create table public.company_invites (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  email text not null check (
    email = lower(btrim(email)) and char_length(email) <= 254
    and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
  ),
  role public.company_role not null default 'member' check (role <> 'owner'),
  invited_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (company_id, email)
);

create index company_invites_by_email_idx on public.company_invites(email, company_id);

create table public.company_invite_links (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Za-z0-9_-]{12,32}$'),
  role public.company_role not null default 'member' check (role <> 'owner'),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz,
  uses integer not null default 0
);

alter table public.projects
  add column company_id uuid references public.companies(id) on delete set null,
  add column branch_id uuid,
  add column department_id uuid,
  add constraint projects_company_parts check (company_id is not null or (branch_id is null and department_id is null)),
  add constraint projects_branch_fk foreign key (company_id, branch_id)
    references public.branches(company_id, id) on delete set null (branch_id),
  add constraint projects_department_fk foreign key (company_id, department_id)
    references public.departments(company_id, id) on delete set null (department_id);

create index projects_by_company_idx on public.projects(company_id);

-- Access helpers --------------------------------------------------------------

create function taskflow_private.company_role_of(p_company_id uuid) returns public.company_role
language sql stable security definer set search_path = '' as $$
  select m.role from public.company_members m
  where m.company_id = p_company_id and m.user_id = (select auth.uid());
$$;

create function taskflow_private.is_company_member(p_company_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select taskflow_private.company_role_of(p_company_id) is not null;
$$;

create function taskflow_private.is_company_admin(p_company_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(taskflow_private.company_role_of(p_company_id) in ('owner', 'admin'), false);
$$;

-- Company teammates can see each other's names and avatars.
create or replace function taskflow_private.can_read_profile(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_user_id = (select auth.uid()) or exists (
    select 1
    from public.project_members viewer
    join public.project_members teammate on teammate.project_id = viewer.project_id
    where viewer.user_id = (select auth.uid()) and teammate.user_id = p_user_id
  ) or exists (
    select 1
    from public.company_members viewer
    join public.company_members teammate on teammate.company_id = viewer.company_id
    where viewer.user_id = (select auth.uid()) and teammate.user_id = p_user_id
  );
$$;

-- Writers serialize per company, like projects.
create function taskflow_private.lock_company(p_company_id uuid, p_require_admin boolean default false)
returns void language plpgsql set search_path = '' as $$
begin
  if auth.uid() is null or not taskflow_private.is_company_member(p_company_id) then
    raise exception using errcode = '42501', message = 'Company access required';
  end if;
  perform 1 from public.companies c where c.id = p_company_id for no key update;
  if not found or not taskflow_private.is_company_member(p_company_id)
    or (p_require_admin and not taskflow_private.is_company_admin(p_company_id)) then
    raise exception using errcode = '42501', message = 'Company role does not allow this action';
  end if;
end;
$$;

-- Row Level Security ----------------------------------------------------------

alter table public.companies enable row level security;
alter table public.branches enable row level security;
alter table public.departments enable row level security;
alter table public.company_members enable row level security;
alter table public.company_invites enable row level security;
alter table public.company_invite_links enable row level security;

create policy companies_read on public.companies for select to authenticated
using (taskflow_private.is_company_member(id));
create policy branches_read on public.branches for select to authenticated
using (taskflow_private.is_company_member(company_id));
create policy departments_read on public.departments for select to authenticated
using (taskflow_private.is_company_member(company_id));
create policy company_members_read on public.company_members for select to authenticated
using (taskflow_private.is_company_member(company_id));
create policy company_invites_read on public.company_invites for select to authenticated
using (taskflow_private.is_company_admin(company_id));
create policy company_links_read on public.company_invite_links for select to authenticated
using (taskflow_private.is_company_admin(company_id));

revoke all on table public.companies, public.branches, public.departments, public.company_members,
  public.company_invites, public.company_invite_links from public, anon, authenticated;
grant select on table public.companies, public.branches, public.departments, public.company_members,
  public.company_invites, public.company_invite_links to authenticated;

-- Workspace snapshot now includes companies ----------------------------------

create or replace function public.tf_workspace() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'profiles', coalesce((select jsonb_agg(p) from public.profiles p), '[]'::jsonb),
    'projects', coalesce((select jsonb_agg(p) from public.projects p), '[]'::jsonb),
    'project_members', coalesce((select jsonb_agg(m) from public.project_members m), '[]'::jsonb),
    'sections', coalesce((select jsonb_agg(s) from public.sections s), '[]'::jsonb),
    'tasks', coalesce((select jsonb_agg(t) from public.tasks t), '[]'::jsonb),
    'comments', coalesce((select jsonb_agg(c) from public.comments c), '[]'::jsonb),
    'project_invites', coalesce((select jsonb_agg(i) from public.project_invites i), '[]'::jsonb),
    'companies', coalesce((select jsonb_agg(c) from public.companies c), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(b) from public.branches b), '[]'::jsonb),
    'departments', coalesce((select jsonb_agg(d) from public.departments d), '[]'::jsonb),
    'company_members', coalesce((select jsonb_agg(m) from public.company_members m), '[]'::jsonb),
    'company_invites', coalesce((select jsonb_agg(i) from public.company_invites i), '[]'::jsonb),
    'company_invite_links', coalesce((select jsonb_agg(l) from public.company_invite_links l), '[]'::jsonb)
  );
$$;

-- Company API -----------------------------------------------------------------

create function public.tf_create_company(p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  company_id uuid;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Sign in to create a company';
  end if;
  insert into public.companies(owner_id, name) values (auth.uid(), btrim(p_name)) returning id into company_id;
  insert into public.company_members(company_id, user_id, role) values (company_id, auth.uid(), 'owner');
  return company_id;
end;
$$;

create function public.tf_update_company(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company(p_id, true);
  update public.companies set name = btrim(p_name) where id = p_id;
end;
$$;

create function public.tf_delete_company(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company(p_id);
  if taskflow_private.company_role_of(p_id) is distinct from 'owner' then
    raise exception using errcode = '42501', message = 'Only the company owner can delete the company';
  end if;
  -- Projects survive; they simply stop belonging to the company.
  update public.projects set company_id = null, branch_id = null, department_id = null where company_id = p_id;
  delete from public.companies where id = p_id;
end;
$$;

create function public.tf_add_branch(p_company_id uuid, p_name text, p_location text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  branch_id uuid;
begin
  perform taskflow_private.lock_company(p_company_id, true);
  insert into public.branches(company_id, name, location)
  values (p_company_id, btrim(p_name), btrim(coalesce(p_location, ''))) returning id into branch_id;
  return branch_id;
end;
$$;

create function public.tf_update_branch(p_id uuid, p_name text, p_location text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select b.company_id from public.branches b where b.id = p_id), true);
  update public.branches set name = btrim(p_name), location = btrim(coalesce(p_location, '')) where id = p_id;
end;
$$;

create function public.tf_delete_branch(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select b.company_id from public.branches b where b.id = p_id), true);
  delete from public.branches where id = p_id;
end;
$$;

create function public.tf_add_department(p_company_id uuid, p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  department_id uuid;
begin
  perform taskflow_private.lock_company(p_company_id, true);
  insert into public.departments(company_id, name) values (p_company_id, btrim(p_name))
  returning id into department_id;
  return department_id;
end;
$$;

create function public.tf_update_department(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select d.company_id from public.departments d where d.id = p_id), true);
  update public.departments set name = btrim(p_name) where id = p_id;
end;
$$;

create function public.tf_delete_department(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select d.company_id from public.departments d where d.id = p_id), true);
  delete from public.departments where id = p_id;
end;
$$;

-- Only the owner can hand out the admin role.
create function taskflow_private.check_grantable_role(p_company_id uuid, p_role public.company_role)
returns void language plpgsql set search_path = '' as $$
begin
  if p_role is null or p_role = 'owner' then
    raise exception using errcode = '22023', message = 'Choose the admin or member role';
  end if;
  if p_role = 'admin' and taskflow_private.company_role_of(p_company_id) is distinct from 'owner' then
    raise exception using errcode = '42501', message = 'Only the company owner can make admins';
  end if;
end;
$$;

create function public.tf_company_invite(p_company_id uuid, p_email text, p_role text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(p_email));
  invite_role public.company_role := coalesce(nullif(p_role, ''), 'member')::public.company_role;
  target_user uuid;
begin
  if not taskflow_private.is_company_admin(p_company_id) then
    raise exception using errcode = '42501', message = 'Only company admins can invite people';
  end if;
  perform taskflow_private.check_grantable_role(p_company_id, invite_role);
  if normalized_email is null or char_length(normalized_email) > 254
    or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception using errcode = '22023', message = 'Enter a valid email address';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  perform taskflow_private.lock_company(p_company_id, true);

  select u.id into target_user from auth.users u
  where lower(u.email) = normalized_email and u.email_confirmed_at is not null
  order by u.created_at, u.id limit 1;
  if target_user is not null then
    delete from public.company_invites i where i.company_id = p_company_id and i.email = normalized_email;
    insert into public.company_members(company_id, user_id, role) values (p_company_id, target_user, invite_role)
    on conflict (company_id, user_id) do nothing;
    if found then return 'added'; end if;
    return 'already_member';
  end if;

  insert into public.company_invites(company_id, email, role, invited_by)
  values (p_company_id, normalized_email, invite_role, auth.uid())
  on conflict (company_id, email) do update set role = excluded.role;
  return 'pending';
end;
$$;

create function public.tf_revoke_company_invite(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select i.company_id from public.company_invites i where i.id = p_id), true);
  delete from public.company_invites where id = p_id;
end;
$$;

create function public.tf_create_company_link(p_company_id uuid, p_role text, p_days integer) returns text
language plpgsql security definer set search_path = '' as $$
declare
  link_role public.company_role := coalesce(nullif(p_role, ''), 'member')::public.company_role;
  new_code text;
begin
  perform taskflow_private.lock_company(p_company_id, true);
  perform taskflow_private.check_grantable_role(p_company_id, link_role);
  if p_days is not null and (p_days < 1 or p_days > 365) then
    raise exception using errcode = '22023', message = 'Choose between 1 and 365 days';
  end if;
  new_code := translate(encode(extensions.gen_random_bytes(12), 'base64'), '+/=', '-_');
  insert into public.company_invite_links(company_id, code, role, created_by, expires_at)
  values (p_company_id, new_code, link_role, auth.uid(),
    case when p_days is null then null else now() + make_interval(days => p_days) end);
  return new_code;
end;
$$;

create function public.tf_revoke_company_link(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_company((select l.company_id from public.company_invite_links l where l.id = p_id), true);
  delete from public.company_invite_links where id = p_id;
end;
$$;

create function public.tf_join_company(p_code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  link record;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Sign in to join a company';
  end if;
  select l.id, l.company_id, l.role into link from public.company_invite_links l
  where l.code = btrim(p_code) and (l.expires_at is null or l.expires_at > now());
  if not found then
    raise exception using errcode = 'TF006', message = 'This invite code is invalid or has expired';
  end if;
  perform 1 from public.companies c where c.id = link.company_id for no key update;
  insert into public.company_members(company_id, user_id, role) values (link.company_id, auth.uid(), link.role)
  on conflict (company_id, user_id) do nothing;
  if found then
    update public.company_invite_links set uses = uses + 1 where id = link.id;
  end if;
  return link.company_id;
end;
$$;

create function public.tf_update_company_member(p_company_id uuid, p_user_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  self boolean := p_user_id = auth.uid();
  caller_role public.company_role;
  target_role public.company_role;
begin
  perform taskflow_private.lock_company(p_company_id);
  if jsonb_typeof(p_patch) is distinct from 'object'
    or p_patch - array['role', 'branch_id', 'department_id', 'job_title'] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid member update';
  end if;
  caller_role := taskflow_private.company_role_of(p_company_id);
  select m.role into target_role from public.company_members m
  where m.company_id = p_company_id and m.user_id = p_user_id;
  if target_role is null then
    raise exception using errcode = 'TF001', message = 'This person is no longer in the company';
  end if;
  -- Members may set their own branch, department, and title. Admins manage everyone except
  -- other admins and the owner, which only the owner can change.
  if not self and (caller_role = 'member' or (caller_role = 'admin' and target_role <> 'member')) then
    raise exception using errcode = '42501', message = 'Company role does not allow this action';
  end if;
  if p_patch ? 'role' then
    if caller_role <> 'owner' or target_role = 'owner' then
      raise exception using errcode = '42501', message = 'Only the company owner can change roles';
    end if;
    perform taskflow_private.check_grantable_role(p_company_id, (p_patch->>'role')::public.company_role);
  end if;
  update public.company_members m set
    role = case when p_patch ? 'role' then (p_patch->>'role')::public.company_role else m.role end,
    branch_id = case when p_patch ? 'branch_id' then (p_patch->>'branch_id')::uuid else m.branch_id end,
    department_id = case when p_patch ? 'department_id' then (p_patch->>'department_id')::uuid else m.department_id end,
    job_title = case when p_patch ? 'job_title' then btrim(coalesce(p_patch->>'job_title', '')) else m.job_title end
  where m.company_id = p_company_id and m.user_id = p_user_id;
end;
$$;

create function public.tf_remove_company_member(p_company_id uuid, p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  caller_role public.company_role;
  target_role public.company_role;
begin
  perform taskflow_private.lock_company(p_company_id);
  caller_role := taskflow_private.company_role_of(p_company_id);
  select m.role into target_role from public.company_members m
  where m.company_id = p_company_id and m.user_id = p_user_id;
  if target_role is null then return; end if;
  if target_role = 'owner' then
    raise exception using errcode = 'TF005', message = 'The company owner must stay in the company';
  end if;
  if p_user_id is distinct from auth.uid()
    and not (caller_role = 'owner' or (caller_role = 'admin' and target_role = 'member')) then
    raise exception using errcode = '42501', message = 'Company role does not allow this action';
  end if;
  -- Leaving a company also removes access to its projects, except ones the person owns.
  delete from public.project_members pm
  using public.projects p
  where pm.project_id = p.id and p.company_id = p_company_id
    and pm.user_id = p_user_id and p.owner_id <> p_user_id;
  delete from public.company_members where company_id = p_company_id and user_id = p_user_id;
end;
$$;

create function public.tf_set_project_company(
  p_project_id uuid, p_company_id uuid, p_branch_id uuid, p_department_id uuid
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project(p_project_id, true);
  if p_company_id is not null and not taskflow_private.is_company_member(p_company_id) then
    raise exception using errcode = '42501', message = 'Join the company before adding projects to it';
  end if;
  if p_company_id is null and (p_branch_id is not null or p_department_id is not null) then
    raise exception using errcode = '22023', message = 'Choose a company first';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches b where b.id = p_branch_id and b.company_id = p_company_id
  ) or p_department_id is not null and not exists (
    select 1 from public.departments d where d.id = p_department_id and d.company_id = p_company_id
  ) then
    raise exception using errcode = 'TF001', message = 'Choose a branch or department in this company';
  end if;
  update public.projects
  set company_id = p_company_id, branch_id = p_branch_id, department_id = p_department_id
  where id = p_project_id;
end;
$$;

create function public.tf_add_project_member(p_project_id uuid, p_user_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  cid uuid;
begin
  perform taskflow_private.lock_project(p_project_id, true);
  select p.company_id into cid from public.projects p where p.id = p_project_id;
  if cid is null or not exists (
    select 1 from public.company_members m where m.company_id = cid and m.user_id = p_user_id
  ) then
    raise exception using errcode = 'TF007', message = 'Only people in this project''s company can be added';
  end if;
  insert into public.project_members(project_id, user_id) values (p_project_id, p_user_id)
  on conflict (project_id, user_id) do nothing;
  if found then return 'added'; end if;
  return 'already_member';
end;
$$;

-- Claim company invitations when an email address is confirmed -----------------

create function taskflow_private.claim_company_invites() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(new.email));
  invite record;
begin
  if normalized_email is null or new.email_confirmed_at is null then
    return new;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  for invite in
    select i.id, i.company_id, i.role from public.company_invites i
    where i.email = normalized_email order by i.company_id
  loop
    perform 1 from public.companies c where c.id = invite.company_id for no key update;
    if found then
      delete from public.company_invites where id = invite.id;
      if found then
        insert into public.company_members(company_id, user_id, role) values (invite.company_id, new.id, invite.role)
        on conflict (company_id, user_id) do nothing;
      end if;
    end if;
  end loop;
  return new;
end;
$$;

-- Runs after taskflow_sync_account (triggers fire in name order), so the profile exists.
create trigger taskflow_zclaim_company_invites after insert or update of email, email_confirmed_at on auth.users
for each row execute function taskflow_private.claim_company_invites();

-- Live updates for company changes -------------------------------------------

create function taskflow_private.notify_company() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  row_data jsonb;
  cid uuid;
  member_id uuid;
begin
  row_data := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  cid := case when tg_table_name = 'companies' then (row_data->>'id')::uuid else (row_data->>'company_id')::uuid end;
  if tg_table_name = 'company_members' and tg_op = 'DELETE' then
    perform taskflow_private.notify_user((row_data->>'user_id')::uuid);
  end if;
  for member_id in select m.user_id from public.company_members m where m.company_id = cid loop
    perform taskflow_private.notify_user(member_id);
  end loop;
  return null;
end;
$$;

create trigger taskflow_notice_company after update on public.companies
for each row execute function taskflow_private.notify_company();
create trigger taskflow_notice_branch after insert or update or delete on public.branches
for each row execute function taskflow_private.notify_company();
create trigger taskflow_notice_department after insert or update or delete on public.departments
for each row execute function taskflow_private.notify_company();
create trigger taskflow_notice_company_member after insert or update or delete on public.company_members
for each row execute function taskflow_private.notify_company();
create trigger taskflow_notice_company_invite after insert or update or delete on public.company_invites
for each row execute function taskflow_private.notify_company();
create trigger taskflow_notice_company_link after insert or update or delete on public.company_invite_links
for each row execute function taskflow_private.notify_company();

-- Privileges ------------------------------------------------------------------

revoke all on function taskflow_private.company_role_of(uuid), taskflow_private.is_company_member(uuid),
  taskflow_private.is_company_admin(uuid), taskflow_private.lock_company(uuid, boolean),
  taskflow_private.check_grantable_role(uuid, public.company_role),
  taskflow_private.claim_company_invites(), taskflow_private.notify_company()
from public, anon, authenticated;
grant execute on function taskflow_private.company_role_of(uuid), taskflow_private.is_company_member(uuid),
  taskflow_private.is_company_admin(uuid), taskflow_private.can_read_profile(uuid) to authenticated;

revoke all on function public.tf_create_company(text), public.tf_update_company(uuid, text),
  public.tf_delete_company(uuid), public.tf_add_branch(uuid, text, text), public.tf_update_branch(uuid, text, text),
  public.tf_delete_branch(uuid), public.tf_add_department(uuid, text), public.tf_update_department(uuid, text),
  public.tf_delete_department(uuid), public.tf_company_invite(uuid, text, text), public.tf_revoke_company_invite(uuid),
  public.tf_create_company_link(uuid, text, integer), public.tf_revoke_company_link(uuid), public.tf_join_company(text),
  public.tf_update_company_member(uuid, uuid, jsonb), public.tf_remove_company_member(uuid, uuid),
  public.tf_set_project_company(uuid, uuid, uuid, uuid), public.tf_add_project_member(uuid, uuid)
from public, anon, authenticated;

grant execute on function public.tf_create_company(text), public.tf_update_company(uuid, text),
  public.tf_delete_company(uuid), public.tf_add_branch(uuid, text, text), public.tf_update_branch(uuid, text, text),
  public.tf_delete_branch(uuid), public.tf_add_department(uuid, text), public.tf_update_department(uuid, text),
  public.tf_delete_department(uuid), public.tf_company_invite(uuid, text, text), public.tf_revoke_company_invite(uuid),
  public.tf_create_company_link(uuid, text, integer), public.tf_revoke_company_link(uuid), public.tf_join_company(text),
  public.tf_update_company_member(uuid, uuid, jsonb), public.tf_remove_company_member(uuid, uuid),
  public.tf_set_project_company(uuid, uuid, uuid, uuid), public.tf_add_project_member(uuid, uuid)
to authenticated;
