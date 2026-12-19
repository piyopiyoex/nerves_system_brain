#!/usr/bin/env bash
# 実機を使わず診断の許容範囲を検証する。
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
classifier=$(dirname "$0")/classify_fat.sh
log=$work/log
boot=$work/boot
header='fsck.fat 4.2 (2021-01-31)'
summary="$boot: 11 files, 15002/128990 clusters"
printf '%s\n' "$header" "$summary" > "$log"
[[ -z $("$classifier" 0 "$log" "$boot") ]]
cat > "$log" <<END
$header
There is no label in boot sector, but there is volume label 'BOOT' stored in root directory
  Auto-copying volume label from root directory to boot sector.

Leaving filesystem unchanged.
$summary
END
[[ $("$classifier" 1 "$log" "$boot") == fat_boot_volume_label_mismatch ]]
reject() {
    if "$classifier" "$1" "$log" "$boot"; then
        echo 'Unexpected acceptance' >&2
        exit 1
    fi
}
reject 2
reject 0
cp "$log" "$work/known"
sed -i '2a FAT corruption detected' "$log"
reject 1
sed "s/'BOOT'/'OTHER'/" "$work/known" > "$log"
reject 1
head -n 3 "$work/known" > "$log"
reject 1
printf '%s\n' "$header" "$summary" > "$log"
reject 1
printf '%s\n' "$header" 'Unexpected warning' "$summary" > "$log"
reject 0
echo 'FAT classification checks passed'
