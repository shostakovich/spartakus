# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Robert, who builds Spartakus for himself, and a few people close to him. They wear an Oura Ring, an Apple Watch
or a Garmin and open the app in the morning (how recovered am I, when do I go to bed tonight), after training
and for the daily journal.

They are not sports scientists. In Robert's words: "niemand hat eine Idee, was welcher Algorithmus für HRV
bedeutet". The few other users start without prior knowledge, so setup and wording must work for them too.

## Product Purpose

Spartakus turns Oura Ring and Apple Health data into Strain, Recovery, training load and sleep need, in the
style of WHOOP, without a subscription. It succeeds when it does four things better than the apps of Oura,
WHOOP and Apple (all four confirmed by Robert):

- numbers that can be explained: every value shows what it is made of and what pulls it down today,
- it reckons with medication: beta-blocker phases get their own baselines instead of wrong scores,
- all sources in one view, on iPhone, iPad and Mac, with no subscription,
- it makes you want to keep going: it motivates and is fun instead of only measuring.

## Positioning

A recovery score that stays honest under a beta blocker and can say in one sentence why it is what it is,
computed on the user's own devices from sources they already own.

## Operating Context

- The iPhone is the data source (Apple Health, Oura); iPad and Mac receive the days through the user's private
  iCloud and show the same numbers.
- A morning glance at Heute, a look after a workout, one journal entry a day for the day before.
- The interface is German. The domain words are fixed: Strain, Recovery, Schlafschuld, Grundlinie, Journal, Tags.
- Decisions about the scores are recorded in `DECISIONS.md` and bind the interface (for example: tags never
  change a baseline).

## Capabilities and Constraints

- SwiftUI, Swift 6, iOS 18+ and macOS 15+, one multiplatform target. One third-party dependency: GRDB for the
  local SQLite database (`DECISIONS.md`, 9).
- The Mac is a native target with its own sidebar layout. Impeccable's platform field has no value for macOS;
  `ios` is recorded, and every design step covers iPhone, iPad and Mac (Robert: "Bitte auch Mac und iPad OS
  berücksichtigen").
- Screens: Heute, Recovery, Schlaf, Training, Trends, Journal-Einblicke, tag and workout detail, Einstellungen.
- Launched with `--demo` the app shows invented data on every screen (README, "Demo data"); design work is
  checked there, in the light and the dark appearance.
- Pictures of the Igel are generated with Codex from the app icon and the character sheet
  (`design/igel/README.md`).
- Planned, not built: the Igel becomes the AI advisor later.
- Undecided: how the other users connect Oura (each registers an application, or they share one; unapproved
  Oura applications are limited to ten users). A public release is not planned.

## Brand Commitments

- The name is Spartakus.
- The mascot is the Fitness-Igel, the plush hedgehog with sweatbands on the app icon
  (`Spartakus/Assets.xcassets/AppIcon.appiconset`). Robert: "Generell brauchen wir ein einheitliches Design um
  den Fitness Igel. Es soll Spaß machen, aber nativ aussehen."
- Voice: the Igel is a trainer with humour. He may tease, cheer on and celebrate, and be cheeky at times.
- Character: he keeps the balance between activity and rest, and he takes sleep very seriously. Robert: "Der
  Igel stellt eine Balance her zwischen Aktivität und Balance. Er legt viel Augenmerk auf Winterschlaf." He is
  as proud of a good night as of a hard session.
- Restraint: "Es soll nicht mit zu viel TMI und Erklärungen überfrachtet werden."
- The Igel is an accent, and ease of use comes first. Robert: "Der Igel ist ein Akzent, Bedienbarkeit geht vor.
  Es sollte klar sein, wofür welcher Screen ist: don't make me think."
- Where he appears: in moments (empty and loading states, calibration, a reached goal, a rest day, bedtime,
  errors), with a short greeting on Heute every morning, and as the logo. He must not get on the user's nerves
  in daily use.
- Nothing in the current look is binding ("Nichts ist heilig"). A result is wrong if it looks like WHOOP and
  its kind, or if colour and decoration compete with the numbers.
- Inside the app he is the same plush toy as on the icon, cut out, without the icon's background
  (`design/igel/README.md`).
- Undecided: the Igel's name.

## Evidence on Hand

- The app icon in three variants (light, dark, tinted), and cut-out pictures of the Igel in `design/igel/masters/`;
  the app uses them at the top of Heute and in the sheet for a failed action.
- Demo data for every screen (`--demo`).
- No testimonials, studies or public claims. `DECISIONS.md` (4) says composite readiness scores are barely
  validated; the app must not claim medical accuracy.

## Product Principles

1. Say what it means first. The conclusion comes in plain words; how it was computed is one tap away and never
   in the way.
2. No confident wrong number. While a baseline is forming the app says so instead of showing a score.
3. One truth everywhere. The same day shows the same numbers on every device and from every source.
4. The Igel coaches, the numbers stay honest. Humour lives in his voice and his moments, never in the data.
5. Fun, but native. Navigation and controls are the system's; personality goes where the platform leaves room.
