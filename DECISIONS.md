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
