-- Owner hub at strongby.app/admin/.
-- Every admin_* function checks, on the server, that the caller is in private.admins
-- AND signed in with an authenticator-app code (aal2). Hiding the page is not the protection; this is.
-- Add the owner with:  insert into private.admins (user_id) values ('<auth user id>');

create table private.admins (
  user_id  uuid primary key references auth.users (id) on delete cascade,
  added_at timestamptz not null default now()
);

create table private.admin_log (
  id      bigint generated always as identity primary key,
  at      timestamptz not null default now(),
  user_id uuid,
  action  text not null,
  detail  text
);

create table private.promo_draws (
  id        bigint generated always as identity primary key,
  drawn_at  timestamptz not null default now(),
  drawn_by  uuid,
  results   jsonb not null
);

revoke all on private.admins, private.admin_log, private.promo_draws from public, anon, authenticated;

create or replace function private.require_admin()
returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if auth.uid() is null
     or not exists (select 1 from private.admins a where a.user_id = auth.uid())
     or coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2' then
    raise exception 'not allowed' using errcode = '42501';
  end if;
end $$;

create or replace function private.alog(p_action text, p_detail text)
returns void language sql security definer set search_path to '' as $$
  insert into private.admin_log (user_id, action, detail) values (auth.uid(), p_action, p_detail);
$$;

-- Tells the page what to show. Reveals nothing to non-admins.
create or replace function public.admin_status()
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'admin', exists (select 1 from private.admins a where a.user_id = auth.uid()),
    'aal',   coalesce(auth.jwt() ->> 'aal', 'aal1'));
$$;

create or replace function public.admin_overview()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return jsonb_build_object(
    'users',        (select count(*) from auth.users),
    'new_7d',       (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'active_7d',    (select count(distinct user_id) from public.plan_docs where updated_at > now() - interval '7 days'),
    'workouts_7d',  (select count(*) from public.plan_docs where kind = 'workouts' and updated_at > now() - interval '7 days'),
    'requests',     (select count(*) from public.access_requests where status = 'pending'),
    'push_users',   (select count(distinct user_id) from public.push_subscriptions),
    'sent_7d',      (select count(*) from public.push_reminders where sent_at > now() - interval '7 days'),
    'failed_7d',    (select count(*) from public.push_reminders where sent_at > now() - interval '7 days'
                       and push_status is not null and push_status !~ ':20[0-9]@'),
    'promo_active', (select active from private.promo where id = 1),
    'signups',      (select coalesce(jsonb_agg(jsonb_build_object('d', d, 'n', n) order by d), '[]')
                       from (select (created_at at time zone 'America/New_York')::date d, count(*) n
                               from auth.users where created_at > now() - interval '30 days' group by 1) s)
  );
end $$;

create or replace function public.admin_users()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(x order by x.joined desc), '[]') from (
    select u.email,
           u.created_at as joined,
           u.last_sign_in_at as last_sign_in,
           (select max(d.updated_at) from public.plan_docs d where d.user_id = u.id) as last_active,
           (select count(*) from public.plan_docs d where d.user_id = u.id and d.kind = 'workouts') as workouts,
           exists (select 1 from public.push_subscriptions p where p.user_id = u.id) as reminders,
           exists (select 1 from private.allowed_emails a where a.email = lower(u.email)) as has_access,
           exists (select 1 from private.admins a where a.user_id = u.id) as is_admin,
           coalesce(
             (select 'friend of ' || ru.email from private.referrals r join auth.users ru on ru.id = r.referrer_id where r.referred_id = u.id),
             (select 'invite ' || coalesce(c.note, c.code) from private.invite_redemptions ir join private.invite_codes c on c.code = ir.code
               where ir.email = lower(u.email) order by ir.redeemed_at limit 1),
             'added by you') as came_from
      from auth.users u) x);
end $$;

create or replace function public.admin_requests()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.status desc, r.created_at desc), '[]')
            from (select email, name, note, status, created_at from public.access_requests
                   where status = 'pending' or created_at > now() - interval '30 days') r);
end $$;

create or replace function public.admin_approve(p_email text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text := lower(btrim(p_email));
begin
  perform private.require_admin();
  if v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'not an email address'; end if;
  insert into private.allowed_emails (email) values (v) on conflict do nothing;
  update public.access_requests set status = 'approved' where email = v;
  perform private.alog('approve', v);
  return 'approved ' || v;
end $$;

create or replace function public.admin_dismiss(p_email text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text := lower(btrim(p_email));
begin
  perform private.require_admin();
  delete from public.access_requests where email = v and status = 'pending';
  perform private.alog('dismiss request', v);
  return 'dismissed ' || v;
end $$;

create or replace function public.admin_remove_access(p_email text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text := lower(btrim(p_email));
begin
  perform private.require_admin();
  if exists (select 1 from private.admins a join auth.users u on u.id = a.user_id where lower(u.email) = v) then
    raise exception 'can''t remove an admin';
  end if;
  delete from private.allowed_emails where email = v;
  perform private.alog('remove access', v);
  return 'removed access for ' || v;
end $$;

create or replace function public.admin_restore_access(p_email text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text := lower(btrim(p_email));
begin
  perform private.require_admin();
  insert into private.allowed_emails (email) values (v) on conflict do nothing;
  perform private.alog('restore access', v);
  return 'restored access for ' || v;
end $$;

create or replace function public.admin_invites()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
    select c.code, c.note, c.uses_left, c.expires_at, c.created_at,
           (select count(*) from private.invite_redemptions r where r.code = c.code) as used,
           (c.uses_left > 0 and c.expires_at > now()) as live
      from private.invite_codes c) x);
end $$;

create or replace function public.admin_new_invite(p_uses int, p_days int, p_note text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text;
begin
  perform private.require_admin();
  if p_uses not between 1 and 500 or p_days not between 1 and 365 then raise exception 'uses 1–500, days 1–365'; end if;
  v := private.new_invite(p_uses, p_days, nullif(left(btrim(coalesce(p_note, '')), 80), ''));
  perform private.alog('new invite', v);
  return v;
end $$;

create or replace function public.admin_revoke_invite(p_code text)
returns text language plpgsql security definer set search_path to '' as $$
begin
  perform private.require_admin();
  perform private.alog('revoke invite', upper(btrim(p_code)));
  return private.revoke_invite(p_code);
end $$;

create or replace function public.admin_promo()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_p private.promo;
begin
  perform private.require_admin();
  select * into v_p from private.promo where id = 1;
  return jsonb_build_object(
    'active', v_p.active, 'starts_at', v_p.starts_at, 'ends_at', v_p.ends_at, 'prize', v_p.prize,
    'winners', v_p.winners, 'max_entries', v_p.max_entries, 'preview', cardinality(v_p.testers) > 0,
    'ended', now() > v_p.ends_at,
    'entries', (select coalesce(jsonb_agg(to_jsonb(e) - 'user_id' order by e.entries desc, e.joined desc), '[]')
                  from private.promo_entries() e where e.entries > 0 or e.joined > 0),
    'free', (select coalesce(jsonb_agg(to_jsonb(f) order by f.created_at desc), '[]') from private.promo_free_entries f),
    'draws', (select coalesce(jsonb_agg(jsonb_build_object('drawn_at', d.drawn_at, 'results', d.results) order by d.drawn_at), '[]')
                from private.promo_draws d));
end $$;

create or replace function public.admin_promo_set(p_on boolean)
returns text language plpgsql security definer set search_path to '' as $$
begin
  perform private.require_admin();
  perform private.alog(case when p_on then 'giveaway on' else 'giveaway off' end, null);
  return case when p_on then private.promo_on() else private.promo_off() end;
end $$;

create or replace function public.admin_free_entry(p_email text, p_note text)
returns text language plpgsql security definer set search_path to '' as $$
declare v text := lower(btrim(p_email));
begin
  perform private.require_admin();
  if v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'not an email address'; end if;
  perform private.alog('free entry', v);
  return private.add_free_entry(v, nullif(left(btrim(coalesce(p_note, '')), 120), ''));
end $$;

-- One draw only, and only after the end date, so the result can't be re-rolled.
create or replace function public.admin_draw()
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v jsonb;
begin
  perform private.require_admin();
  if now() <= (select ends_at from private.promo where id = 1) then raise exception 'the giveaway hasn''t ended yet'; end if;
  if exists (select 1 from private.promo_draws) then raise exception 'winners were already drawn'; end if;
  select coalesce(jsonb_agg(to_jsonb(d) order by d.place), '[]') into v from private.promo_draw() d;
  insert into private.promo_draws (drawn_by, results) values (auth.uid(), v);
  perform private.alog('draw', v::text);
  return v;
end $$;

create or replace function public.admin_reminders()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(x order by x.notify_at desc), '[]') from (
    select u.email, r.title, r.body, r.notify_at, r.sent_at, r.push_status, (r.key like 'test-%') as test
      from public.push_reminders r join auth.users u on u.id = r.user_id
     where r.notify_at > now() - interval '14 days'
     order by r.notify_at desc limit 100) x);
end $$;

create or replace function public.admin_log()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(to_jsonb(l) - 'user_id' order by l.at desc), '[]')
            from (select * from private.admin_log order by at desc limit 50) l);
end $$;

revoke all on function private.require_admin(), private.alog(text, text) from public, anon, authenticated;
do $$
declare f text;
begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'admin\_%' loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
