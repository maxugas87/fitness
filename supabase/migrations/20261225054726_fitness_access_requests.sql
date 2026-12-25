-- People who are not invited yet can ask for access. They can add a request but never read any.
create table public.access_requests (
  email text primary key check (email = lower(btrim(email)) and email like '%_@_%' and char_length(email) <= 254),
  name text check (char_length(name) <= 80),
  note text check (char_length(note) <= 500),
  status text not null default 'pending' check (status in ('pending', 'approved')),
  created_at timestamptz not null default now()
);
alter table public.access_requests enable row level security;
revoke all on public.access_requests from anon, authenticated, public;
grant insert (email, name, note) on public.access_requests to anon, authenticated;

create policy "anyone can ask for access" on public.access_requests for insert to anon, authenticated
  with check (status = 'pending');

-- When an email is added to the invite list, mark its request approved.
create or replace function private.mark_request_approved()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.access_requests set status = 'approved' where email = new.email;
  return new;
end $$;
revoke all on function private.mark_request_approved() from public, anon, authenticated;
create trigger mark_request_approved after insert on private.allowed_emails
  for each row execute function private.mark_request_approved();

-- Convenience for the owner (run in the SQL editor): select private.approve('friend@example.com');
create or replace function private.approve(p_email text)
returns text language sql security definer set search_path = '' as $$
  insert into private.allowed_emails (email) values (lower(btrim(p_email))) on conflict do nothing;
  select 'approved ' || lower(btrim(p_email));
$$;
revoke all on function private.approve(text) from public, anon, authenticated;
