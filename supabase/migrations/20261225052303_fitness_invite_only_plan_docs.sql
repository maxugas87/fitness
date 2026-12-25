-- Invite list lives in a private (not API-exposed) schema.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table private.allowed_emails (
  email text primary key check (email = lower(btrim(email)) and email like '%@%'),
  note text,
  added_at timestamptz not null default now()
);
revoke all on private.allowed_emails from public, anon, authenticated;

-- Block sign-ups from emails that are not on the invite list.
create or replace function private.block_uninvited()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is null or not exists (
    select 1 from private.allowed_emails a where a.email = lower(btrim(new.email))
  ) then
    raise exception 'This email is not on the invite list';
  end if;
  return new;
end $$;
revoke all on function private.block_uninvited() from public, anon, authenticated;

drop trigger if exists block_uninvited on auth.users;
create trigger block_uninvited before insert on auth.users
  for each row execute function private.block_uninvited();

-- Used by row-level security: is the signed-in user still on the invite list?
create or replace function private.is_invited()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from private.allowed_emails a
    where a.email = lower(coalesce((select auth.jwt() ->> 'email'), ''))
  )
$$;
revoke all on function private.is_invited() from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.is_invited() to authenticated;

-- Each user's plan, workouts and weigh-ins: one row per document.
create table public.plan_docs (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind text not null check (kind in ('settings', 'workouts', 'days')),
  doc_id text not null check (char_length(doc_id) between 1 and 64),
  data jsonb not null check (pg_column_size(data) < 200000),
  updated_at timestamptz not null default now(),
  primary key (user_id, kind, doc_id)
);
alter table public.plan_docs enable row level security;
revoke all on public.plan_docs from anon, public;
grant select, insert, update, delete on public.plan_docs to authenticated;

create policy "own docs: read" on public.plan_docs for select to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own docs: add" on public.plan_docs for insert to authenticated
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own docs: change" on public.plan_docs for update to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()))
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own docs: remove" on public.plan_docs for delete to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()));
