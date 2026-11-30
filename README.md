# Spartakus

A personal iOS / iPadOS / macOS app that turns Oura Ring and Apple Health data into **Beanspruchung** (`exertion` in
the code), **Tagesform** (`recovery`) and **training load**. SwiftUI, Swift 6, SQLite through GRDB (the only
third-party dependency), iOS 18+ / macOS 15+. UI labels are German.

```
Spartakus.xcodeproj      app project (one multiplatform target)
Spartakus/               app: HealthKit importer, CloudKit, Oura OAuth glue, SwiftUI views
SpartakusCore/              Swift package, Foundation only: models, dedup, calculations, Oura client, sync
SpartakusStore/          Swift package: the local SQLite database (GRDB)
Config/                  entitlements (iOS and macOS)
scripts/test-core.sh     runs the SpartakusCore tests
scripts/test-store.sh    runs the SpartakusStore tests
```

All logic that can be wrong in interesting ways (dedup, exertion, recovery, load, sleep need and debt, journal
auto tags and impact analysis, Oura OAuth/import, sleep session building, sync orchestration, recomputing
cached days) lives in `SpartakusCore` and is tested with `swift test`; the database is `SpartakusStore`, tested
against a database in memory. The app target only adapts HealthKit, CloudKit, Keychain and
`ASWebAuthenticationSession` to the protocols defined there.

## Setup

1. Open `Spartakus.xcodeproj` in Xcode 16 or newer.
2. Target *Spartakus* → *Signing & Capabilities*: choose your team. The bundle ID is `de.rocu.spartakus`.
   Entitlements live in `Config/`: iOS gets HealthKit; macOS gets App Sandbox, outgoing connections and a
   keychain access group. Apple's Mac provisioning profiles don't offer HealthKit; the access group makes
   Xcode provision the Mac build so the data protection keychain works.
3. Run on an iPhone (HealthKit has real data only on iPhone / iPad). On the Mac the app works with Oura
   data only; Apple Health is not available there.
4. In the app: *Einstellungen* → *Health-Zugriff anfragen*, then connect Oura (below).

Command line:

```sh
xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
./scripts/test-core.sh        # = swift test in SpartakusCore
./scripts/test-store.sh       # = swift test in SpartakusStore
```

To install on a connected iPhone (cable or paired over Wi-Fi, Developer Mode on), run
`./scripts/install-ios.sh [device]`: it builds, installs and launches the app.

To install on this Mac, run `./scripts/install-mac.sh`. It builds a Release signed with the project's team
(`-allowProvisioningUpdates` creates the profile) and copies the app to `/Applications`. Builds without a
provisioning profile can't use the data protection keychain; on macOS the Oura token then falls back to the
login keychain.

If `xcode-select` points at the Command Line Tools, prefix with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (or run `sudo xcode-select -s /Applications/Xcode.app`).

## Demo data

The simulator has no Apple Health, and CloudKit day packages don't reach it. Launched with `--demo`, the app
shows invented data instead: fourteen months of nights, three months of heart rate and workouts, a journal and
a running beta-blocker phase (`DemoData` in `SpartakusCore`). The same moment always gives the same data.

```sh
xcrun simctl launch --terminate-running-process booted de.rocu.spartakus --demo   # iPhone or iPad simulator
open -n /Applications/Spartakus.app --args --demo                                # Mac
```

The Mac app must be a build that knows the flag (`./scripts/install-mac.sh`); an older one ignores it and starts
on the real data.

In Xcode: *Product* → *Scheme* → *Edit Scheme…* → *Run* → *Arguments* → `--demo`.

Two more arguments work together with `--demo`:

- `--empty` starts the app as on its first day, with nothing to import.
- `--calibrating` lets the beta-blocker phase start two days ago, so Heute shows a baseline that is still forming.
- `--problem <kind>` raises a failed action of that kind after the start and lists it under Synchronisierung:
  `offline`, `icloud-account`, `icloud`, `health-access`, `health`, `oura-setup`, `oura-reconnect`, `oura-denied`,
  `oura`, `newer`, `unknown`. With `--in-settings` the message belongs to the settings (on the Mac their window).
- `--igel <moment>` shows one moment of the Fitness-Igel on Heute, whatever the demo day says: `warmup`,
  `welcome`, `waiting`, `measure`, `bedtime`, `late`, `enough`, `leaves`, `proud`, `rest`, `half`, `night`, `ready`.

`--legacy-store-check` (debug builds) writes an old SwiftData store with one journal day, goal and override into
a temporary folder, migrates it and prints `legacy-store-check: ok` or what went missing.

Demo data lives in a database in memory and in settings that start empty on every launch. In this mode the app
creates no HealthKit, Oura, CloudKit or iCloud key-value object and leaves the Keychain alone, so nothing invented
can reach the real data or other devices. An unsigned build runs too.

## Oura app registration

Personal access tokens are gone, so the app uses OAuth2.

1. Go to <https://cloud.ouraring.com/oauth/applications> and create an application.
2. Redirect URI: `spartakus://oauth/oura` (must match exactly).
3. Scopes used: `daily`, `heartrate`, `workout`.
4. In Spartakus → *Einstellungen* → *Oura*: enter the **Client-ID** and tap *Mit Oura verbinden*.

Two flows are supported; which one runs depends on whether you enter a client secret:

| | Client-side flow (default) | Code flow + PKCE |
|---|---|---|
| When | no client secret entered | client secret entered |
| Secret on device | no | yes (stored in the Keychain) |
| Token lifetime | 30 days, no refresh | short access token, automatic refresh |
| You do | reconnect every 30 days | nothing |

Oura refresh tokens are single-use. The authenticator serialises refreshes so concurrent requests never burn the
same refresh token, and stores the rotated token right away. Tokens are kept in the Keychain
(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), never in UserDefaults.

Notes: unapproved Oura applications are limited to 10 users, which is fine for personal use. Oura's docs do not
say whether custom URL schemes are accepted as redirect URIs; if the portal rejects `spartakus://oauth/oura`,
tell me and we switch to a universal-link redirect. The v2 field names in `SpartakusCore/Sources/SpartakusCore/Oura/OuraModels.swift`
follow the public v2 API; every field except the IDs and timestamps is optional, so missing fields don't break
decoding.

## Data model and sync

Every source maps to three canonical models in `SpartakusCore`, each carrying `source` + `sourceRecordID`:
`Workout`, `HeartRateSample`, `NightlyRecovery` (plus `DailyActivity` for active energy, `VitalSample` for
walking heart rate, heart rate recovery after 1 min and VO₂max, `MindfulSession` for HealthKit mindful
minutes and `DaylightSample` for the Apple Watch's time in daylight, all read from HealthKit for the last 3 years).
`DaylightCalculator` computes a day's daylight by origin (`DaylightPart`: the watch, each outdoor training) for the
card on Heute and for daylight goals; it is derived on every device, never stored or synced (see Scores).

Each `Workout` carries its sport as an `ActivityType` key (named after `HKWorkoutActivityType`; Oura and Garmin
names map onto the same keys, unknown keys are kept) plus optional facts: active duration, GPS track, indoor flag
and the track's start rounded to two decimals. The track itself is a `WorkoutTrack` (every location of every route
of the recording) kept apart from the recording. HealthKit re-reads the workouts of the last sync window because
routes arrive after the workout, but reads a route only until its track is stored. The coarse `category` stays as
each source set it and still drives dedup. Terms: `GLOSSARY.md`.

**Storage** (`SpartakusStore`, `DECISIONS.md`, 9). One SQLite database (`spartakus.sqlite`, a GRDB pool, so the
screen reads while a sync writes). Records keep their JSON next to the columns they are looked up by. Heart rate is
one compressed series per UTC day, source and app (`HeartRateSeries`) at the source's own resolution; a sample's
identity is its source, app and time to the millisecond, so a source that delivers it again replaces it. Tracks
have a table of their own. Daily loads and trainings are cached and recomputed by `LoadRecomputer`. Versions before
the database kept everything in SwiftData: on the first start in the foreground the journal, goals and overrides
are copied over (`LegacyStore`), then the old files are moved aside into
`SwiftData-<timestamp>`, never deleted; everything else is imported again. A damaged database (not one that only
can't be opened right now) is moved aside into `broken-<timestamp>` and imported again.

| Source | `DataSource` | How it syncs |
|---|---|---|
| Garmin Connect API (phase 2) | `garminAPI` | interface only: `GarminConnectClient`, `FITDecoding`, `GarminImporter` |
| HealthKit, recorded on an Apple Watch | `appleWatch` | anchored queries (incremental, deletions) |
| HealthKit, written by Garmin Connect | `garminViaHealthKit` | anchored queries |
| Oura API | `ouraAPI` | date window: last sync − 3 days … tomorrow, replaced as a whole |
| HealthKit, written by the Oura app | `ouraViaHealthKit` | anchored queries |
| HealthKit, written by the Whoop app | `whoopViaHealthKit` | anchored queries |
| anything else in HealthKit | `otherHealthKit` | anchored queries |

HealthKit sources are classified by `HKSource.bundleIdentifier` and `productType`
(`HealthKitSourceClassifier`); the bundle ID is stored on every record.

**Sync stages.** A sync first imports the regular window. `SyncCoordinator` compares what a source delivers with
what is stored and only the days whose records really changed are recomputed and packed. Then the screen is
refreshed and the recently changed days are uploaded (at most 30 packages, and a few tracks). Only after that,
`AppModel.runHistoryWork` backfills all-day heart rate back to 120 days (training load and the baselines need it),
then older nights, older trainings (a quarter per step, with their heart rate at full resolution and their tracks)
and the rest of the all-day heart rate (two weeks per step), each newest first (`HistoryBackfill`; progress lives
in each importer's anchor), and uploads the remaining packages in portions of
20, newest first. Days still to upload are kept in `UserDefaults`, so an interrupted run continues where it
stopped. A new sync cancels the history work between two steps and restarts it afterwards. The first sync reads
two weeks of heart rate; the rest comes with the history.

Health nights are read again only where their samples changed: anchored queries over sleep, HRV, resting heart
rate, breathing rate and blood oxygen name the days; a deletion, the first sync or twelve hours since the last full
read take the whole window. Health reports deleted heart rate only by UUID, which a series doesn't keep: a deletion
re-reads and replaces the last seven days.

Every run is recorded under *Einstellungen → Synchronisierung → Protokoll* (trigger, background or not, seconds per
phase, records, deletions, recomputed days, packages and bytes; `SyncTrace`) and as signpost intervals for
Instruments. *Messwerte* there reads how finely each source records heart rate inside the last 20 trainings and
counts the database.

**In the background** (`Services/Background.swift`, `App/AppDelegate.swift`):

- HealthKit background delivery (workouts immediately; sleep, HRV, resting HR, HR recovery hourly) wakes the
  source device and runs the regular stage. Health wakes are throttled to 15 minutes (workouts to one), a locked
  iPhone is skipped (Health can't be read then), and a skipped wake makes the next foreground start sync.
- `BGAppRefreshTask` `de.rocu.spartakus.refresh` runs the regular stage now and then.
- Health wakes never ask Oura (it comes with starts, coming back, pulling, the button and background refresh, there
  at most every two hours). In the background and after Health wakes, day packages go up at most every 30 minutes,
  at once when the import brought a new or changed workout.
- Nothing is refreshed for the screen in the background: Heute, the trainings and the journal analysis are marked
  stale and refreshed when the app is active again, Trends when it shows. Settings from another device wait for
  the foreground before every day is recomputed; days a changed peak moved wait for the foreground or power.
- `BGProcessingTask` `de.rocu.spartakus.history` (network + power, usually at night) runs the history work; a
  background wake never starts it. On a locked iPhone (Health can't be read then, which is how the night usually
  finds it) it skips the import and the history, recomputes what background runs left and uploads what is still
  pending.
- Until the database had its first full import in the foreground (Health on a source, iCloud on a receiver),
  background wakes leave it alone. Health wakes while the app starts in the foreground are left to the start's sync.
- Receivers subscribe to the CloudKit zone (`CKRecordZoneSubscription`, silent push) and fetch new packages as
  soon as the source uploads them, as long as the app is running (also in the background).
- Identifiers and background modes are in `Config/Spartakus-Info.plist`; entitlements: `aps-environment` (iOS,
  macOS) and HealthKit background delivery (iOS). The App ID needs Push Notifications.

Coming back to the app syncs when the last sync is over ten minutes old.

Sync is idempotent: records are upserted by `source:recordID` (heart rate by source, app and time), HealthKit
deletions remove records, and window syncs (Oura, HealthKit sleep / HRV / energy) delete whatever the source no
longer delivers inside the window; a full read that finds nothing (access revoked, say) deletes nothing. Running the same sync twice gives the same store. Garmin plugs in by
implementing `GarminConnectClient` and `FITDecoding` and adding a `GarminImporter` to the importer list in
`AppModel.importers`.

## iCloud: Health data on Mac and iPad

The Mac has no Health database, so the iPhone ships its data through the private iCloud database.
Each device has a role (*Einstellungen → iCloud → Rolle dieses Geräts*, stored per device):

- **Datenquelle** (default on iPhone): imports Apple Health and Oura as usual, then `PackageUploader`
  builds one `DayPackage` per local day and uploads it to CloudKit. A package (version 2, `DECISIONS.md`, 10)
  holds that day's workouts (by start), nights (by wake-up), active energy, vitals, mindful sessions, daylight
  and every heart-rate sample, delta-coded per source and app (`PackedSeries`). Packages are JSON, zlib
  compressed, with a content hash; only days whose hash changed are uploaded again. A day without data gets no
  package, and a day that lost its data loses it, also one before the earliest data left or of deleted Oura data.
  Every recording's track goes up once as a record of its own and is removed when its recording goes.
- **Empfänger** (default on Mac and iPad): imports nothing itself. `CloudImporter` fetches changed packages a page
  at a time with a CloudKit server change token (like an anchor), stores each page with its token, and each
  package replaces everything the receiver has for that day, so it mirrors the source device; a deleted package
  empties its day in the time zone it came in (a day it never received has nothing to empty). Dedup, exertion, recovery and load then run locally as usual. A
  track is fetched the first time its training is opened and kept.

CloudKit layout: container `iCloud.de.rocu.spartakus`, private database, zone `Spartakus2`, record types
`DayPackage` (record name = day, fields `day`, `version`, `contentHash`, asset `payload`) and `Track` (record name
= the recording's `source:recordID`, fields `workout`, `start`, asset `points`; receivers fetch changes without
the asset). A receiver with an older app refuses packages of a newer `version` without moving its change token,
so nothing is lost. The old zone `Spartakus` holds version 1 and one marker package of version 2, so an older app
says "newer version" instead of going stale; delete it in the CloudKit console once every device is updated.

Settings, manual overrides and the journal sync through iCloud key-value storage: the metrics settings with last
writer wins, the override log as `LoggedOverride`s (stable id + creation time) merged by id, so every device
replays the same sequence, and the journal (key `journal`) merged per day: the entry with the later `modifiedAt`
wins, custom tags merge by id the same way (`Journal.merge`, commutative and idempotent). Every device can write
the journal, including receivers; the database keeps the local copy.
Auto tags are never synced, each device derives them from its data; only their deselection is part of an entry.
Goals (key `goals`) merge by id the same way (`GoalSet.merge`); a deleted goal stays as a marker (`isDeleted`) so
it wins over older edits; the database keeps them too.
Why not CloudKit records: `DECISIONS.md`, 3.

Mindful sessions and daylight travel in the day packages as optional fields (`mindful`, `daylight`), left out when
empty, so packages of days without them keep their hash and older receivers ignore them. Days that only gain
daylight are uploaded without recomputing their load.

Development builds use CloudKit's development environment. Before a TestFlight/App Store build, deploy the
schema to production in the CloudKit console.

## Deduplication

Several devices are worn at once (Oura, Apple Watch, Garmin, earlier Whoop), so the same workout arrives
many times: Garmin → Apple Health (possibly twice, or from two Garmin devices), Apple Watch, Oura API,
Oura → Apple Health, Whoop → Apple Health, and later the Garmin API. Dedup never changes stored data; it runs
on every read and is deterministic (input order does not matter, re-running on its own output gives the same
result).

**Workouts** (`WorkoutDeduplicator`)

- Two workouts are duplicates when they overlap at all **and** their activity types are compatible **and** one of:
  - overlap / union ≥ 0.5,
  - start and end are each within ±5 min,
  - the same category (not `other`) and ≥ 80 % of the shorter one lies inside the longer one. This catches a
    recording started late or stopped early, while a short walk detected during a ride stays separate.
- Activity types map to coarse categories (running, cycling, walking, …). `other` is compatible with
  everything; walking ↔ hiking, running ↔ hiking and strength ↔ cardio are also compatible.
- Records of the same source follow the same rules: two Garmin devices both appear as "Garmin via Health", and
  Garmin Connect sometimes writes a workout twice. Back-to-back workouts never merge because they don't overlap.
- A merged workout spans all of its members (earliest start to latest end); its exertion is computed over that
  span, so a late-started recording on the primary device doesn't shorten the workout.
- Clustering is greedy in priority order: the best source seeds a cluster, and every later record joins the
  cluster whose *primary* it matches best. Matching against the primary (not any member) prevents chains
  A≈B≈C from gluing unrelated workouts together.
- Primary = highest data-quality source. Default (configurable in Einstellungen → Quellen-Priorität):
  Garmin API > Apple Watch > Garmin via Health > Whoop via Health > Oura API > Oura via Health > other Health.
  A saved list gains newly added sources at the end.
- All members stay linked; the UI shows "Aus N Quellen zusammengeführt".

**Training values** (`TrainingBuilder`): each cluster becomes one `Training` that takes every value from one
member and remembers which source it came from. Values are never summed or averaged across sources. These rules
are assumptions until checked against real data:

- *Candidates* for a value: members that have it and last ≥ 90 % as long as the longest member (a late-started
  recording has too little distance and calories). If none has it, the longest member that has it.
- *Distance*: candidates with a GPS track first, then priority. An Oura distance without a track counts only for
  running, walking and hiking; Oura API and Oura via Health are one device, so a track of either counts for both.
  Indoor distance counts.
- *Calories*: the candidate with the highest priority. *Duration*: the active duration of the highest-priority
  member that has one, else the span.
- *Sport*: the first member by priority whose sport isn't "Workout". *Effort*: TRIMP over the span, as above.
- *Outdoors*: any track; else the first indoor flag; else the sport's default. *Location*: the first coordinates.

Trainings are cached per day next to the daily loads (`TrainingRecord`) and recomputed by the same triggers.

To check these rules, Einstellungen → Trainingsdaten exportieren writes every training as JSON (`TrainingExport`),
newest first: the chosen `Training` with each value's source, every member's raw values with `chosenFor` (the values
taken from it), and `disagreements`, the measures on which members differ by more than 5 % or that only some of
them have. The file holds health data and goes only where the user saves it; the app sends it nowhere.

**Manual overrides** are stored as an ordered log and replayed on every read, so they survive re-syncs:

- *Trennen* on a member records `detach(member, from: others)`: that record may never be clustered with those
  records again. It can still match records from new sources.
- *Zusammenführen* records `merge([refs])`: those records always form one workout, which new matching
  sources can still join. A later merge cancels an earlier detach and vice versa.
- Overrides that point at deleted records are ignored.

**Heart rate** (`HeartRateDeduplicator`): samples go into 1-minute buckets. Per bucket only *one* source is used:
first a source that recorded a workout covering that minute (dense workout HR beats sparse all-day HR), then
source priority, then sample count. Exertion and zones use every sample of that source (`readings`); the night's
lowest heart rate and its curve use the minute's mean (`deduplicate`). Nothing is ever summed across sources.

**Nights** (`NightlyRecoveryResolver`): one `NightlyRecovery` per night (keyed by wake-up day). Oura API is
primary; HealthKit is the fallback and fills fields the primary lacks (e.g. temperature, lowest HR). HealthKit
sleep stages are turned into sessions by `SleepSessionBuilder` (gaps ≤ 1 h merge, longest session per wake-up
day wins).

Tested cases include: one ride from three sources, Garmin API beating everything, back-to-back workouts,
touching workouts within the ±5 min tolerance, a long ride containing a short Oura walk, a late-started Watch
ride plus a duplicated Garmin ride, two devices of the same source, partial overlaps
around the 0.5 threshold, time zone labels and a DST switch, no chaining, re-sync after detach/merge, and the
full day pipeline (three copies of a ride produce the same exertion as one).

## Scores

All formulas are in `SpartakusCore/Sources/SpartakusCore/Calculations`, the parameters in `MetricsSettings` and the
config structs next to each formula.

**Heart-rate bounds.** Max HR = 208 − 0.7 × age, or manual, or from workouts (held peaks, see medication phases
below; `DECISIONS.md`, 8). Resting HR = override, else the median nightly lowest HR of the last 30 nights. With
medication phases both come from the phase the day lies in.

**Exertion (Beanspruchung, 0–100).** Banister TRIMP per minute over the whole day:
`TRIMP = Σ Δt[min] · HRr · a · e^(b · HRr)` with `HRr = (HR − rest) / (max − rest)`,
a/b = 0.64/1.92 (male), 0.86/1.67 (female), averaged when unspecified. Minutes below 15 % HRR count zero so
sitting and sleep don't accumulate. A sample holds until the next one, at most 10 min (sparse Oura data is
5-minutely). Exertion = `100 · (1 − e^(−TRIMP / k))` with k = 250 / ln 7 ≈ 128.5, so TRIMP 250 → 86
(`DECISIONS.md`, 11). The app shows it rounded down. Per-workout exertion uses the same formula over the workout window. Days are local calendar days; workouts belong to the day they
start in (in their own time zone if known).

**Recovery (Tagesform, 0–100).** A weighted mean of contributor scores, like Oura's readiness (`RecoveryCalculator`,
constants in `ReadinessConfig`, not persisted; `DECISIONS.md`, 4). Baselines are the 60 nights before, same
medication segment, robust (median and 1.4826 · MAD with a floor). Each contributor scores 0–100 with the levels
Optimal ≥ 85, Gut ≥ 70, Mäßig ≥ 60, Achtung < 60:

| Contributor | Input | Weight |
|---|---|---|
| HRV-Status | mean ln(HRV) of the last 7 nights (≥ 3) against baseline ± 0.5 SD (Plews, Garmin's HRV status) | 0.22 |
| Ruhepuls | lowest HR, SD at least max(1.5 bpm, 3 %) | 0.20 |
| Schlaf letzte Nacht | slept − dynamic need of that night | 0.14 |
| Schlafbalance | debt after the night (14 nights) | 0.10 |
| HRV letzte Nacht | ln(HRV) of the night | 0.08 |
| Körpertemperatur | \|deviation\| beyond 0.3 °C | 0.08 |
| Aktivität vom Vortag | yesterday's exertion − mean of the 28 days before | 0.06 |
| Schlafzeitenkonstanz | mean minutes off the usual sleep start and wake time, 7 nights | 0.05 |
| Aktivitätsbalance | ACWR of yesterday | 0.04 |
| Atemfrequenz | breaths/min while asleep | 0.03 |
| Blutsauerstoff | SpO₂ while asleep, only band and limit | 0 |

Deviations map through one curve over a "badness" z (0 → 92, 1 → 80, 2 → 60, 3 → 35), so leaving the personal
band (±2 SD) means Achtung. HRV of one metric is never compared with the other (Oura rMSSD vs. HealthKit SDNN).
Missing contributors drop out and the rest is normalised; each contributor's deduction `weight · (100 − score)`
explains the total. An acute limit keeps the mean from averaging alarms away: the total is at most an acute
score (resting HR, HRV of the night, temperature, breathing, SpO₂) + 35, sleep + 45; two vitals outside their band
cap it at 69, three at 59. Green ≥ 70, yellow 60–69, red < 60. With fewer than 14 baseline nights the ring shows
"Kalibrierung".

**Night vitals.** Heart rate, breathing rate, temperature, SpO₂ and HRV of the night, each as a dot in its
personal band (±2 robust SD; temperature ±0.6 °C), like Apple's vitals. "Auffällig" when one is outside in the
direction that hurts.

**Sleep need and debt** (`Sleep.swift`, constants in `SleepConfig`, not persisted). Need of a night =
`sleepNeedHours` + 0.18 min per exertion point of the day before + ⅕ of the debt before the night, at most 45 min
(a big debt is paid back over several nights, not with an 11-hour night). Debt = running sum
over the last 14 nights of (base + exertion part − slept), floored at 0 after every night; nights without data add
nothing. The payback is left out of the deficits on purpose, so sleeping the full need actually reduces the debt.
"Nach Plan in N Nächten halbiert" simulates nights that get their full need. Sleep performance (Schlaf ring) is
slept / need of that night.

**Naps** (`DECISIONS.md`, 5). Oura's sleeps other than the day's main sleep (`long_sleep`, else the longest of at
least 3 h) and HealthKit sessions apart from the night (a short session ending 10–22 h is never the night) are
imported as naps. A nap ending before noon counts toward the night ending that morning, a later one toward the
coming night; naps inside the resolved main sleep are ignored and per night only the highest-priority source's
naps count. They add to "slept" for need, debt, the sleep contributor and the Schlaf ring, and today's naps
shorten tonight's remaining need and so move the bedtime later. A source's night only wins when it is at least
half as long as the longest night another source saw.

**Recovery and the dynamic need** (`DECISIONS.md`, 1). The sleep contributor compares with the need of that very
night, so past recovery values change when exertion or earlier nights change. `MetricsEngine.recoveryHistory`
builds the inputs (nights, needs, exertions, ACWR, sleep times) once and scores every night against its own window
in linear time (used by the journal analysis).

**Regularity.** Last night's sleep start and wake-up against the medians of the 14 nights before, on an axis of
minutes since noon of the day before the wake-up (medians work across midnight). At least 3 nights.

**Bedtime.** Learned wake time (median of the last 14 nights of the same kind, workday or weekend by wake-up day,
within 90 days; all nights when fewer than 3) − tonight's need (exertion of today so far, debt after last night) −
typical latency (median time in bed − asleep of the last 14 nights, 12 min without data). The result stays within
30 min of the usual bedtime (median sleep start of the same nights − latency): regular times matter more than
paying back debt in one night. When that cuts the need short, the card says so and shows the ideal time.

**Tiefpunkt-Timing.** Lowest centred 10-minute rolling mean of the deduplicated heart-rate minutes inside the sleep
window; "spät" when it lies in the second half of the night. Cached per night with the daily loads
(`daily_load.nadir`, so the history works wherever there is all-day heart rate).

**Journal** (`Journal/`). Per day a set of manual tag ids and `confirmed` (saved). Default catalog: Alkohol,
Spätes Essen, Bildschirm im Bett, Stress, Magnesium, Koffein spät, Spät gearbeitet, Sauna, Reise, Krank, Lesen im
Bett, Viel Zucker, Massage, Schlafmaske, plus custom tags. Auto tags are derived from data, also for the past, and
can be turned off per day: Hohe Beanspruchung (exertion ≥ 65), Spätes Training (a workout ends < 3 h before the sleep start),
Ruhetag (exertion < 30, no workout), Krafttraining, Langes Training (≥ 90 min), Spät ins Bett (sleep start ≥ 45 min
after the 14-night median), Yoga (mobility workouts), Meditation (mindful minutes > 0). Tags never change a
baseline; medication phases stay a separate concept (`DECISIONS.md`, 2).

**Impact analysis** (`ImpactAnalyzer`). A tag on day D is compared with the night that ends on D + 1: recovery,
HRV (most common metric only), resting HR, minutes asleep and the clock time of the lowest heart rate. Manual
tags count only on saved days (a tag not picked = no; custom tags only on days saved after they were created),
auto tags on every day that has the data to judge them (a turned-off auto tag counts as no). Mean with − mean
without plus a Welch interval (t quantile by Cornish–Fisher), at least 5 days in each group. "Eindeutig" when the
interval excludes 0, else "Noch unsicher"; below 5 days "Zu wenige Tage". A guided pause from a tag ("Alkoholpause ·
14 Tage") is an idea, not built: what counts as a pause day and what the comparison shows are not decided.

**Medication phases** (`Medication.swift`, settings *Ich → Medikation*). Beta blockers lower resting and
max HR, so the formula max HR is too high and a change of medication shifts resting HR by several bpm. Phases
(beta blocker, pause, other; start, optional end, max HR source, note) are part of `MetricsSettings` and sync with
it. They cut the calendar into segments (`MedicationSchedule`; overlaps resolve to the later start, days between
phases form their own segments without medication). Per segment:

- Max HR: formula, manual, or from workouts (`DECISIONS.md`, 8). A training's peak is the highest heart rate one
  source held for 10 s, only from sources that record at least every 10 s, without a jump of more than 25 bpm in
  5 s, the lower one when two sources differ by more than 15 bpm (`WorkoutPeakFinder`). A day's estimate is the
  k-th highest peak of the 730 days up to it in its segment, k = 2 + n / 50, from 8 peaks on; days before the
  segment's first estimate use it, days after a long break keep the last one, and without any the last phase of
  the same kind, else the formula. Constants in `MaxHeartRateConfig`. Every training stores its peak (old ones
  too) and every day the max HR it used; a changed peak recomputes exactly the days whose estimate moved.
- Resting HR: phase override, else the 30-night median of nights of the same segment.
- Recovery: the baseline only holds nights of the same segment, so after a change the ring shows
  *Kalibrierung* until 14 nights are collected. Beta-blocker phases weigh resting HR a third.
- Jump detection: resting HR more than 5 bpm from the median of the 30 nights before, 3 nights in a row, in the
  same direction → banner asking whether the medication changed.

All thresholds are assumptions and live in `MedicationConfig`; they are not persisted.

**Trends.** Monthly medians of resting HR; medians per phase (resting HR, walking HR, HR recovery, HRV of the
most common HRV metric) against the days without medication, or per calendar year without phases.

**Training load.** Daily TRIMP (missing days = 0):
Fitness CTL = 42-day EWMA, Fatigue ATL = 7-day EWMA (λ = 1/N), Form TSB = CTL − ATL.
ACWR = 7-day / 28-day EWMA (λ = 2/(N+1)), shown after 21 days of history:
< 0.8 low, 0.8–1.3 sweet spot, 1.3–1.5 caution, > 1.5 high.
Load target (Belastungsziel) = max(7 × CTL at the start of the week, 300 TRIMP) × the course factor.

**Training comparison** (`TrainingComparison`). The Training tab compares the current week (from Monday), month,
year or all time up to today with the previous period up to the same day; a day the previous period lacks
(31 March, 29 February) becomes its last day. All time has no previous period. Measures: duration, effort,
calories, distance and count, filtered to all trainings, a category or a sport. The cumulative line runs to today,
the previous one through its whole period. Bars are days (week, month), months (year) or years (all time), stacked
by the four largest sports plus "Sonstige", with the whole previous unit as a grey bar beside them.

**Goals** (`Goal`, `GoalProgress`). A measure, an optional category or sport, a target in the measure's base unit
and a recurring period: day, week (from Monday), month or year. Progress counts the trainings of the current
period up to today; the mark is the even pace (target × elapsed days / days of the period, today included), with
what is left and the days after today. Day goals also count the days of this week they were reached. Distance
goals need a category or sport. Daylight goals (`GoalMeasure.daylight`, in minutes) have none; they count each
day's daylight instead of trainings, and a daily one draws its line on the daylight card. The measure is a string key (`GoalMeasure`), so measures of newer versions survive
decoding and merging; goals with a measure this version can't compute are kept but not shown.

**Daylight** (`DaylightCalculator`, `SolarCalculator`, decision 7). A day's daylight = the watch's time in daylight
outside outdoor trainings + per outdoor training the larger of the watch's minutes during it and its minutes
between sunrise and sunset. Sunrise and sunset follow NOAA's solar calculator (within a minute of published
times for Berlin), with polar day and night; twilight doesn't count. A training is located at its route's start
(`TrainingLocator`), else at the nearest training within 90 days that has one, else at a reference point of the
time zone (`TimeZoneReference`: a city for common zones, otherwise the standard offset's longitude). Watch samples
reaching into a training count with their share inside it. Indoor trainings never count.

**Target exertion** (decision 12). The middle is yesterday's fitness (CTL) in TRIMP, at least 300 / 7, × a
Tagesform factor × the course, converted into Beanspruchung; the target is that ±7 whole points. The Tagesform
factor compares the day's value with the median of the 28 days before (at least 7 scored, else 85): +1 % per point
above, up to ×1.3, −2 % per point below, down to ×0.3, ×1 without a score. The course (Kurs, a synced setting):
Fitter werden ×1.1, Fitness halten ×1, Ruhepause ×0.5. Yesterday's ACWR counts, so a training doesn't move the
target; a high one caps the course at ×0.5 and turns the day to recovery, like a red Tagesform or the Ruhepause.
With less than 21 days of load history the fixed ranges stay (green 65–85, yellow 50–65, red 20–45, no score
40–55), their middle scaled by the course. The suggestion converts the TRIMP missing to the middle of the range
into minutes at the middle of zone 2 (zone 3 if that would exceed 2 h), e.g. "~45 min Zone 2". Zones are
50/60/70/80/90 % of max HR.

## Known limitations

- Background work depends on iOS: it decides when background tasks run, nothing runs after the app was
  swiped away, and HealthKit data can't be read while the iPhone is locked.
- Between devices only day packages, metrics settings, overrides, the journal and goals are shared; a receiver
  imports nothing itself and shows what the source device uploaded.
- Nights (sleep, resting HR, HRV, temperature, breathing rate, SpO₂) are backfilled for 10 years from Oura and
  HealthKit (`HistoryBackfill.nights`), vitals for 3 years. Trainings are backfilled for 10 years too
  (`HistoryBackfill.trainings`): first the regular window again without heart rate, so stored trainings get newer
  facts, then a quarter per chunk with every heart-rate sample inside each training and its track. All-day heart rate follows as far back as the nights (`HistoryBackfill.heartRate`). Days before the first
  all-day heart rate get their trainings with effort and peaks, but no day exertion, training load or journal auto
  tags (`DerivedDays`). The first sync on a new database and the iCloud upload of ten years take a while, mostly
  at night on power.
- Heart rate Health deletes more than a week back stays until "Komplett neu synchronisieren".
- Only sources that record at least every 10 s inside a training give a peak: old Garmin data through Health and
  the Oura API record less often, so a history of only such trainings keeps the fallback max HR. Cadence lock over
  minutes is not caught by the 10 s rule; the rank and the plausibility checks keep it out.
- The HealthKit importer can't run in the simulator; its heart rate, series expansion, route and night changes are
  built against the SDK but checked only on a device (*Messwerte*, *Protokoll*).
- The SwiftData models (`Records.swift`) and `LegacyStore` stay until every device migrated its old store.
- Settings sync is last writer wins: a device on an older build that changes settings drops the medication
  phases and the course. Update all devices.
- Health doesn't tell an app that read access was denied. With routes denied, every HealthKit training looks
  like one without a track: no member wins the distance for its track, an Oura distance then only counts for
  running, walking and hiking, outdoors comes from the indoor flag or the sport's default, and the training has
  no start location of its own.
- The app icon is empty.
- The journal analysis is a correlation of the morning after; it says nothing about causes, and with few days the
  intervals are wide. Day exertion and Tiefpunkt only exist from the first all-day heart rate on; older days only
  have the effort of their trainings.
- Not drawn yet: empty and first-run states of the journal, a widget for the bedtime.
