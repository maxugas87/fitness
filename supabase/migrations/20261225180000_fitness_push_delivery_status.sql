-- Record the push service's answer for each reminder, for troubleshooting
alter table public.push_reminders add column if not exists push_status text check (push_status is null or length(push_status) <= 200);
