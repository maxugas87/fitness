-- Public gym habits survey at strongby.app/survey/. Anyone can add a response; nobody can read them through the API.
create table public.survey_responses (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  answers    jsonb not null check (jsonb_typeof(answers) = 'object' and pg_column_size(answers) <= 6000),
  contact    text check (contact like '%_@_%' and char_length(contact) <= 254),
  source     text check (source ~ '^[a-z0-9-]{1,24}$')
);
alter table public.survey_responses enable row level security;
revoke all on public.survey_responses from anon, authenticated, public;
grant insert (answers, contact, source) on public.survey_responses to anon, authenticated;

create policy "anyone can answer the survey" on public.survey_responses for insert to anon, authenticated
  with check (true);

-- Owner, in the SQL editor: select * from private.survey_tally();
-- Typed answers: select created_at, source, answers->>'quit', answers->>'strongby_why', contact from public.survey_responses;
create or replace function private.survey_tally()
returns table (question text, answer text, people bigint, pct numeric)
language sql stable security definer set search_path = '' as $$
  with picks as (
    select r.id, e.key as q, v.val
    from public.survey_responses r
    cross join lateral jsonb_each(r.answers) e
    cross join lateral jsonb_array_elements_text(
      case jsonb_typeof(e.value) when 'array' then e.value else jsonb_build_array(e.value) end) v(val)
    where e.key not in ('quit', 'strongby_why')
  )
  select q, val, count(distinct id),
         round(100.0 * count(distinct id) / (select count(distinct p.id) from picks p where p.q = picks.q), 0)
  from picks group by q, val order by q, 3 desc;
$$;
revoke all on function private.survey_tally() from public, anon, authenticated;
