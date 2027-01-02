# StrongBy

**Pick a date. Get strong by it.** A free web app that builds a weekly gym plan from real class schedules. Enter a ZIP code and pick up to 5 nearby Crunch Fitness gyms. The app lays out lifting days, class days and rest days, and gives each class a **Book** button that opens it in the Crunch app once booking opens. It also has an editable lifting program, a workout log, a weigh-in tracker and a calorie estimate.

- **Address:** https://strongby.app
- **Install:** open the site on your phone, then use Add to Home Screen (Safari share menu on iPhone, ⋮ menu in Chrome on Android). It opens full screen and works offline.
- **Accounts:** the app is invite-only. People sign in with email and password (or an emailed link), and their plan, workouts and weigh-ins sync across devices through Supabase. Row-level security means each person can read only their own data. The database setup is in `supabase/migrations/`.
- **Requests:** people who aren't invited can tap *Request access*. Requests show up in the `access_requests` table (Supabase → Table Editor). Requesters can add a request but can't read any.
- **Approving someone:** in the Supabase SQL editor, run `select private.approve('friend@example.com');`. They can then tap *Create account*. To remove someone, delete their row from `private.allowed_emails`. They lose access to their data right away.
- **Schedules:** a GitHub Action (`.github/workflows/refresh.yml`) pulls the gym list and the next 9 days of classes every Sunday and commits them to `data/`. You can also run it by hand from the Actions tab.

Not affiliated with or endorsed by Crunch Fitness. Class data comes from Crunch's public website, so check the Crunch app for live spots. Weight and calorie figures are estimates, not medical advice.

ZIP code coordinates come from the [`zipcodes`](https://www.npmjs.com/package/zipcodes) package (BSD license).

The Supabase client library (`vendor/supabase-js-2.121.0.js`, MIT license) is included so the app works offline.

## Invite-a-friend giveaway (owner)

Built switched off. Run these in the Supabase SQL editor:

- `select private.promo_on();` shows the popup to signed-in users and starts counting.
- `select private.promo_off();` hides it again. Entries are kept.
- `select * from private.promo_entries() where entries > 0 order by entries desc;` lists who has entries.
- `select private.add_free_entry('name@example.com', 'emailed hello@');` records a free (no-invite) entry.
- `select * from private.promo_draw();` draws the winners once, after the end date. Save the output.

Rules: `/rules/`. Entries count only friends who join with a personal link **and** log a workout before the end date.

## Owner hub: strongby.app/admin/

Overview, people and access requests, invite links, the giveaway (on/off, entries, free entries, the one-time drawing), reminder delivery and a log of changes made in the hub.

- Only accounts in `private.admins` can use it, and only after entering a code from an authenticator app (checked on the server: `aal2`). The first visit walks through setting that up.
- Add another admin: `insert into private.admins (user_id) values ('<auth user id>');`
- Lost the authenticator? In the SQL editor: `delete from auth.mfa_factors where user_id = '<your auth user id>';` then visit the hub again to set it up fresh.

## No-schedule fallback (if Crunch says no)

Built and switched off. Turning it on stops using Crunch's class schedule: class days in the plan say "Class day" with a **Book a class** button that opens the Crunch app, the Book tab becomes one Open-the-Crunch-app button, and booking reminders arrive on class days at each member's "Usual class time" (in Setup) minus the booking window. Nobody types in classes.

- Preview on one device: open `https://strongby.app/?classes=hand` (back: `?classes=auto`). A preview never changes reminders on the server.
- Turn on for everyone: set `data/mode.json` to `{"classes": "hand"}` and push.
- Then stop the schedule pull: disable the "Refresh class schedules" workflow (Actions → workflow → Disable), and update the Help page text that mentions crunch.com.

## Gym habits survey

Public page: https://strongby.app/survey/ (add `?from=reddit` or similar to record where a response came from). Answers go to `public.survey_responses`; visitors can add one but never read any. In the Supabase SQL editor:

- `select * from private.survey_tally();` counts each answer.
- `select created_at, source, answers->>'quit', answers->>'strongby_why', contact from public.survey_responses;` lists the typed answers and emails.
