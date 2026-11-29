---
name: Spartakus
description: Frottee & Stirnband. The app wears what the Fitness-Igel wears, kept clean.
colors:
  tint: "#C2255C"
  tint-dark: "#F75C8B"
  page: "#FAF4E8"
  page-dark: "#000000"
  card: "#FFFFFF"
  card-dark: "#1C1C1E"
  fill: "#F1EADC"
  fill-dark: "#2C2C2E"
  stripe: "rgba(255, 255, 255, 0.7)"
  recovery-green: "#34C759"
  recovery-yellow: "#FFCC00"
  recovery-red: "#FF3B30"
  exertion: "#2F7BF6"
  exertion-text: "#1F5FD0"
  exertion-text-dark: "#6FA6FF"
  sleep: "#7B5CF0"
  sleep-dark: "#9D7BFF"
  sleep-text: "#5B3FC4"
  sleep-text-dark: "#C2A8FF"
  sleep-soft: "#4A3A8C"
  sleep-soft-dark: "#D7CCFF"
  night-top: "#F1ECFF"
  night-top-dark: "#241B45"
  night-bottom: "#E6DEFF"
  night-bottom-dark: "#17132B"
  harm: "#E8752E"
  harm-text: "#AD5210"
  harm-text-dark: "#F0A060"
  help: "#2B8FD0"
  help-dark: "#56B4E9"
  help-text: "#1F6FA8"
  help-text-dark: "#8DCFF2"
  zone-1: "#8FB6F8"
  zone-2: "#5F98F6"
  zone-3: "#2F7BF6"
  zone-4: "#1F5FD0"
  zone-5: "#163F8F"
  zone-1-dark: "#36609F"
  zone-2-dark: "#4278DA"
  zone-3-dark: "#5C95F7"
  zone-4-dark: "#8DB7FF"
  zone-5-dark: "#C2D9FF"
  sport-1: "#2F7BF6"
  sport-2: "#12A39A"
  sport-3: "#B4782C"
  sport-1-dark: "#4D88EC"
  sport-2-dark: "#1E9A91"
  sport-3-dark: "#B07F3B"
  normal-range: "#E8DFCB"
  normal-range-dark: "#3A3A3C"
  medication: "#8A8A8E"
  medication-dark: "#8E8E93"
typography:
  value-hero:
    fontFamily: "SF Pro Rounded"
    fontSize: "28pt"
    fontWeight: 700
  value-large:
    fontFamily: "SF Pro Rounded"
    fontSize: "34pt"
    fontWeight: 700
  value:
    fontFamily: "SF Pro Rounded"
    fontSize: "20pt"
    fontWeight: 700
  title:
    fontFamily: "SF Pro Rounded"
    fontSize: "34pt"
    fontWeight: 700
  card-title:
    fontFamily: "SF Pro Rounded"
    fontSize: "17pt"
    fontWeight: 600
  body:
    fontFamily: "SF Pro Rounded"
    fontSize: "17pt"
    fontWeight: 400
  detail:
    fontFamily: "SF Pro Rounded"
    fontSize: "15pt"
    fontWeight: 400
rounded:
  card: "22pt"
  tile: "16pt"
  inner: "14pt"
spacing:
  page-margin: "16pt"
  card-padding: "16pt"
  between-cards: "12pt"
components:
  card:
    backgroundColor: "{colors.card}"
    rounded: "{rounded.card}"
    padding: "16pt"
  tile:
    backgroundColor: "{colors.card}"
    rounded: "{rounded.tile}"
    padding: "16pt"
  igel-bubble:
    backgroundColor: "{colors.card}"
    rounded: "{rounded.card}"
    padding: "12pt 14pt"
  chip:
    backgroundColor: "{colors.card}"
    rounded: "18pt"
    height: "36pt"
  bedtime-card:
    backgroundColor: "{colors.night-top}"
    textColor: "{colors.sleep-soft}"
    rounded: "{rounded.card}"
    padding: "16pt"
---

# Design

Written on 2026-11-28 from the built app (`Spartakus/Views`), seen with demo data (`--demo`) on the iPhone and iPad
simulators in the light and the dark appearance. Product truth is in `PRODUCT.md`; the direction and its contract
are in `.impeccable/surfaces/spartakus-views.md`.

## Overview

**Frottee & Stirnband.** The app wears what the Fitness-Igel wears: the terry cloth and sweatbands of 1980s
aerobics. That world gives four things and no more: a warm ground, a soft rounded voice, the tint from his
headband, and one sign, the striped band. Navigation and controls are the system's.

Robert chose this direction with a limit that binds everything below: "vorsichtig mit dem Gag-Faktor. Es darf
relativ clean sein. Zu viel ist nicht gewünscht." When in doubt, leave the world out.

## Colors

All colours live in `Theme.swift`, `Components.swift` and the asset `AccentColor`.

### Primary

- **Himbeer** (`#C2255C`, dark `#F75C8B`), `Color.brand`: the tint, set once at the root. Everything that can
  be tapped and nothing else. It is in no measure, so it is never mistaken for a value.

### Neutral

- **Page** (`#FAF4E8`, the system's black in the dark, `#1E1E1E` on the Mac): terry cream, the ground of every
  screen, sheet and form (`.onPage()`, `.groupedOnPage()`).
- **Card** (`#FFFFFF`, dark `#1C1C1E`): every card, tile and the Igel's speech bubble.
- **Fill** (`#F1EADC`, dark `#2C2C2E`): tracks, icon tiles and tiles inside a card.
- Text is the system's `primary`, `secondary` and `tertiary`.

### Measures

- **Tagesform**: system green, yellow and red by zone (from 70, from 60, below).
- **Beanspruchung**: `#2F7BF6`. **Schlaf**: `#7B5CF0` (dark `#9D7BFF`). Each has a darker text variant.
- The bedtime card is the one tinted card: a violet night gradient with its own text colour. On Heute it shows
  only the time and the alarm; on Schlaf it adds what tonight's need is made of and names that need once.
- **Worse and better**: orange `harm` and blue `help`; they differ in lightness too.
- **Contributor levels**: green, teal, yellow, orange, as a bar.

### Charts

Every chart colour has one role, set in `Theme.swift` (`// MARK: Chart roles`). Tagesform's zones, Schlaf violet
and harm and help are reserved. Beanspruchung blue is shared on purpose with what Beanspruchung is made of: the zones, and in the
training charts the current period and the most frequent sport. Known overlap: the second sport's teal is close to
the contributor level "Gut"; they never share a card.

- **Readings are ink** (`Color.reading`): heart rate in a training, in the night and over months, HRV, the night
  vitals. They are measurements, not verdicts; the verdict sits in a dot or a word beside them.
- **A personal normal range** behind a reading is `normal-range`, a step darker than the fill.
- **Heart-rate zones 1 to 5** are Beanspruchung blue in five steps (`Color.zone(_:)`), light to deep, dim to bright in the
  dark: zones are intensity, and they are what Beanspruchung is made of. The training's heart-rate chart puts them as
  bands behind the ink line, on a scale from zone 1 to the max heart rate, the same on every training; the time
  in each zone is a band under it in the same ramp, with its bpm range. An empty zone shows only its track.
- **Sports** keep a slot by how often the user does them over the whole history (`SportPalette` in SpartakusCore,
  `Color.sport(_:in:)`, `Color.sportSlots`: blue, teal, ochre), never by their rank in the period shown or the
  filter. The same colour marks the sport in the bars, the legend, the training history and the workouts on
  Heute and Beanspruchung. Everything else is grey: "Andere", or the sport's own name when it is the only one (a
  filter to it). The compared period is a lighter grey beside the bar.
- **Medication phases** are context, not a verdict: neutral grey, hatched behind a chart (`PhaseHatch`).
- The zone ramp is validated as an ordinal ramp and the sport slots as categorical (CVD and normal-vision
  separation, contrast) on the card in both appearances and on the Mac.

### Named Rules

- **Colour is never the text.** A status colour (Tagesform's zones, contributor levels, zones, sports) sits in a
  ring, a bar or a dot (`LegendDot`); the word next to it keeps a label colour. Only the darker text variants of
  harm, help, Beanspruchung and Schlaf (`harmText`, `helpText`, `exertionText`, `sleepText`) may colour a number or a
  word, because they pass contrast on the card.
- **A colour follows the state, not the element.** A marker for a good moment is help, for a bad one harm, on
  every device: the nadir, the wake time, the HRV status.
- **One tint.** The headband's teal is no second accent; the icon's other colours appear only in the Igel's
  picture. Source badges are neutral: their name says which source.

## Typography

SF Rounded everywhere (`fontDesign(.rounded)` at the root, navigation titles through `Brand.applyAppearance()`).
Text uses the system text styles so it follows Dynamic Type.

### Hierarchy

- **Title**: the large navigation title of top-level screens; detail screens are inline.
- **Card title** and **the Igel's line**: `headline`.
- **Values**: bold, monospaced digits: `title3` in tiles, `title2` for a card's main statement, 34 pt for
  the one hero number of a card, 28 pt for the bedtime, about
  the size of a ring's number, so it stands beside the rings rather than above them (`heroNumber`: it grows with the text size and shrinks before it leaves
  its card).
- **Ring number**: bold at 26 % of the ring's diameter, the unit at 14.5 %. A ring is a drawing of fixed size:
  what is inside it does not grow with the text size; its title underneath does.
- **Sentences**: `body` in `secondary` for the factual sentence on Heute, `subheadline` inside cards.

### Named Rules

- **A real minus.** Negative values use "−", never a hyphen.
- **Sentence case.** No upper-case labels and no small label above a heading.
- **Checked at accessibility text sizes**: nothing on Heute is cut off; legends wrap, the scale of the
  Ziel-Beanspruchung bar on the Beanspruchung page drops an end label rather than let two overlap. Tiles go to one column
  everywhere (`TileGrid`); the rows of Heute, Training, Schlaf and the journal stack. The Tagesform table and the
  phase rows in Trends keep their columns.

## Layout

- 16 pt page margin, 12 pt between cards, 16 pt padding inside a card.
- Content is at most 760 pt wide on detail screens and 1240 pt on Heute.
- From 900 pt width Heute has two columns; Journal-Einblicke shows list and tag side by side from 940 pt.
- iPhone and iPad use a tab bar that becomes a sidebar; the Mac has its own sidebar and a Settings window.

## Elevation & Depth

Flat. No shadows; depth is the step from the cream ground to the white card. The only gradients are the violet
glow at the top of Schlaf, the night card, the need bar on Schlaf and the tinted lead card of Journal-Einblicke.

## Shapes

- Cards: 22 pt continuous corners (`Corner.card`). Small tiles: 16 pt (`Corner.tile`). Tiles inside a card: 14 pt.
- The Igel's speech bubble is a card whose corner next to him is 6 pt.
- Chips and badges: capsules. Rings: round caps, 11 pt at 104 pt diameter.
- Target zones are hatched (`Hatch`), not filled.

## Components

### The band (signature)

Progress is a striped sweatband. **`MetricRing`** draws a flat band in the measure's colour with two fine light
stripes (`Color.stripe`, a tenth of the band's width) along the filled part; the track has none. The filled part
of the Ziel-Beanspruchung bar and of the load target (**`LoadBand`**) carries the same stripes (**`BandStripes`**). Nothing
else is striped.

- **`RecoveryRing`**: the recovery ring of Heute and of the Tagesform page, including calibration and no data.
- Three rings stand in one row on Heute, 104 pt on the phone and 120 pt in the wide layout. Each ring opens its
  detail: Tagesform, Beanspruchung (the Ziel-Beanspruchung bar, the day's trainings, the way to Trainingsbelastung)
  and Schlaf. The rings keep their size, so their titles keep one line: they stop growing at xLarge and may shrink
  to 80 %, or "Beanspruchung" would break.
- **Each number once on Heute.** The bedtime is in its card and not in the factual sentence; the Beanspruchung target is
  in the ring and behind it; "Was heute zählt" lists only contributors that cost points.

### The Igel

- **`IgelGreeting`**: he and one line in a speech bubble, at the top of Heute, for today only. Which moment it is
  comes from `IgelMoment` (in `SpartakusCore`, tested); `Narrative.igelLine` gives the moment its one sentence and
  `IgelPicture` its one picture, so line and picture cannot come apart. His voice: a trainer with humour who likes
  a good night as much as a hard session. The factual sentence under him stays factual.
- On an ordinary day he is the bust at 56 pt, on a disc in the card colour. In a moment a pose takes the bust's
  place, cut out on the page ground at 96 pt: calibration, a red day, a reached goal, a rest day, enough Beanspruchung,
  and from an hour before bedtime. The rings stay in the first screen of the phone. On a calibrating day the
  calibration card counts the nights, so he does not, and the factual sentence is left out.
- Only before the first night he is large (140 pt), because Heute has nothing else to show yet: warming up while
  the first sync runs, the welcome afterwards. Then he says it all and the factual sentence is left out. He is
  back in the welcome after seven days without a night.
- At accessibility text sizes the bubble goes under a pose instead of beside it.
- Brief and system states stay the system's: progress indicators and "not found" views carry no Igel.
- **`ProblemSheet`**: when something the user just asked for fails, he shrugs in a sheet ("Hoppla. Das ging
  daneben."), one sentence says what happened and one what to do (`Narrative.problem`); the raw error text is
  under Details. Failures in the background never raise a sheet: they are listed under Einstellungen →
  Synchronisierung in the same words, and the sync button on Heute carries an exclamation mark.
- The pictures, and the brief and tools for making them, are in `design/igel/README.md`.

### Cards / Containers

- **`Panel`**: the one card, with `PanelHeader` (title left, detail right, one baseline).
- **`MetricTile`**: label, one value, a detail line; a `dot` shows the colour the value has in a chart nearby.
- Rows that lead somewhere carry a tertiary chevron. A single one is a card of its own; a list of them (the
  training history) is one `Panel` with inset dividers. A number every row of a list carries is named once above
  its column (Beanspruchung in the training history), not in every row.
- No card inside a card.

### Chips, buttons, navigation

- **`TagChip`**: a 36 pt capsule inside a 44 pt target, selected is inverted. For journal tags.
- A choice between up to four measures is the system's segmented control; more than four is a system `Menu` in
  the title of the chart it changes ("Dauer ⌄ bis 28. Nov.").
- A filter with groups that share names (the category Laufen and the sport Laufen) puts each group in a submenu.
- Buttons are the system's styles; links and toolbar buttons take the tint.
- Tab bar or sidebar, navigation stacks, sheets for the journal and editors, grouped forms on the cream ground.

### Status and charts

- **`LegendDot`**: an 8 pt dot with its meaning in words.
- **`PhaseLabel`**, **`SourceBadge`**, **`DataBadge`**: small tinted labels with label-coloured text.
- Swift Charts: bars for days (Tagesform of the last nights in its zone colours), a line for the running value,
  dashed rules for the usual value, the last point labelled, an accessibility label on every chart.
- A value's chart is on the same scale as its tile: fitness and fatigue are shown in Beanspruchung on the chart and on
  the tiles alike. Progress toward the load target is the striped band (`LoadBand`), not the system's bar.
- No abbreviations on the screens: Fitness, Ermüdung, Form, Aktivitätsbalance, Anstrengung (not CTL, ATL, TSB,
  ACWR, TRIMP). The profile and heart-rate settings still name TRIMP where they explain a formula.

## Do's and Don'ts

### Do:

- Put every screen on the cream ground and every group of content in one `Panel`.
- Show progress as a band; keep the stripes fine and only on what is filled.
- Lead with what a value means; the derivation is one tap away.
- Check new work with `--demo` in both appearances, on a phone and on a wide screen.
- Give the Igel one place per screen. Today that is the top of Heute, where his pose changes only with the state
  of the day. In a sheet he appears only for a failed action. His place in the Mac sidebar is planned.

### Don't:

- Don't add terry texture, stitching, more stripes or retro lettering. The band is the one ornament.
- Don't colour text with a status colour, and don't add a second accent.
- Don't rebuild a control the system has.
- Don't put the Igel into a data card or let him appear so often that he gets on the user's nerves.
- Don't make it look like WHOOP: no black-and-neon, no wall of hero numbers.
- Don't add explanation the user did not ask for.
