# DoorToSeat

**Know when to get ready and when to leave, based on your own real commutes — from your front door to your class building, with the margin you choose to be in your seat on time.**

Map apps guess the walk with an average pace. Students are late because of everything else: getting ready, getting out the door, their own walking speed, the elevator. DoorToSeat records real mornings up to the class building, the last point GPS measures reliably, and counts back from your next class with a margin you set for the walk inside:

```
07:35  Start getting ready   (your median: 37 min)
08:12  Ready                 (ready → out the door: 5 min)
08:17  Leave home            (door to building for this room: 38 min)
08:55  At the building       (5 min before class — your margin)
09:00  Class starts
```

It needs no transit data, map API, or account, so it works for students in any country. Location is optional: with it, leaving home and reaching the class building are recorded automatically, and every location stays on the iPhone.

Built for [GenHacks 2026](https://genhacks-open.devpost.com/) (Open track).

![How DoorToSeat works: timetable, plan, wake-up alarm, automatic trip, record, and each trip updating the next plan](docs/how-it-works.png)

## Features (iPhone)

- **Weekly timetable**: add classes by hand (one class can repeat on several weekdays) or **import a screenshot** of your timetable. The screenshot is read on the iPhone with Apple Vision: weekday headers give the columns, hour labels give the time scale, and each block becomes a class you confirm or fix before saving. The first class of each day is the one DoorToSeat plans the commute for.
- **Places you leave from**: dorm, studio, family home. Trip records are kept per place, and you choose today's place on the Today tab.
- **Record a commute**: tap *Start getting ready → Ready → Leave home → I'm here*. You can start from *Leave home*. *Seated* is an optional mark that measures the time from the entrance to your seat.
- **Automatic tracking (optional)**: pin your home and each class building on a map (search, satellite view, or a pasted map link). With location set to *Always*, iOS region monitoring records the moment you leave home and the moment you reach the building, even when the app is closed. During the trip GPS runs only until you are within 60 m of a class building, then turns off. Walking across campus past other buildings moves the arrival to the building you actually reached. The trip ends at the building; no seat time is guessed, and you can tap *I'm seated* if you want it. Every location stays on the iPhone.
- **Pace on the way**: right after you leave, a notification says whether your usual pace gets you to the building on time, how much faster you need to walk, and, if you will miss your own target, whether you still beat the start of class.
- **Walking data**: steps and distance from the iPhone's motion data are added to each trip. Bus or car rides are detected and left out of walking plans; rushed or relaxed walks are converted to your usual pace before they count.
- **Wake-up alarm (optional)**: a real alarm (AlarmKit, rings through silent mode) at the *start getting ready* time. It moves by itself as your records change the plan.
- **Exam or room change**: change one class meeting's room or start time for that day only.
- **Measure a route any time**: a practice run (stopwatch button on Today) records a trip for a place and room without a class — an evening walk counts the same. Practice runs feed the "this room" estimate.
- **Record without opening the app**: big *Leave home* / *I'm here* buttons on Today, plus App Shortcuts for Siri ("I'm leaving with DoorToSeat"), the Shortcuts app and Back Tap.
- **Skip a class**: not going to the first class? Skip it for that day and the next class becomes the commute.
- **Personal timeline**: door-to-building time uses the most specific records that exist (at least 3): this place → this room at a similar class time, then this place → this room, then the same building. Getting-ready and ready-to-door times use all your mornings. With fewer than 3 records it uses the trips it has; with none, the walking distance between the two map pins; otherwise your own first estimate. The screen shows which rule and how many records each time uses.
- **Usual or Safe**: *Usual* plans with the median of your last 7 records; *Safe* plans for slower days (80th percentile).
- **Local notifications** for starting to get ready, finishing, and leaving, for the next week of school days. Reminders are replaced whenever the timetable, place, or estimates change; steps you already recorded are not notified. Days off can be skipped.
- **Records**: fix a wrong tap, fill in a missed one, add a note, see arrival-vs-target, delete, export everything as CSV.
- **Sample mode**: a timetable and a few weeks of made-up commutes for trying the app instantly. Sample data is stored separately and never mixes with real records.

Planned next: Apple Watch buttons for *Leave home* and *Seated* (Watch Connectivity).

## Run it

Requirements: Xcode 27.2 or later, an iPhone on the deployment target set in the project (Target → General → Minimum Deployments; lower it if your iPhone runs an older iOS).

1. Open `DoorToSeat.xcodeproj`.
2. Xcode → Settings → Accounts: sign in with your Apple Account.
3. Target **DoorToSeat** → **Signing & Capabilities**: choose your Team (a free Personal Team works). Change the bundle identifier if it is taken.
4. Connect your iPhone, select it as the run destination, and press Run. On the iPhone, allow Developer Mode if asked.
5. Allow notifications when the app asks.

With a free Personal Team the installed app expires after 7 days. Export your records (Records → Export CSV) before reinstalling or deleting the app.

## Checks

1. **Calculation**: class 09:00, at the building 5 min before, door to building 38, ready → door 5, getting ready 37 → 07:35 / 08:12 / 08:17 / 08:55.
2. **Notifications at home**: Settings → *Send a test notification in 1 minute*, then lock the iPhone. Then set a class a few minutes ahead, wait for the leave reminder, change the class time, and confirm the old reminder does not arrive.
3. **Records**: start a commute, quit the app, reopen it and continue. Edit a wrong time; the timeline updates.
4. **Per-room and per-place travel**: records for a different room or a different starting place do not change this route's door-to-building time.
5. **Screenshot import**: import a timetable screenshot; check that days, start times, names and rooms are right before saving.
6. **Usual vs Safe**: with 3+ records, Safe gives an equal or earlier leave time than Usual.

## Tools and sources

- Swift, SwiftUI, Observation, UserNotifications, PhotosUI, Vision text recognition, App Intents, Core Location (CLMonitor, region monitoring, live location updates), Core Motion (pedometer, motion activity), MapKit, AlarmKit (Apple).
- Development assistance: Claude (Anthropic) and Codex (OpenAI).
- Tested daily on a physical iPhone 15 (iOS 27.2.1, then 27.3) on real walks to class in December 2026. Field tests found and fixed: a stale region report undoing a departure, arrivals at buildings passed on the way, a class building whose region overlaps home's, the app not being woken after it was closed, and a midnight walk counted as a trip to class. Measured seat times (1 min to a ground-floor room, 5 min with an elevator) are why plans now end at the building with a margin you set. Sample mode also runs in the iOS 27.2 simulator.
