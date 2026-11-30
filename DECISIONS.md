# Decisions

## 1. Recovery's sleep component uses the dynamic sleep need of that night

**Context.** Recovery compared hours slept against the fixed `sleepNeedHours` from the profile. The new Schlaf
feature computes a need per night: the base need plus an add-on for the previous day's strain plus a payback of
the sleep debt. Showing "8:05 h Bedarf" on the Schlaf page while Recovery silently compares against 7:45 h would
contradict itself.

**Decision.** `RecoveryCalculator` gets the need of the night it scores (`SleepNeedCalculator.need(for:)`), for
today and for every past night alike. Sleep performance (the Schlaf ring) uses the same need.

**Consequences.** Recovery values of past days change once with this update, and they change again whenever the
strain of a day or the nights before it change (late sync, merged workouts), because the need depends on them.
There is no stored recovery history to migrate; everything is recomputed on read. The constants (0.85 min per
strain point, ⅕ payback, 14-night window) live in `SleepConfig`, which is not persisted, so a changed default
reaches every device.

## 2. Tags never change baselines; medication phases stay a separate concept

**Context.** Journal tags such as "Krank" or "Reise" describe days that are unusual, and medication phases also
describe stretches of unusual days. It is tempting to let a tag exclude days from the recovery baseline or to
model a medication as a tag.

**Decision.** Tags are observations only. They feed the impact analysis and nothing else: no tag changes a
baseline, a weight, max HR or resting HR. Medication phases keep their own model (`MedicationSettings`), cut the
calendar into segments and normalise baselines as before.

**Consequences.** Recovery stays explainable from data alone, and adding or removing a tag never changes a score.
The impact analysis compares recovery values that are already adjusted for the medication phase. A user who wants
"sick days don't count" gets nothing automatic; that would need a separate, explicit concept later.

## 3. The journal syncs through iCloud key-value storage, merged per day

**Context.** The journal is written on any device (iPhone in the morning, Mac later) and must show up everywhere.
Health data travels as CloudKit day packages from the source device only, so receivers cannot write there. The
override log already syncs through `NSUbiquitousKeyValueStore` and merges by id.

**Decision.** The journal is one JSON value in iCloud key-value storage (`journal`): entries per day and the
custom tags. Every device merges what it has with the remote value: per day the entry with the later
`modifiedAt` wins, custom tags merge by id the same way. The local database keeps the local copy. No CloudKit
records.

**Consequences.** Any device can write, there is no schema to deploy and conflicts resolve deterministically. Two
devices editing the same day at the same time lose one edit (last writer wins per day), which is acceptable for a
diary written once a day. Key-value storage is limited to 1 MB; an entry is about 100 bytes, so ten years fit.
Auto tags are never synced: every device derives them from its own data, only their deselection per day is part
of the entry.

## 4. Recovery is a weighted mean of contributor scores with an acute limit

**Context.** Recovery mapped weighted z-scores of HRV, lowest heart rate and sleep through the normal CDF, with a
resting HR spread floor of 1 bpm. A night 2 bpm above a narrow baseline dropped the score to about 26 % while Oura
said "Optimal" and Apple 8/10. The model was steep, driven by a single night and blind to slow signals.
Evidence is best for HRV as a 7-day rolling mean against a personal band (Plews 2012/2013), sleep debt (Van Dongen
2003) and sleep regularity (UK Biobank); nightly resting HR, temperature and breathing rate are plausible illness
and load signals, ACWR is disputed (Impellizzeri 2020), and composite readiness scores themselves are barely
validated.

**Decision.** Recovery is the weighted mean of up to ten contributor scores, each 0–100 with Oura's levels:
HRV-Status (7 nights, weight 0.22), Ruhepuls (0.20), Schlaf letzte Nacht (0.14, dynamic need, decision 1),
Schlafbalance (0.10), HRV letzte Nacht (0.08), Körpertemperatur (0.08), Aktivität vom Vortag (0.06),
Schlafzeitenkonstanz (0.05), Aktivitätsbalance (ACWR, 0.04) and Atemfrequenz (0.03); SpO₂ only feeds the vitals
band and the limit. Missing contributors drop out. Baselines are robust (median, MAD) with floors. An acute limit
caps the total at an acute score + 35 (sleep + 45), at 69 with two and at 59 with three vitals outside their band.
Zones: green ≥ 70, yellow ≥ 60, red < 60. Beta-blocker phases multiply the resting HR weight by ⅓; baselines stay
per segment (decision 2). Constants live in `ReadinessConfig`, not persisted. `RecoveryConfig` keeps encoding
its legacy weights so older app versions still decode the synced settings.

**Consequences.** Every recovery value changes once, the past and the journal analysis included; typical days
now land at 80–95, so target strain sees green more often. ACWR counts twice (weakly in the score and in the
target adjustment). Breathing rate and SpO₂ are imported (Oura `average_breath` and `daily_spo2` with a new scope,
HealthKit) and the night history is fetched once more. Tags still change nothing. The time of the heart-rate
low point (Oura's recovery index) is not a contributor yet.

## 5. Naps are kept apart from the night and count toward need and debt

**Context.** For Sunday, 22 November the Oura API had only a 10-minute afternoon nap under that day. The mapper
took it as the night and the resolver let it win by source priority over full nights from the Watch, the Oura app
and Garmin, so the day showed 11 minutes of sleep. HealthKit dropped every session but the longest of a day.

**Decision.** A night is a main sleep: Oura's `long_sleep`, else a sleep of at least 3 h; in HealthKit the day's
longest session unless it is short and ends in the daytime. Everything else is a nap (`NightlyRecovery.kind`).
The resolver ignores naps and skips a source whose night is less than half of the longest another source saw.
Naps count toward the night after them (before noon: the night ending that morning), without the parts inside the
main sleep and only from one source per night; they add to slept hours for need, debt, recovery and the Schlaf
ring, and today's naps shorten tonight's remaining need and the bedtime.

**Consequences.** Nights, debts and recovery values of days with naps or a mistaken night change once. The night
history is fetched a third time (backfill v3) so stored nights get their kind. Naps don't feed baselines, the
HRV status or regularity, and the journal's sleep-duration outcome stays the night alone.

## 7. Daylight is the watch's time in daylight plus outdoor trainings between sunrise and sunset

**Context.** The Apple Watch measures time in daylight only while it is worn, so rides and runs recorded by
Garmin or Oura are missing. No device measures light for them, and the watch is often worn during the same
training, so simply adding both would count those minutes twice.

**Decision.** A day's daylight is the watch's minutes outside outdoor trainings plus, per outdoor training, the
larger of the watch's minutes during it and its minutes between sunrise and sunset (NOAA, polar day and night
included). A training is located at its route's start, else at the nearest training within 90 days that has one,
else at a reference point of the time zone. Indoor trainings never count.

**Consequences.** Daylight is computed, never stored or synced; every device derives it from the synced samples
and trainings. An outdoor training counts as fully outside in daylight even under clouds, in a forest or in a
tunnel, and twilight never counts. A training without its own route can be located wrongly when travelling, and
the time zone's reference point can be hundreds of kilometres off, which shifts sunset by minutes.

## 8. Max heart rate comes from held peaks of fine trainings, estimated per day

**Context.** The max heart rate from workouts was the 90th percentile of each workout's highest minute mean, over
the whole medication segment, and only for days with all-day heart rate (about 120 days). A minute mean flattens
every interval, so the estimate sat well below the real maximum and moved zones and strain with it. Health
records trainings every few seconds; only old trainings and day packages were condensed to minutes.

**Decision.** A training's peak is the highest heart rate one source held for 10 s (`WorkoutPeakFinder`), counted
only for sources that record at least every 10 s inside the training. A rise of more than 25 bpm within 5 s into
the peak marks a sensor artefact and drops that candidate; when two fine sources of one training disagree by more
than 15 bpm, the lower peak counts. A day's estimate is the k-th highest peak of the 730 days up to it in its
medication segment, k = 2 + n / 50, from 8 peaks on; days before the segment's first estimate use it, days after a
long break keep the last one, and without any the previous phase or the formula bridges as before. A day's own
peaks count, so peaks come before bounds and strain. Every training stores its peak and every day the max heart
rate it was computed with; a changed peak recomputes exactly the days whose estimate it moves, in the background
only when the app is next in the foreground or on power. Constants live in `MaxHeartRateConfig`, not persisted.

Strain and zones are computed from every sample of the source chosen per minute instead of the minute's mean, since
day packages carry the samples to every device (decision 10); the night's lowest heart rate and its curve keep the
minute mean.

**Consequences.** Max heart rate, zones, strain and load change once for every day where the source is "Aus
Workouts" (the default in medication phases; outside them the default stays the formula). Peaks of trainings
recorded only once a minute (old Garmin data through Health, the Oura API) don't count, so a history of only such
trainings keeps the fallback. Cadence lock that lasts minutes is not caught by the 10 s rule; the rank and the
plausibility checks are what keep it out. Trainings backfilled before fine heart rate was kept have no peak until
their history is fetched again.

## 9. The local data lives in SQLite through GRDB, heart rate as one series per day and source

**Context.** SwiftData kept one row per heart-rate sample with a unique string key, turned every row into a
tracked object, and ran everything on one serial executor, so the screen waited behind the sync. A sync stored
hundreds of thousands of objects and read thousands per recomputed day. Heart rate at full resolution and GPS
tracks would multiply that.

**Decision.** `SpartakusStore`, a package next to StrainCore, keeps the data in SQLite through GRDB (pinned, the
app's only third-party dependency; StrainCore stays dependency-free). A file uses a pool, so reads don't wait for
writes. Records keep their JSON next to the columns they are looked up by. Heart rate is one compressed series per
UTC day, source and app (`HeartRateSeries`), and a sample's identity is its source, app and time to the
millisecond instead of a HealthKit UUID; Health's UUID-only heart-rate deletions re-read the last seven days.
Tracks have a table of their own. The recompute of cached days moved into StrainCore (`LoadRecomputer` behind
`DerivedStoreAccess`). Everything imported is imported again into the new database; the journal, goals and overrides
are copied once from the old SwiftData store through a copy of its files, checked, and the old files are moved
aside, never deleted.

**Consequences.** A day of heart rate at five seconds is a few kilobytes and one row; the whole database is tens
of thousands of rows. The first start after the update imports everything again, the history over hours at night.
Heart rate Health deletes more than a week back stays until a full resync. The SwiftData models stay in the app
until every device migrated.

## 10. Day packages version 2 carry every heart-rate sample, in a new zone, with tracks apart

**Context.** Version 1 packages carried one heart-rate value per source and minute, so receivers could not compute
held peaks or strain from samples, and their days differed from the iPhone's. Empty days got packages too, and
receivers ignored deleted records and fetched all changes into memory at once.

**Decision.** Version 2 packages carry every sample per source and app as delta-coded numbers (`PackedSeries`).
They go to a new zone, `Spartakus2`, with its own subscription and change token, so every day is uploaded again
there; the old zone gets one package of version 2, so an older app reports a newer version instead of going stale.
A day without data gets no package and a day that lost its data loses it; receivers empty such a day in the time
zone it came in. Receivers fetch a page at a time and store each page with its token. Each recording's track is a
`Track` record of its own, uploaded once and removed when its recording goes; receivers fetch changes without the
points and fetch a track when its training is opened. With samples on every device, strain and zones use every sample everywhere.

**Consequences.** All devices need the update; until then an older receiver shows "newer version". Ten years of
days go up once more. A package of a busy day is a few hundred kilobytes. The old zone stays until it is deleted
in the CloudKit console.

## 11. Beanspruchung runs from 0 to 100 on the same curve, with round steps of its own

_Its targets (65–85, 50–65, 20–45, 40–55) are superseded by 12, 2026-11-30; they remain the fallback there._

**Context.** The day value was called Strain and ran from 0 to 21, with targets and tags at 10, 14 and 18. Name, scale
and steps together were recognisably WHOOP's, and the app is not meant to be a copy of one model.

**Decision.** The value is called Beanspruchung in the interface (and Recovery is called Tagesform), `exertion` in the
code, and the package `SpartakusCore`; decisions 1 to 10 keep the names of their time. It runs from 0 to 100: `100 ·
(1 − e^(−TRIMP / k))` with the unchanged k = 250 / ln 7, so a day keeps its place on the curve. The steps are round
numbers of their own instead of converted ones: targets 65–85 (green), 50–65 (yellow), 20–45 (red) and 40–55 (no
score), Hohe Beanspruchung from 65, Ruhetag below 30, 0.18 min of sleep per point, and the curve of Aktivität vom
Vortag in tens. The scale is fixed in the code; the reference pair in `MetricsSettings` is gone. Showing effort alone,
without a bounded value, was rejected: sleep need, Tagesform and tags reckon in points.

**Consequences.** Every cached day and training is computed once more (derived version 4; trainings carry the version
too, so days without a daily load are found). Three stored names keep the old word: the raw value of the auto tag
`highStrain`, the attribute of the old SwiftData model and the column the first migration creates. Because the steps
were rounded, a few past tags and Tagesform values shift: 14 would have been 67, not 65. The constant in decision 1
(0.85 min per point) is now 0.18. The interface shows the value rounded down, so 64.6 reads 64 and is below a target
of 65.

## 12. The target Beanspruchung follows fitness, the Tagesform value and a course the user chooses

**Context.** The target came from the Tagesform zone alone (the fixed ranges of decision 11): 69 and 70 were 15
points apart, 72 and 98 were the same, and since typical days land at 80–95 (decision 4) it was 65–85 almost every
day, whatever the user usually does. The user also wants to say whether they are building fitness, holding it or
taking a break.

**Decision.** The middle of the target is yesterday's fitness (CTL) in effort, at least a day of the smallest weekly
load target (300 / 7), times a factor of the Tagesform value against the median Tagesform of the 28 days before (at
least 7 scored, else 85; +1 % per point above, capped at ×1.3; −2 % per point below, floored at ×0.3; no score ×1),
times the course (Kurs): Fitter werden ×1.1, Fitness halten ×1, Ruhepause ×0.5. It is converted into Beanspruchung
only then, and the target is that ±7. A red Tagesform, the Ruhepause and a high ACWR of yesterday turn the day to
recovery; the high ACWR also caps the course at ×0.5, caution and low no longer shift it. With less than 21 days of
load history the fixed ranges of decision 11 stay, scaled by the course. The weekly load target uses the course
factor instead of +5 %.

**Consequences.** The target is personal and moves smoothly, but it depends on the history: someone who trained
little gets a low target until their fitness grows, and "Fitness halten" holds whatever fitness there is. On a fresh
install without backfill the fitness after 21 days is still warming up, so the target drops when the fixed ranges
end. The course is a synced setting without a history per day, so past days show the target of today's course, and
an older app version that rewrites the settings drops it. `TrainingLoadConfig.weeklyProgression` is no longer read
but still encoded for older versions.
