# DoorToSeat

**Know when to get ready and when to leave, based on your own real commutes — from your front door to your seat in class.**

Map apps estimate the trip to a building's entrance. Students are late because of everything else: getting ready, the elevator, the walk to the right room. DoorToSeat records those moments on real mornings and counts back from your next class:

```
07:35  Start getting ready   (your median: 37 min)
08:12  Ready                 (ready → out the door: 5 min)
08:17  Leave home            (door to seat for this room: 38 min)
08:55  Seated                (5 min before class)
09:00  Class starts
```

It needs no transit data, map API, account, or location access, so it works for students in any country.

Built for [GenHacks 2026](https://genhacks-open.devpost.com/) (Open track).

## Features (iPhone)

- **Weekly timetable**: add classes by hand (one class can repeat on several weekdays) or **import a screenshot** of your timetable. The screenshot is read on the iPhone with Apple Vision: weekday headers give the columns, hour labels give the time scale, and each block becomes a class you confirm or fix before saving. The first class of each day is the one DoorToSeat plans the commute for.
- **Places you leave from**: dorm, studio, family home. Door-to-seat records are kept per place, and you choose today's place on the Today tab.
- **Record a commute**: tap *Start getting ready → Ready → Leave home → Seated*. You can start from *Leave home*. *Building entrance* is an optional mark that measures the time between the entrance and your seat.
- **Measure a route any time**: a practice run (stopwatch button on Today) records door-to-seat for a place and room without a class — an evening walk counts the same. Practice runs feed the "this room" estimate.
- **Record without opening the app**: big *Leave home* / *Seated* buttons on Today, plus App Shortcuts for Siri ("I'm leaving with DoorToSeat"), the Shortcuts app and Back Tap.
- **Skip a class**: not going to the first class? Skip it for that day and the next class becomes the commute.
- **Personal timeline**: door-to-seat time uses the most specific records that exist (at least 3): this place → this room at a similar class time, then this place → this room, then the same building. Getting-ready and ready-to-door times use all your mornings. Until there are 3 records, your own first estimate is used. The screen shows which rule and how many records each time uses.
- **Usual or Safe**: *Usual* plans with the median of your last 7 records; *Safe* plans for slower days (80th percentile).
- **Local notifications** for starting to get ready, finishing, and leaving, for the next week of school days. Reminders are replaced whenever the timetable, place, or estimates change; steps you already recorded are not notified. Days off can be skipped.
- **Records**: fix a wrong tap, fill in a missed one, add a note, see seated-vs-target, delete, export everything as CSV.
- **Sample mode**: a timetable and a few weeks of made-up commutes for trying the app instantly. Sample data is stored separately and never mixes with real records.

Planned next: Apple Watch buttons for *Leave home* and *Seated* (Watch Connectivity), and alarm-style reminders.

## Run it

Requirements: Xcode 27.2 or later, an iPhone on the deployment target set in the project (Target → General → Minimum Deployments; lower it if your iPhone runs an older iOS).

1. Open `DoorToSeat.xcodeproj`.
2. Xcode → Settings → Accounts: sign in with your Apple Account.
3. Target **DoorToSeat** → **Signing & Capabilities**: choose your Team (a free Personal Team works). Change the bundle identifier if it is taken.
4. Connect your iPhone, select it as the run destination, and press Run. On the iPhone, allow Developer Mode if asked.
5. Allow notifications when the app asks.

With a free Personal Team the installed app expires after 7 days. Export your records (Records → Export CSV) before reinstalling or deleting the app.

## Checks

1. **Calculation**: class 09:00, seated 5 min before, door to seat 38, ready → door 5, getting ready 37 → 07:35 / 08:12 / 08:17 / 08:55.
2. **Notifications at home**: Settings → *Send a test notification in 1 minute*, then lock the iPhone. Then set a class a few minutes ahead, wait for the leave reminder, change the class time, and confirm the old reminder does not arrive.
3. **Records**: start a commute, quit the app, reopen it and continue. Edit a wrong time; the timeline updates.
4. **Per-room and per-place travel**: records for a different room or a different starting place do not change this route's door-to-seat time.
5. **Screenshot import**: import a timetable screenshot; check that days, start times, names and rooms are right before saving.
6. **Usual vs Safe**: with 3+ records, Safe gives an equal or earlier leave time than Usual.

## Tools and sources

- Swift, SwiftUI, Observation, UserNotifications, PhotosUI, Vision text recognition, App Intents (Apple).
- Development assistance: Claude (Anthropic) and Codex (OpenAI).
- Verified on the iPhone 17 simulator running iOS 27.2: the app builds and launches, and enabling Sample mode in Settings displays the Today timeline for six sample commutes. Physical iPhone installation and lock-screen notifications still need verification.
