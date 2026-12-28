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
