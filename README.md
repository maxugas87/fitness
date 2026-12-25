# Gym training planner

A free web app that builds a weekly gym plan from real class schedules. Enter a ZIP code and pick up to 5 nearby Crunch Fitness gyms. The app lays out lifting days, class days and rest days, and gives each class a **Book** button that opens it in the Crunch app once booking opens. It also has an editable lifting program, a workout log, a weigh-in tracker and a calorie estimate.

- **Install:** open the site on your phone, then use Add to Home Screen (Safari share menu on iPhone, ⋮ menu in Chrome on Android). It opens full screen and works offline.
- **Privacy:** everything you enter stays in your own browser. There are no accounts and no server, and nothing is sent anywhere. Use *Download backup* in the app to keep a copy.
- **Schedules:** a GitHub Action (`.github/workflows/refresh.yml`) pulls the gym list and the next 9 days of classes every Sunday and commits them to `data/`. You can also run it by hand from the Actions tab.

Not affiliated with or endorsed by Crunch Fitness. Class data comes from Crunch's public website, so check the Crunch app for live spots. Weight and calorie figures are estimates, not medical advice.

ZIP code coordinates come from the [`zipcodes`](https://www.npmjs.com/package/zipcodes) package (BSD license).
