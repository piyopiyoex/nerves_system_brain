#!/usr/bin/env bash
# 予備 SD 専用。全領域を上書きし、読み戻しを検証する。
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[[ $# == 2 ]] || fail 'Usage: sudo test_sd_provisioning.sh IMAGE /dev/disk/by-id/usb-...'
[[ $EUID == 0 ]] || fail 'Run as root'
for cmd in lsblk blockdev udevadm findmnt dd cmp sha256sum python3 flock swapon; do
    command -v "$cmd" >/dev/null || fail "Missing command: $cmd"
done
image=$(realpath -e -- "$1")
[[ -f $image ]] || fail 'Expected regular image file'
# USB の永続名を必須にし、内蔵ディスクや番号の取り違えを避ける。
[[ $2 == /dev/disk/by-id/usb-* && -L $2 ]] || fail 'Use a USB whole-disk by-id symlink'
link=$2
dev=$(realpath -e -- "$link")
[[ -b $dev ]] || fail 'Expected block device'
size=$(stat -c %s -- "$image")
(( size >= 1705984 * 512 && size % 512 == 0 )) || fail 'Invalid image capacity'
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
report=$(mktemp /tmp/brain-sd-provisioning.XXXXXX.log)
exec > >(tee -a "$report") 2>&1
trap 'echo "Report: $report"' EXIT
identity=$(lsblk -dn -o MAJ:MIN,SERIAL,MODEL -- "$dev")
[[ -n $identity ]] || fail 'Cannot identify device'
# shellcheck source=tools/sd_safety.sh
source "$script_dir/sd_safety.sh"

check_target "$link" "$dev" "$identity" "$size"
# 同じデバイスへの本スクリプトの並行実行を拒否する。
exec 9<"$dev"
flock -n 9 || fail 'Device locked'
"$script_dir/inspect_sd.sh" "$image"
echo '=== Source SHA-256 ==='
sha256sum -- "$image"
lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,SERIAL,RO,MOUNTPOINTS -- "$dev"
echo 'Disconnect the known-good SD. ALL DATA on the target will be destroyed.'
[[ -t 0 ]] || fail 'Interactive confirmation required'
read -r -p "Type ERASE $link : " answer
[[ $answer == "ERASE $link" ]] || fail 'Confirmation rejected'
check_target "$link" "$dev" "$identity" "$size"
# デバイスを開いた後も識別を確認する。自動マウントは事前に無効化すること。
exec 8<>"$dev"
[[ $(stat -Lc '%t:%T' /proc/$$/fd/8) == $(stat -Lc '%t:%T' "$dev") ]] || fail 'Opened device mismatch'
check_target "$link" "$dev" "$identity" "$size"
dd if="$image" bs=4M conv=fsync status=progress >&8
exec 8>&-
sync
blockdev --flushbufs "$dev"
check_target "$link" "$dev" "$identity" "$size"
echo '=== Full read-back ==='
cmp -n "$size" -- "$image" "$dev" || fail 'Read-back mismatch'
echo 'READBACK: IDENTICAL'
"$script_dir/inspect_sd.sh" "$dev"
echo 'PASS: write and read-back; hardware boot remains unverified'
