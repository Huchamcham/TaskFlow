-- New enum values live in their own migration: Postgres cannot use a value added in the
-- same transaction.
alter type public.project_role add value if not exists 'viewer';
alter type public.task_status add value if not exists 'in_review' before 'done';
