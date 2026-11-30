# Spartakus

The language of the day's scores, trainings, goals and daylight in Spartakus: what the user did, how it is measured
and what they aim for. Terms are named as in the code; the German name is what the UI shows.

## The day

**Exertion** · _de:_ Beanspruchung
- How much a day or a **Training** asked of the body, from 0 to 100, read from its **Effort** on a curve that gets
  harder to climb. A reading, not a sum: two trainings of 40 don't make a day of 80. Not the training load
  (Trainingsbelastung), which is **Effort** over weeks.
- _Example:_ "A two-hour ride gives a Beanspruchung of 68; with a usual day of 50 the target is 43–57"
- _Avoid:_ Strain, Belastung

**Recovery** · _de:_ Tagesform
- How ready the body is on a day, from 0 to 100, from the night before it against the user's own baselines: green
  from 70, yellow from 60, red below. Not how well the user slept, which is one of its contributors.
- _Avoid:_ Recovery (in the UI), Erholung, Readiness

## Trainings

**Training** · _de:_ Training
- A workout as the user did it once: one or more source recordings (`Workout`) of the same session merged into
  one, with one value chosen per measure. Not a single source recording, which is what one device saw.
- _Example:_ "A ride recorded by Garmin, the Apple Watch and Oura is one Training of 82 km"

**Sport** · _de:_ Sportart
- The concrete kind of a **Training** or source recording, e.g. Yoga or Radfahren (`ActivityType`). Each sport belongs
  to exactly one **Category**. A Pilates session counts for "3× Mobility", not for "3× Yoga".
- "Workout" is the sport of a recording that names none.
- _Avoid:_ activity, type

**Category** · _de:_ Kategorie
- One of the coarse groups of sports that dedup uses to decide whether two recordings can be the same session,
  e.g. Mobility for Yoga, Pilates and Tai-Chi (`ActivityCategory`). Not a **Sport**.

**Effort** · _de:_ Anstrengung
- The TRIMP of a **Training**, from its heart rate. Efforts can be summed across trainings and days; **Exertion**
  can't, so totals and **Goals** use effort.
- _Avoid:_ exertion (for a sum), load

**Peak** · _de:_ Spitze
- The highest heart rate one source held for ten seconds during a **Training**, only from a source that records at
  least every ten seconds (`WorkoutPeakFinder`). The max heart rate from workouts is a high-ranking peak of the last
  two years. Not the highest single value, which a training without a fine source shows instead ("höchster Wert").
- _Avoid:_ Maximalpuls (for one training)

**Track** · _de:_ Strecke
- Where a recording went: every GPS location of its routes, in time order (`WorkoutTrack`). Kept apart from the
  recording, which only carries its start rounded to about 1 km.
- _Avoid:_ Route (Health's word for one piece of a track)

## Goals

**Goal** · _de:_ Ziel
- A target the user sets for a measure per recurring period (day, week, month or year), optionally for one
  **Category** or **Sport**. Not the **Load target**, which the app derives.
- _Example:_ "15,000 km cycling per year", "3× yoga per week"

**Load target** · _de:_ Belastungsziel
- The weekly training load the app derives from fitness and the **Course** (`WeeklyLoadGoal`). The user doesn't set
  it.
- _Avoid:_ Wochenziel, weekly goal

**Target exertion** · _de:_ Ziel-Beanspruchung
- The range of **Exertion** the app suggests for a day: the usual one from fitness, scaled by the day's **Recovery**
  against the usual Recovery and by the **Course**. Not a **Goal**, which the user sets.

**Course** · _de:_ Kurs
- What the user is after for now: Fitter werden, Fitness halten or Ruhepause (`Course`). It scales the **Target
  exertion** and the **Load target**. Not a **Goal**, and not a medication phase.
- _Example:_ "On the Ruhepause course the target is half the usual effort"
- _Avoid:_ Trainingsziel, Phase, Modus

## Daylight

**Daylight** · _de:_ Tageslicht
- Minutes the user spent outdoors in daylight on a day: the Apple Watch's time in daylight plus outdoor
  **Trainings** between sunrise and sunset. Not weather and not hours of sunshine.
