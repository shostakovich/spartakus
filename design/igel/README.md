# The Fitness-Igel: character sheet

The brief for every picture of the Igel inside Spartakus. Whoever makes the pictures (Codex or any other image
tool) works from this page and from the app icon as the reference image:
`Spartakus/Assets.xcassets/AppIcon.appiconset/icon-ios-1024.png`.

Product truth about him is in `PRODUCT.md` (Brand Commitments); how the app uses him is in `DESIGN.md`.

## Decided and open

- **Decided** (Robert, 2026-11-28: "Ja, Plüsch freigestellt"): inside the app he is the same plush toy as on the
  icon, cut out, without the icon's neon background. There is no second, flat style: two looks would be two
  characters.
- **Open:** his name.

## Who he is

A trainer with humour. He may tease, cheer on and celebrate, and be cheeky at times. He keeps the balance between
activity and rest, and he takes sleep very seriously: he is as proud of a good night as of a hard session
("Er legt viel Augenmerk auf Winterschlaf"). He never suffers, never scolds and never looks exhausted.

## How he looks

Fixed. No picture changes any of this.

| Part | Description | Colour |
|---|---|---|
| Body | A plush toy hedgehog, soft matte fabric with short visible fibres, round and compact, short limbs | `#FACBA5` |
| Spines | Thick knitted tufts in two or three rows around the back of the head and the back, not sharp | `#822A21`, tips `#9B3126` |
| Face | Two black bead eyes with one white highlight each, a dark oval nose, a small closed smile, round ears | nose `#554646` |
| Headband | Terry cloth, three stripes of equal width: teal on top, cream in the middle, raspberry below | `#05A7B3`, `#FDF3E7`, `#EE365C` |
| Wristbands and leg warmers | The same three stripes, one band on each wrist and each lower leg | as the headband |
| Towel | One small terry towel in lavender; over the right shoulder unless the pose says otherwise | `#CC8BD8` |

The raspberry of his bands is lighter than the app's tint (`#C2255C`); that is intended. The app's tint is a
colour for controls, his bands are terry cloth.

## What every picture must be

- 1024 × 1024 px PNG with real transparency. The whole figure inside the frame, about 85 % of its height, centred.
- Nothing but him and the props the pose names: no background, no ground shadow, no glow, no neon ring, no
  heartbeat line, no moon, no text, no border.
- Seen from the front at his eye level, soft even light from the upper left, the same scale in every picture.
- One picture, one pose. No motion blur, no sweat drops, no speed lines, no sparkles.
- Clean edges: the picture is checked on the app's light ground `#FAF4E8` and on black `#000000`. A light or dark
  fringe around the fibres fails.

## The set

Nine pictures. He is an accent: one picture per screen at most, never inside a card that shows data.

| File | Where in the app | Pose | Shown at | He says, for example |
|---|---|---|---|---|
| `igel-bust` | Greeting on Heute; later the AI advisor; the Mac sidebar | Head and shoulders, facing the viewer, friendly | 56 pt | (any greeting) |
| `igel-welcome` | First start, no data yet | Standing, right paw raised in a wave | 160 pt | "Noch keine Nacht da. Erst schlafen, dann reden wir." |
| `igel-warmup` | Loading, the first sync | Standing, leaning to one side in a stretch, one paw over the head | 140 pt | "Ich wärme mich kurz auf." |
| `igel-measure` | Calibration, a baseline is forming | Sitting, looking at his left wristband as if it were a watch | 140 pt | "Ich lerne dich noch kennen. Noch 5 Nächte, dann gibt es Zahlen." |
| `igel-proud` | A reached goal | Sitting cross-legged, right arm flexed, as on the icon | 160 pt | "Ziel erreicht. Den Rest des Tages rollen wir uns ein." |
| `igel-rest` | A rest day | Lying on his back on the towel, paws behind the head, eyes closed, content | 160 pt | "Die Woche war hart genug. Heute locker." |
| `igel-sleep` | Bedtime | Curled up asleep on his side, the headband slipped over his eyes like a sleep mask, the towel as a blanket | 160 pt | "Winterschlaf ab 22:55." |
| `igel-leaves` | A day with little recovery | Peeking out from under a small heap of autumn leaves, only head and paws showing | 160 pt | "Heute wie im November: Laub drüber und Ruhe." |
| `igel-oops` | An error, no connection | Sitting, the headband askew over one eye, both paws raised in a shrug | 140 pt | "Das hat nicht geklappt. Gleich noch mal." |

`igel-bust` is shown small. It needs big shapes: the face, the headband and the first row of spines must read at
56 pt.

Props that are allowed: the towel, and the leaves in `igel-leaves` (a few oak or beech leaves in dull brown and
orange, no green, no berries). Nothing else: no dumbbells, no watch, no phone, no bottle.

## The prompt

Attach the app icon as the reference image and use this text, with the pose from the table in place of `{pose}`:

```text
Use the attached image as the character reference and draw the same character again, exactly as he looks there:
a plush toy hedgehog made of soft matte fabric with short visible fibres, beige body, thick knitted maroon spines,
two black bead eyes with a white highlight, a dark oval nose, a small closed smile. He wears a terry-cloth
headband with three stripes (teal on top, cream in the middle, raspberry below), matching striped wristbands and
leg warmers, and carries a small lavender terry towel.

Pose: {pose}

Show only the character and the props named in the pose. Full figure, centred, seen from the front at his eye
level, soft even studio light from the upper left. Transparent background. No ground shadow, no glow, no neon
ring, no heartbeat line, no moon, no background elements, no text, no border, no motion lines, no sweat.
Square image, 1024 by 1024 pixels, the figure about 85 percent of the frame height.
```

For `igel-bust` replace the last two sentences of the second paragraph with: "Head and shoulders only, centred,
facing the viewer, the head about 80 percent of the frame height."

For `igel-bust` leave out the towel and the bands he does not show.

## Making a picture with Codex

The pictures are made with the Codex CLI and its built-in image tool (the ChatGPT sign-in is enough, no API key).
The tool does not disclose its model.

```bash
codex exec -C <folder> --skip-git-repo-check -s workspace-write -i <folder>/reference.png -- "<prompt>" < /dev/null
```

- `< /dev/null` is needed: without it `codex exec` waits for more input on stdin and never starts.
- The image tool exists only in some sessions. On 2026-11-28 sessions that Codex started with `gpt-6.2-sol` had
  it; a few minutes later Codex offered the account only `gpt-6-luna` and `gpt-5.6-terra`, and neither had it.
  The header of the run names the model; a run without the tool answers that it is unavailable and writes no file.
- Attach `masters/igel-proud.png` next to the app icon as a second reference (`-i` twice), so that every pose is
  drawn from the same cut-out figure.
- `tools/run-poses.sh <work folder>` does all of this for the poses in `tools/poses.txt`, one after another. It
  asks Codex first whether the image tool is there and stops if it is not.

Made so far: `igel-bust` and `igel-proud`. The seven poses in `tools/poses.txt` are still to be made; `igel-proud`
fills about 94 % of the frame height, so check the scale of the others against it.
- Ask Codex to copy the generated file into the folder unchanged. It arrives at 1254 × 1254 px with the figure at
  about 99 % opacity and a faint haze in the empty area.
- `tools/finish.swift` makes the figure fully opaque, clears the haze and scales to 1024 px (or to the size given
  as the third argument, for the image sets). `tools/check.swift` prints how much of the picture is clear and
  writes it side by side on `#FAF4E8` and on black.

```bash
swiftc -O design/igel/tools/finish.swift -o /tmp/igel-finish && /tmp/igel-finish raw.png design/igel/masters/igel-proud.png
swiftc -O design/igel/tools/check.swift -o /tmp/igel-check && /tmp/igel-check design/igel/masters/igel-proud.png /tmp/check.png
```

## Delivery

- Masters go to `design/igel/masters/` under the file names of the table: `igel-proud.png`.
- Next to each master a text file with the same name and `.prompt.txt`: the exact prompt, the tool and model,
  the date and the post-processing. A picture without it does not ship.
- A picture ships once it has passed the check on the light and on the dark ground and Robert has seen it.
- Then it becomes an image set in `Spartakus/Assets.xcassets` (`IgelProud.imageset`, scaled to 1x, 2x and 3x of
  the size it is shown at). `Igel.imageset`, which the greeting uses, is `igel-bust` at 56 pt.
