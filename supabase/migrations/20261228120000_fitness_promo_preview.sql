-- Let chosen accounts (the owner) see the giveaway while it is still switched off.
-- Preview users get their real link; entries only count once the giveaway is on.
alter table private.promo add column testers uuid[] not null default '{}';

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
  v_prev boolean;
begin
  if v_uid is null or not private.is_invited() then
    return jsonb_build_object('active', false);
  end if;
  select * into v_p from private.promo where id = 1;
  v_prev := not v_p.active and v_uid = any (v_p.testers);
  if not (v_p.active or v_prev) or now() > v_p.ends_at then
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
    'preview', v_prev,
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
