#!/bin/zsh
# Has Codex draw the poses in poses.txt, one run per pose, one after another.
# usage: design/igel/tools/run-poses.sh <empty work folder> [name ...]
# Writes <name>.raw.png and <name>.prompt.txt into the work folder; finish.swift turns a raw file into a master.
set -u
HERE="${0:A:h}"; REPO="${HERE:h:h:h}"
W="${1:?work folder}"; shift
C="${CODEX:-/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex}"
mkdir -p "$W"
cp "$REPO/Spartakus/Assets.xcassets/AppIcon.appiconset/icon-ios-1024.png" "$W/reference.png"
cp "$REPO/design/igel/masters/igel-proud.png" "$W/character.png"

"$C" exec -C "$W" --skip-git-repo-check -s read-only -o "$W/probe.txt" -- \
  "Do not run any commands. Answer with the single word yes or no: can you call a built-in image generation tool in this session?" \
  < /dev/null > "$W/probe.log" 2>&1
if ! grep -qi '^yes' "$W/probe.txt" 2>/dev/null; then
  echo "No image tool in this Codex session ($(grep '^model:' "$W/probe.log")). Nothing was generated."; exit 1
fi

while IFS='|' read -r name pose; do
  [[ -z "$name" ]] && continue
  if (( $# > 0 )) && [[ ${@[(ie)$name]} -gt $# ]]; then continue; fi
  cat > "$W/$name.task.txt" <<TASK
Generate exactly one image with your built-in image generation tool. Do not write code to draw or mask anything.

Two images are attached. character.png is the character sheet: the plush toy hedgehog, cut out. reference.png is the app icon he comes from. Draw the same character again in a new pose, exactly as he looks in character.png: the same face, proportions, colours and fabric. He is a plush toy hedgehog made of soft matte fabric with short visible fibres, beige body, thick knitted maroon spines, two black bead eyes with a white highlight each, a dark oval nose, a small closed smile. He wears a terry-cloth headband with three stripes (teal on top, cream in the middle, raspberry below), matching striped wristbands and leg warmers, and has a small lavender terry towel.

Pose: $pose

Show only the character and the props named in the pose. Whole figure inside the frame, centred, about 85 percent of the frame height, seen from the front at his eye level, soft even studio light from the upper left. Genuinely transparent background with a real alpha channel. No ground shadow, no glow, no neon ring, no heartbeat line, no moon, no background elements, no text, no border, no motion lines, no sweat drops, no sparkles. Square image.

Afterwards:
1. Copy the generated file unchanged (do not resize or convert it) into the current directory as $name.raw.png.
2. Write $name.prompt.txt containing: the exact prompt you passed to the image tool, the name of the tool and model you used, and today's date.
3. Create no other files and do not modify the attached images. Reply with one line: the pixel size of $name.raw.png and whether it has an alpha channel.
TASK
  rm -f "$W/$name.last.txt"
  echo "=== $name $(date +%T)"
  "$C" exec -C "$W" --skip-git-repo-check -s workspace-write -o "$W/$name.last.txt" \
    -i "$W/character.png" -i "$W/reference.png" -- "$(cat "$W/$name.task.txt")" < /dev/null > "$W/$name.run.log" 2>&1
  code=$?
  echo "exit $code: $(cat "$W/$name.last.txt" 2>/dev/null)"
  if (( code != 0 )) || [[ ! -f "$W/$name.raw.png" ]]; then
    echo "Stopped: $name was not generated (see $W/$name.run.log)."; exit 1
  fi
done < "$HERE/poses.txt"
