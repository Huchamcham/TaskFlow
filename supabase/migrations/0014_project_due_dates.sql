-- Projects can have an optional due date. Phones remind owners and members before it,
-- and again once it passes with tasks still open.
alter table public.projects add column due_date date;

create or replace function public.tf_update_project(p_id uuid, p_patch jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform taskflow_private.lock_project(p_id, true);
  if jsonb_typeof(p_patch) is distinct from 'object'
    or p_patch - array['name', 'description', 'is_archived', 'due_date'] <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'Invalid project update';
  end if;
  update public.projects p set
    name = case when p_patch ? 'name' then btrim(p_patch->>'name') else p.name end,
    description = case when p_patch ? 'description' then coalesce(p_patch->>'description', '') else p.description end,
    is_archived = case when p_patch ? 'is_archived' then (p_patch->>'is_archived')::boolean else p.is_archived end,
    due_date = case when p_patch ? 'due_date' then (p_patch->>'due_date')::date else p.due_date end
  where p.id = p_id;
end;
$$;
