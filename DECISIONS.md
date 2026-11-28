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
`modifiedAt` wins, custom tags merge by id the same way. SwiftData keeps the local copy. No CloudKit records.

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
