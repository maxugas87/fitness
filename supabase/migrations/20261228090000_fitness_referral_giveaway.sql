-- Referral giveaway: each user gets a personal invite link.
-- Each friend who joins with it and logs a workout before the end date = 1 entry.
-- Entries are counted here on the server; the app can only read its own total.
-- The giveaway starts switched off: run  select private.promo_on();  to launch it.

create table private.promo (
  id          int primary key default 1 check (id = 1),
  active      boolean not null default false,
  starts_at   timestamptz,
  ends_at     timestamptz not null,
  prize       text not null,
  winners     int not null default 5,
  max_entries int not null default 25,      -- per person
  exclude     text[] not null default '{}'  -- emails that can't win (the sponsor); set by the owner, not in this file
);
insert into private.promo (ends_at, prize)
values ('2027-01-31 23:59:59 America/New_York', 'a $25 Amazon.com gift card');

-- One personal referral code per user: R + 10 hex characters (other invite codes are 12 hex).
create table private.referral_codes (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  code       text not null unique check (code ~ '^R[0-9A-F]{10}$'),
  created_at timestamptz not null default now()
);

-- Who joined with whose link. referred_id has no foreign key: the row is written
-- while the auth.users row is still being inserted.
create table private.referrals (
  referred_id    uuid primary key,
  referred_email text not null,
  referrer_id    uuid not null references auth.users (id) on delete cascade,
  created_at     timestamptz not null default now()
);
create index on private.referrals (referrer_id);

-- Free entries (the no-invite way to enter: email hello@strongby.app). One per email.
create table private.promo_free_entries (
  email      text primary key check (email = lower(btrim(email)) and email like '%@%'),
  note       text,
  created_at timestamptz not null default now()
);

revoke all on private.promo, private.referral_codes, private.referrals, private.promo_free_entries
  from public, anon, authenticated;

-- Sign-up check: now also accepts a personal referral code (up to max_entries sign-ups each).
create or replace function private.block_uninvited()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_email text := lower(btrim(coalesce(new.email, '')));
  v_code  text := upper(btrim(coalesce(new.raw_user_meta_data ->> 'invite', '')));
  v_used  text;
  v_ref   uuid;
begin
  if new.raw_user_meta_data ? 'invite' then
    new.raw_user_meta_data := new.raw_user_meta_data - 'invite';
  end if;

  if v_email = '' then
    raise exception 'This email is not on the invite list';
  end if;

  if exists (select 1 from private.allowed_emails a where a.email = v_email) then
    return new;
  end if;

  if v_code ~ '^R[0-9A-F]{10}$' then
    select r.user_id into v_ref from private.referral_codes r where r.code = v_code;
    if v_ref is not null
       and (select count(*) from private.referrals x where x.referrer_id = v_ref)
           < (select p.max_entries from private.promo p where p.id = 1) then
      insert into private.allowed_emails (email, note) values (v_email, 'referral') on conflict do nothing;
      insert into private.referrals (referred_id, referred_email, referrer_id)
      values (new.id, v_email, v_ref) on conflict do nothing;
      return new;
    end if;
  elsif v_code <> '' then
    update private.invite_codes c
       set uses_left = c.uses_left - 1
     where c.code = v_code and c.uses_left > 0 and c.expires_at > now()
    returning c.code into v_used;

    if v_used is not null then
      insert into private.allowed_emails (email) values (v_email) on conflict do nothing;
      insert into private.invite_redemptions (code, email) values (v_used, v_email);
      return new;
    end if;
  end if;

  raise exception 'This email is not on the invite list';
end $$;

-- Everyone's entries (owner use, and the basis for my_promo and the draw).
create or replace function private.promo_entries()
returns table (user_id uuid, email text, joined int, referral_entries int, free_entry int, entries int)
language sql
stable
security definer
set search_path to ''
as $$
  with p as (select * from private.promo where id = 1),
  refs as (
    select r.referrer_id,
           count(*)::int as joined,
           count(*) filter (where exists (
             select 1 from public.plan_docs d
              where d.user_id = r.referred_id and d.kind = 'workouts'
                and d.updated_at <= (select ends_at from p)))::int as done
      from private.referrals r
     where r.created_at >= coalesce((select starts_at from p), 'infinity')
       and r.created_at <= (select ends_at from p)
     group by r.referrer_id
  ),
  people as (
    select u.id, lower(u.email) as email, coalesce(f.joined, 0) as joined, coalesce(f.done, 0) as done
      from auth.users u left join refs f on f.referrer_id = u.id
    union all
    select null, e.email, 0, 0 from private.promo_free_entries e
     where not exists (select 1 from auth.users u where lower(u.email) = e.email)
  )
  select x.id, x.email, x.joined,
         least(x.done, (select max_entries from p)),
         case when exists (select 1 from private.promo_free_entries e
                            where e.email = x.email and e.created_at <= (select ends_at from p)) then 1 else 0 end,
         least(x.done, (select max_entries from p))
           + case when exists (select 1 from private.promo_free_entries e
                                where e.email = x.email and e.created_at <= (select ends_at from p)) then 1 else 0 end
    from people x
$$;

-- The app's only view of the giveaway: the caller's own link and totals.
create or replace function public.my_promo()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_p    private.promo;
  v_code text;
  v_e    record;
begin
  if v_uid is null or not private.is_invited() then
    return jsonb_build_object('active', false);
  end if;
  select * into v_p from private.promo where id = 1;
  if not v_p.active or now() > v_p.ends_at then
    return jsonb_build_object('active', false, 'ended', v_p.active and now() > v_p.ends_at);
  end if;

  select code into v_code from private.referral_codes where user_id = v_uid;
  if v_code is null then
    loop
      v_code := 'R' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
      begin
        insert into private.referral_codes (user_id, code) values (v_uid, v_code);
        exit;
      exception when unique_violation then
        select code into v_code from private.referral_codes where user_id = v_uid;
        exit when v_code is not null;
      end;
    end loop;
  end if;

  select * into v_e from private.promo_entries() e where e.user_id = v_uid;
  return jsonb_build_object(
    'active', true,
    'ends_at', v_p.ends_at,
    'prize', v_p.prize,
    'winners', v_p.winners,
    'max_entries', v_p.max_entries,
    'link', 'https://strongby.app/?invite=' || v_code,
    'joined', coalesce(v_e.joined, 0),
    'entries', coalesce(v_e.entries, 0)
  );
end $$;
revoke all on function public.my_promo() from public, anon;
grant execute on function public.my_promo() to authenticated;

-- Owner helpers (SQL editor only).
create or replace function private.promo_on()
returns text language sql security definer set search_path to '' as $$
  update private.promo set active = true, starts_at = coalesce(starts_at, now()) where id = 1;
  select 'giveaway on, started ' || (select starts_at from private.promo where id = 1)::text;
$$;

create or replace function private.promo_off()
returns text language sql security definer set search_path to '' as $$
  update private.promo set active = false where id = 1;
  select 'giveaway hidden (entries kept)';
$$;

create or replace function private.add_free_entry(p_email text, p_note text default null)
returns text language sql security definer set search_path to '' as $$
  insert into private.promo_free_entries (email, note) values (lower(btrim(p_email)), p_note)
  on conflict (email) do nothing;
  select 'free entry recorded for ' || lower(btrim(p_email));
$$;

-- Random weighted draw without replacement: more entries, better odds.
-- Run once after the end date; keep the output as the record of the draw.
create or replace function private.promo_draw()
returns table (place int, email text, entries int)
language sql volatile security definer set search_path to '' as $$
  select (row_number() over (order by k))::int, email, entries
    from (select e.email, e.entries, -ln(1 - random()) / e.entries as k
            from private.promo_entries() e
           where e.entries > 0
             and not exists (select 1 from private.promo p where p.id = 1 and e.email = any (p.exclude))) s
   order by k
   limit (select winners from private.promo where id = 1)
$$;

revoke all on function private.promo_entries(), private.promo_on(), private.promo_off(),
  private.add_free_entry(text, text), private.promo_draw() from public, anon, authenticated;
