-- Push notifications: "Booking is open" reminders for classes in each user's plan.

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- One row: the VAPID key pair (filled in by the push-reminders function on first call)
-- and the shared secret pg_cron sends to that function.
create table private.push_keys (
  id                int primary key check (id = 1),
  vapid_public      text,
  vapid_private_jwk jsonb,
  cron_secret       text not null
);
insert into private.push_keys (id, cron_secret)
values (1, replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''));
revoke all on private.push_keys from public, anon, authenticated;

create table public.push_subscriptions (
  id         bigint generated always as identity primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  endpoint   text not null check (endpoint like 'https://%' and length(endpoint) <= 1000),
  p256dh     text not null check (length(p256dh) <= 200),
  auth       text not null check (length(auth) <= 100),
  created_at timestamptz not null default now(),
  unique (user_id, endpoint)
);

create table public.push_reminders (
  user_id   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  key       text not null check (length(key) <= 100),
  notify_at timestamptz not null,
  starts_at timestamptz not null,
  title     text not null check (length(title) <= 100),
  body      text not null check (length(body) <= 300),
  url       text check (url is null or (url like 'https://%' and length(url) <= 500)),
  sent_at   timestamptz,
  primary key (user_id, key)
);
create index push_reminders_due on public.push_reminders (notify_at) where sent_at is null;

alter table public.push_subscriptions enable row level security;
alter table public.push_reminders enable row level security;

revoke all on public.push_subscriptions, public.push_reminders from anon;
grant select, insert, update, delete on public.push_subscriptions, public.push_reminders to authenticated;

create policy "own subscriptions: select" on public.push_subscriptions for select to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own subscriptions: insert" on public.push_subscriptions for insert to authenticated
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own subscriptions: update" on public.push_subscriptions for update to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()))
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own subscriptions: delete" on public.push_subscriptions for delete to authenticated
  using ((select auth.uid()) = user_id);

create policy "own reminders: select" on public.push_reminders for select to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own reminders: insert" on public.push_reminders for insert to authenticated
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own reminders: update" on public.push_reminders for update to authenticated
  using ((select auth.uid()) = user_id and (select private.is_invited()))
  with check ((select auth.uid()) = user_id and (select private.is_invited()));
create policy "own reminders: delete" on public.push_reminders for delete to authenticated
  using ((select auth.uid()) = user_id);

-- Every minute, call the function only if something is due.
select cron.schedule('strongby-push-reminders', '* * * * *', $job$
  select net.http_post(
    url := 'https://rafyyagqkawpnbsfrapn.supabase.co/functions/v1/push-reminders',
    headers := jsonb_build_object('content-type', 'application/json',
                                  'x-cron-secret', (select cron_secret from private.push_keys where id = 1)),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000)
  where exists (select 1 from public.push_reminders
                 where sent_at is null and notify_at <= now() and starts_at > now());
$job$);
