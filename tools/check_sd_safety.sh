#!/usr/bin/env bash
# 実デバイスを開かずに安全性判定を検証する。
set -euo pipefail
# shellcheck source=tools/sd_safety.sh
source "$(dirname "$0")/sd_safety.sh"
fail() { echo "$*" >&2; exit 1; }
realpath() { if [[ $scenario == path ]]; then echo /dev/other; else echo /dev/mock; fi; }
lsblk() {
    case "$*" in
        *MAJ:MIN*) [[ $scenario != identity ]] && echo identity || echo other ;;
        *TYPE*) [[ $scenario != partition ]] && echo disk || echo part ;;
        *TRAN*) [[ $scenario != transport ]] && echo usb || echo sata ;;
        *MOUNTPOINTS*) if [[ $scenario == mounted ]]; then echo /mnt/mock; fi ;;
        *NAME*) echo /dev/mock; echo /dev/mock1 ;;
        *) return 99 ;;
    esac
}
blockdev() {
    case $1 in
        --getss) [[ $scenario != sector ]] && echo 512 || echo 4096 ;;
        --getro) [[ $scenario != readonly ]] && echo 0 || echo 1 ;;
        --getsize64) [[ $scenario != capacity ]] && echo 1073741824 || echo 512 ;;
        *) return 99 ;;
    esac
}
sd_is_block() { [[ $scenario != child || $1 != /dev/mock1 ]]; }
ls() { if [[ $scenario == holders && $* == *mock1* ]]; then echo holder; fi; }
swapon() { if [[ $scenario == swap ]]; then echo /dev/mock1; fi; }
findmnt() { case $scenario in findmnt) return 0 ;; mount_error) return 2 ;; *) return 1 ;; esac; }
scenario=ok
check_target /dev/mock-link /dev/mock identity 1073741824
for entry in 'path:Device path changed' 'identity:Device identity changed' 'partition:Not a whole disk' 'transport:Not USB transport' 'sector:Expected 512-byte logical sectors' 'readonly:Read-only device' 'capacity:Capacity mismatch' 'mounted:Mounted or swap device' 'child:Invalid child device' 'holders:Device has holders' 'swap:Swap:' 'findmnt:Mounted:' 'mount_error:Cannot inspect mount'; do
    scenario=${entry%%:*}
    status=0
    output=$( (check_target /dev/mock-link /dev/mock identity 1073741824) 2>&1) || status=$?
    [[ $status == 1 && $output == *"${entry#*:}"* ]] || fail "Unexpected result: $scenario ($status): $output"
done
echo 'SD safety checks passed'
