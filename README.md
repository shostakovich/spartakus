# Spartakus

A personal iOS / iPadOS / macOS app that turns Oura Ring and Apple Health data into a WHOOP-style view of
**Strain**, **Recovery** and **training load**. SwiftUI, Swift 6, SwiftData, iOS 18+ / macOS 15+, no third-party
dependencies. UI labels are German.

```
Spartakus.xcodeproj      app project (one multiplatform target)
Spartakus/               app: SwiftData store, HealthKit importer, Oura OAuth glue, SwiftUI views
StrainCore/              Swift package, Foundation only: models, dedup, calculations, Oura client, sync
Config/                  entitlements (iOS and macOS)
scripts/test-core.sh     runs the StrainCore tests
```

All logic that can be wrong in interesting ways (dedup, strain, recovery, load, Oura OAuth/import, sleep
session building, sync orchestration) lives in `StrainCore` and is tested with `swift test`. The app target
only adapts HealthKit, Keychain, `ASWebAuthenticationSession` and SwiftData to the protocols defined there.

## Setup

1. Open `Spartakus.xcodeproj` in Xcode 16 or newer.
2. Target *Spartakus* → *Signing & Capabilities*: choose your team. The bundle ID is `de.rocu.spartakus`.
   HealthKit and (on macOS) App Sandbox + outgoing connections are already set in `Config/*.entitlements`.
3. Run on an iPhone (HealthKit has real data only on iPhone / iPad). On the Mac the app works with Oura
   data only; Apple Health is not available there.
4. In the app: *Einstellungen* → *Health-Zugriff anfragen*, then connect Oura (below).

Command line:

```sh
xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
./scripts/test-core.sh        # = swift test in StrainCore
```

To install on this Mac without a developer certificate, run `./scripts/install-mac.sh`. It builds Release, signs
ad hoc with `Config/Spartakus-macOS-local.entitlements` (sandbox + network, no HealthKit, which macOS refuses
for ad-hoc builds) and copies the app to `/Applications`. Without a provisioning profile the data protection
keychain is unavailable, so the Oura token falls back to the login keychain.

If `xcode-select` points at the Command Line Tools, prefix with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (or run `sudo xcode-select -s /Applications/Xcode.app`).

## Oura app registration

Personal access tokens are gone, so the app uses OAuth2.

1. Go to <https://cloud.ouraring.com/oauth/applications> and create an application.
2. Redirect URI: `strain://oauth/oura` (must match exactly).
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
say whether custom URL schemes are accepted as redirect URIs; if the portal rejects `strain://oauth/oura`,
tell me and we switch to a universal-link redirect. The v2 field names in `StrainCore/Sources/StrainCore/Oura/OuraModels.swift`
follow the public v2 API; every field except the IDs and timestamps is optional, so missing fields don't break
decoding.

## Data model and sync

Every source maps to three canonical models in `StrainCore`, each carrying `source` + `sourceRecordID`:
`Workout`, `HeartRateSample`, `NightlyRecovery` (plus `DailyActivity` for active energy).

| Source | `DataSource` | How it syncs |
|---|---|---|
| Garmin Connect API (phase 2) | `garminAPI` | interface only: `GarminConnectClient`, `FITDecoding`, `GarminImporter` |
| HealthKit, recorded on an Apple Watch | `appleWatch` | anchored queries (incremental, deletions) |
| HealthKit, written by Garmin Connect | `garminViaHealthKit` | anchored queries |
| Oura API | `ouraAPI` | date window: last sync − 3 days … tomorrow, replaced as a whole |
| HealthKit, written by the Oura app | `ouraViaHealthKit` | anchored queries |
| anything else in HealthKit | `otherHealthKit` | anchored queries |

HealthKit sources are classified by `HKSource.bundleIdentifier` and `productType`
(`HealthKitSourceClassifier`); the bundle ID is stored on every record.

Sync is idempotent: records are upserted by `source:recordID`, HealthKit deletions remove records, and window
syncs (Oura, HealthKit sleep / HRV / energy) delete whatever the source no longer delivers inside the window.
Running the same sync twice gives the same store. Garmin plugs in by implementing `GarminConnectClient` and
`FITDecoding` and adding a `GarminImporter` to the importer list in `AppModel.sync`.

## Deduplication

The same workout can arrive five times: Garmin → Apple Health, Apple Watch, Oura API, Oura → Apple Health,
and later the Garmin API. Dedup never changes stored data; it runs on every read and is deterministic
(input order does not matter, re-running on its own output gives the same result).

**Workouts** (`WorkoutDeduplicator`)

- Two workouts are duplicates when they overlap at all **and** their activity types are compatible **and**
  either overlap / union ≥ 0.5 or start and end are each within ±5 min.
- Activity types map to coarse categories (running, cycling, walking, …). `other` is compatible with
  everything; walking ↔ hiking, running ↔ hiking and strength ↔ cardio are also compatible.
- Records from the same source never merge with each other.
- Clustering is greedy in priority order: the best source seeds a cluster, and every later record joins the
  cluster whose *primary* it matches best. Matching against the primary (not any member) prevents chains
  A≈B≈C from gluing unrelated workouts together.
- Primary = highest data-quality source. Default (configurable in Einstellungen → Quellen-Priorität):
  Garmin API > Apple Watch > Garmin via Health > Oura API > Oura via Health > other Health.
- All members stay linked; the UI shows "Aus N Quellen zusammengeführt".

**Manual overrides** are stored as an ordered log and replayed on every read, so they survive re-syncs:

- *Trennen* on a member records `detach(member, from: others)`: that record may never be clustered with those
  records again. It can still match records from new sources.
- *Zusammenführen* records `merge([refs])`: those records always form one workout, which new matching
  sources can still join. A later merge cancels an earlier detach and vice versa.
- Overrides that point at deleted records are ignored.

**Heart rate** (`HeartRateDeduplicator`): samples go into 1-minute buckets. Per bucket only *one* source is used:
first a source that recorded a workout covering that minute (dense workout HR beats sparse all-day HR), then
source priority, then sample count. The minute value is that source's mean. Nothing is ever summed across
sources.

**Nights** (`NightlyRecoveryResolver`): one `NightlyRecovery` per night (keyed by wake-up day). Oura API is
primary; HealthKit is the fallback and fills fields the primary lacks (e.g. temperature, lowest HR). HealthKit
sleep stages are turned into sessions by `SleepSessionBuilder` (gaps ≤ 1 h merge, longest session per wake-up
day wins).

Tested cases include: one ride from three sources, Garmin API beating everything, back-to-back workouts,
touching workouts within the ±5 min tolerance, a long ride containing a short Oura walk, partial overlaps
around the 0.5 threshold, time zone labels and a DST switch, no chaining, re-sync after detach/merge, and the
full day pipeline (three copies of a ride produce the same strain as one).

## Scores

All formulas are in `StrainCore/Sources/StrainCore/Calculations`, all parameters in `MetricsSettings`.

**Heart-rate bounds.** Max HR = 208 − 0.7 × age unless overridden. Resting HR = override, else the median
nightly lowest HR of the last 30 nights.

**Strain (0–21).** Banister TRIMP per minute over the whole day:
`TRIMP = Σ Δt[min] · HRr · a · e^(b · HRr)` with `HRr = (HR − rest) / (max − rest)`,
a/b = 0.64/1.92 (male), 0.86/1.67 (female), averaged when unspecified. Minutes below 15 % HRR count zero so
sitting and sleep don't accumulate. A sample holds until the next one, at most 10 min (sparse Oura data is
5-minutely). Strain = `21 · (1 − e^(−TRIMP / k))`, k chosen so TRIMP 250 → 18 (k ≈ 128.5). Per-workout strain
uses the same formula over the workout window. Days are local calendar days; workouts belong to the day they
start in (in their own time zone if known).

**Recovery (0–100 %).** Against a rolling 60-day baseline (nights before today):

- HRV: z-score of ln(HRV) – positive is good. Only compared with nights of the same metric (Oura rMSSD vs.
  HealthKit SDNN are never mixed).
- Resting HR: z-score, inverted.
- Sleep: (hours slept − need) / 1 h, clamped to [−3, +1].
- Temperature: deviation beyond ±0.3 °C subtracts 2 z per °C.

`combined = Σ wᵢ zᵢ / Σ wᵢ − penalty` with weights HRV 0.5, resting HR 0.3, sleep 0.2 (`RecoveryWeights`), then
`recovery = 100 · Φ(1.5 · combined)`. Green ≥ 67, yellow 34–66, red < 34. With fewer than 14 baseline nights
the ring shows "Kalibrierung".

**Training load.** Daily TRIMP (missing days = 0):
Fitness CTL = 42-day EWMA, Fatigue ATL = 7-day EWMA (λ = 1/N), Form TSB = CTL − ATL.
ACWR = 7-day / 28-day EWMA (λ = 2/(N+1)), shown after 21 days of history:
< 0.8 low, 0.8–1.3 sweet spot, 1.3–1.5 caution, > 1.5 high.
Weekly goal = 7 × CTL (at the start of the week) × 1.05, at least 300 TRIMP.

**Target strain.** Recovery sets the base (green 14–18 push, yellow 10–14 hold, red 4–9 recover, calibrating
8–12). ACWR adjusts it: high → recover (6–10, or 4–8 when red), caution → −2 and no push, low + green → +1.
The suggestion converts the TRIMP missing to the middle of the range into minutes at the middle of zone 2
(zone 3 if that would exceed 2 h), e.g. "~45 min Zone 2". Zones are 50/60/70/80/90 % of max HR.

## Known limitations

- No background sync yet; data syncs on launch, pull-to-refresh and the sync button.
- Data is not shared between devices (no CloudKit); the Mac only sees Oura data.
- HealthKit history import is limited to 120 days (enough for the 60-day baseline and CTL).
- The app icon is empty.
