#!/usr/bin/env bash
# 実際の priv を変更せず、ビルド構成を切り替えたときの残留物を検査する。
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MIX_APP_PATH="$tmp"
unset BRAIN_KMOD_DIR BRAIN_STR BRAIN_DEMO_VIDEO BRAIN_DEMO_MIDI BRAIN_HWRECOG BRAIN_KKCONV NERVES_SDK_SYSROOT
p="$tmp/priv"
mkdir -p "$p"/{kmod,bin,audio/midi,input_helpers}
touch "$p/kmod/local.ko" "$p/audio/midi/local.wav"
touch "$p/kmod/"{cdc-acm,hid-cp2112,strres}.ko "$p/bin/"{camera_viewer,env4read,pxplay,vplay,ffmpeg}
touch "$p/audio/midi/waltz_pd."{wav,etf} "$p/input_helpers/"{hwrecog,kkconv}

# MIDI 単独でも実機では pxplay が必要。
make -s clean-disabled BRAIN_DEMO_MIDI=1 NERVES_SDK_SYSROOT="$tmp"
test -f "$p/bin/pxplay"
test -f "$p/audio/midi/waltz_pd.wav"
test ! -e "$p/bin/vplay"
test ! -e "$p/kmod/cdc-acm.ko"

# 更新時刻が新しくても、別 CPU の実行ファイルは再利用しない。
touch "$p/bin/"{devmem,ldmod,pswatch}
make -s all
for helper in devmem ldmod pswatch kbdoff; do
    test -x "$p/bin/$helper"
done
test ! -e "$p/bin/pxplay"
test ! -e "$p/audio/midi/waltz_pd.wav"
test ! -e "$p/input_helpers/hwrecog"

touch "$p/kmod/"{cdc-acm,hid-cp2112,strres}.ko "$p/input_helpers/"{hwrecog,kkconv}
make -s clean BRAIN_STR=1 BRAIN_DEMO_VIDEO=1
test -f "$p/kmod/local.ko"
test -f "$p/audio/midi/local.wav"
test "$(find "$p" -type f | wc -l)" -eq 2
