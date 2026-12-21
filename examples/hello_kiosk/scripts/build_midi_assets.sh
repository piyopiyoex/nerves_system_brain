#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
app_dir="$(cd -- "$script_dir/.." && pwd)"
score_dir="$script_dir/score_tools/waltz_of_flowers"
asset_dir="$app_dir/assets/midi"
soundfont="${GENERALUSER_GS_SF2:-}"

if [[ -z "$soundfont" || ! -s "$soundfont" ]]; then
  echo "Set GENERALUSER_GS_SF2 to a GeneralUser GS v2.0.3 SoundFont file." >&2
  exit 1
fi

for command in python3 ffmpeg erl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

temp_dir="$(mktemp -d)"
trap 'rm -rf -- "$temp_dir"' EXIT
render_dir="$temp_dir/render"

build_output="$(python3 "$script_dir/score_tools/build_midi.py" \
  "$temp_dir/waltz_pd.mid" "$score_dir"/p{134..143}.txt)"
printf '%s\n' "$build_output"
pages="$(printf '%s\n' "$build_output" | awk '/^--pages / {sub(/^--pages /, ""); print}')"
test -n "$pages" || { echo "Could not read the MIDI page map" >&2; exit 1; }

python3 "$script_dir/gen_midi_assets.py" "$temp_dir/waltz_pd.mid" \
  --name waltz_pd \
  --sf "$soundfont" \
  --title "花のワルツ" \
  --composer "チャイコフスキー" \
  --credit "パブリックドメインのピアノ譜から採譜" \
  --pages "$pages" \
  --out "$render_dir"

mkdir -p "$asset_dir"
ffmpeg -hide_banner -loglevel error -y -i "$render_dir/waltz_pd.wav" \
  -map_metadata -1 -ac 1 -ar 22050 -c:a pcm_s16le "$asset_dir/waltz_pd.wav"
cp "$render_dir/waltz_pd.etf" "$asset_dir/waltz_pd.etf"

printf 'Packaged MIDI WAV: %s bytes\n' "$(stat -c '%s' "$asset_dir/waltz_pd.wav")"
