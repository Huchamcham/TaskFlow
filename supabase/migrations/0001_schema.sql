create schema taskflow_private;
revoke all on schema taskflow_private from public, anon, authenticated;
grant usage on schema taskflow_private to authenticated;

create type public.project_role as enum ('owner', 'member');
create type public.task_status as enum ('todo', 'in_progress', 'done');
create type public.task_priority as enum ('low', 'medium', 'high');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '' check (char_length(full_name) <= 80),
  avatar_url text check (char_length(avatar_url) <= 2048 and avatar_url ~ '^https://[^/[:space:]]+' and avatar_url !~ '[[:space:]]'),
  created_at timestamptz not null default now()
);

create table public.projects (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  name text not null check (char_length(name) between 1 and 80 and name ~ '[^[:space:]]'),
  description text not null default '' check (char_length(description) <= 500),
  is_archived boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.project_members (
  project_id uuid not null references public.projects(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.project_role not null default 'member',
  joined_at timestamptz not null default now(),
  primary key (project_id, user_id)
);

create unique index project_one_owner_idx on public.project_members(project_id) where role = 'owner';
create index memberships_by_user_idx on public.project_members(user_id, project_id);

create table public.project_invites (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  email text not null check (
    email = lower(btrim(email)) and char_length(email) <= 254
    and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
  ),
  invited_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (project_id, email)
);

create index invites_by_email_idx on public.project_invites(email, project_id);

create table public.sections (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80 and name ~ '[^[:space:]]'),
  position double precision not null,
  unique (project_id, id)
);

create index sections_order_idx on public.sections(project_id, position, id);

create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  section_id uuid,
  parent_task_id uuid,
  title text not null check (char_length(title) between 1 and 160 and title ~ '[^[:space:]]'),
  description text not null default '' check (char_length(description) <= 4000),
  assignee_id uuid,
  created_by uuid references public.profiles(id) on delete set null,
  status public.task_status not null default 'todo',
  priority public.task_priority not null default 'medium',
  due_date date check (due_date between date '1900-01-01' and date '2200-12-31'),
  position double precision not null,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (project_id, id),
  check ((parent_task_id is null) = (section_id is not null)),
  foreign key (project_id, section_id) references public.sections(project_id, id)
    deferrable initially deferred,
  foreign key (project_id, parent_task_id) references public.tasks(project_id, id) on delete cascade,
  foreign key (project_id, assignee_id) references public.project_members(project_id, user_id)
    on delete set null (assignee_id)
);

create index tasks_section_order_idx on public.tasks(project_id, section_id, position, id);
create index tasks_parent_order_idx on public.tasks(project_id, parent_task_id, position, id);
create index tasks_assignee_due_idx on public.tasks(assignee_id, due_date);

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  author_id uuid references public.profiles(id) on delete set null,
  body text not null check (char_length(body) between 1 and 2000 and body ~ '[^[:space:]]'),
  created_at timestamptz not null default now()
);

create index task_comments_idx on public.comments(task_id, created_at, id);

create function taskflow_private.set_task_fields() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.parent_task_id is not null and (
    new.parent_task_id = new.id or not exists (
      select 1 from public.tasks as parent
      where parent.project_id = new.project_id and parent.id = new.parent_task_id
        and parent.parent_task_id is null
    ) or exists (select 1 from public.tasks as child where child.parent_task_id = new.id)
  ) then
    raise exception using errcode = 'TF004', message = 'Only one level of subtasks is allowed';
  end if;
  new.updated_at := now();
  new.completed_at := case when new.status = 'done' then coalesce(new.completed_at, now()) end;
  return new;
end;
$$;

create trigger taskflow_task_fields before insert or update on public.tasks
for each row execute function taskflow_private.set_task_fields();

create function taskflow_private.initialize_project() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.project_members(project_id, user_id, role)
  values (new.id, new.owner_id, 'owner');
  insert into public.sections(project_id, name, position)
  values (new.id, 'To Do', 1000), (new.id, 'In Progress', 2000), (new.id, 'Done', 3000);
  return new;
end;
$$;

create trigger taskflow_initialize_project after insert on public.projects
for each row execute function taskflow_private.initialize_project();

create function taskflow_private.sync_account() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  normalized_email text := lower(btrim(new.email));
  candidate uuid;
begin
  insert into public.profiles(id, full_name)
  values (new.id, left(btrim(coalesce(new.raw_user_meta_data->>'full_name', '')), 80))
  on conflict (id) do nothing;

  if normalized_email is null or new.email_confirmed_at is null then
    return new;
  end if;

  -- Serialize creating and claiming invitations to the same address.
  perform pg_advisory_xact_lock(hashtextextended(normalized_email, 0));
  for candidate in
    select i.project_id from public.project_invites i
    where i.email = normalized_email order by i.project_id
  loop
    perform 1 from public.projects p where p.id = candidate for no key update;
    if found then
      delete from public.project_invites i where i.project_id = candidate and i.email = normalized_email;
      if found then
        insert into public.project_members(project_id, user_id) values (candidate, new.id)
        on conflict (project_id, user_id) do nothing;
      end if;
    end if;
  end loop;
  return new;
end;
$$;

create trigger taskflow_sync_account after insert or update of email, email_confirmed_at on auth.users
for each row execute function taskflow_private.sync_account();

-- Backfill profiles when migrations are applied to an existing Auth project.
insert into public.profiles(id, full_name)
select u.id, left(btrim(coalesce(u.raw_user_meta_data->>'full_name', '')), 80)
from auth.users u
on conflict (id) do nothing;

create function taskflow_private.is_member(p_project_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.project_members m
    where m.project_id = p_project_id and m.user_id = (select auth.uid())
  );
$$;

create function taskflow_private.is_owner(p_project_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.projects p
    where p.id = p_project_id and p.owner_id = (select auth.uid())
  );
$$;

create function taskflow_private.can_read_profile(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_user_id = (select auth.uid()) or exists (
    select 1
    from public.project_members viewer
    join public.project_members teammate on teammate.project_id = viewer.project_id
    where viewer.user_id = (select auth.uid()) and teammate.user_id = p_user_id
  );
$$;

alter table public.profiles enable row level security;
alter table public.projects enable row level security;
alter table public.project_members enable row level security;
alter table public.sections enable row level security;
alter table public.tasks enable row level security;
alter table public.comments enable row level security;
alter table public.project_invites enable row level security;

create policy profiles_read on public.profiles for select to authenticated
using (taskflow_private.can_read_profile(id));
create policy projects_read on public.projects for select to authenticated
using (taskflow_private.is_member(id));
create policy members_read on public.project_members for select to authenticated
using (taskflow_private.is_member(project_id));
create policy sections_read on public.sections for select to authenticated
using (taskflow_private.is_member(project_id));
create policy tasks_read on public.tasks for select to authenticated
using (taskflow_private.is_member(project_id));
create policy comments_read on public.comments for select to authenticated
using (exists (select 1 from public.tasks t where t.id = comments.task_id));
create policy invites_read on public.project_invites for select to authenticated
using (taskflow_private.is_owner(project_id));

revoke all on table public.profiles, public.projects, public.project_members, public.sections,
  public.tasks, public.comments, public.project_invites from public, anon, authenticated;
grant select on table public.profiles, public.projects, public.project_members, public.sections,
  public.tasks, public.comments, public.project_invites to authenticated;

revoke all on all functions in schema taskflow_private from public, anon, authenticated;
grant execute on function taskflow_private.is_member(uuid), taskflow_private.is_owner(uuid),
  taskflow_private.can_read_profile(uuid) to authenticated;
