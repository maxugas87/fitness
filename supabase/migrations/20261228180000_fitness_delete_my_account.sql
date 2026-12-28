-- Self-service account deletion (Settings → Delete my account).
-- Removes the auth user (which cascades to plan_docs, push_subscriptions, push_reminders,
-- referral_codes and referrals they made) and every row keyed by their email.
-- The owner/admin account can't delete itself here, so the hub can't be locked out by accident.
create or replace function public.delete_my_account(p_confirm text)
returns text
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
begin
  if v_uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_confirm is distinct from 'DELETE' then raise exception 'type DELETE to confirm'; end if;
  if exists (select 1 from private.admins a where a.user_id = v_uid) then
    raise exception 'the owner account can''t be deleted from the app';
  end if;

  select lower(email) into v_email from auth.users where id = v_uid;

  delete from private.referrals          where referred_id = v_uid;
  delete from private.invite_redemptions where email = v_email;
  delete from private.promo_free_entries where email = v_email;
  delete from public.access_requests     where email = v_email;
  delete from private.allowed_emails     where email = v_email;
  delete from auth.users                 where id = v_uid;   -- cascades the rest, and ends all sessions

  return 'deleted';
end $$;
revoke all on function public.delete_my_account(text) from public, anon;
grant execute on function public.delete_my_account(text) to authenticated;
