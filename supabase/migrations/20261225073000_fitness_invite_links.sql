-- Shareable invite links: https://strongby.app/?invite=CODE
-- A code lets a limited number of new people sign up before it expires.
-- The code is checked only when the account is created (in the auth.users trigger);
-- after that, access comes from private.allowed_emails as before.

create table private.invite_codes (
  code        text primary key,
  uses_left   int  not null check (uses_left >= 0),
  expires_at  timestamptz not null,
  note        text,
  created_at  timestamptz not null default now()
);

create table private.invite_redemptions (
  code        text not null references private.invite_codes(code) on delete cascade,
  email       text not null,
  redeemed_at timestamptz not null default now()
);

revoke all on private.invite_codes, private.invite_redemptions from public, anon, authenticated;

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
begin
  -- never keep the code on the user record
  if new.raw_user_meta_data ? 'invite' then
    new.raw_user_meta_data := new.raw_user_meta_data - 'invite';
  end if;

  if v_email = '' then
    raise exception 'This email is not on the invite list';
  end if;

  if exists (select 1 from private.allowed_emails a where a.email = v_email) then
    return new;
  end if;

  if v_code <> '' then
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

-- Owner helpers (run in the SQL editor; not reachable from the app)
create or replace function private.new_invite(p_uses int default 10, p_days int default 60, p_note text default null)
returns text
language plpgsql
security definer
set search_path to ''
as $$
declare v_code text;
begin
  v_code := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));
  insert into private.invite_codes (code, uses_left, expires_at, note)
  values (v_code, greatest(p_uses, 0), now() + make_interval(days => p_days), p_note);
  return 'https://strongby.app/?invite=' || v_code;
end $$;

create or replace function private.revoke_invite(p_code text)
returns text
language sql
security definer
set search_path to ''
as $$
  update private.invite_codes set uses_left = 0 where code = upper(btrim(p_code));
  select 'revoked ' || upper(btrim(p_code));
$$;

revoke all on function private.new_invite(int, int, text), private.revoke_invite(text) from public, anon, authenticated;
