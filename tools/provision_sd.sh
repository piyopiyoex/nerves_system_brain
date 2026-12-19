#!/usr/bin/env bash
# 予備 SD 専用。firmware を直接書き込み、重要領域を読み戻す。
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[[ $# == 2 ]] || fail 'Usage: sudo provision_sd.sh FIRMWARE /dev/disk/by-id/usb-...'
[[ $EUID == 0 ]] || fail 'Run as root'
for cmd in lsblk blockdev findmnt swapon flock fwup python3 mcopy fsck.fat e2fsck fw_printenv unzip cmp; do
    command -v "$cmd" >/dev/null || fail "Missing command: $cmd"
done
[[ -t 0 ]] || fail 'Interactive confirmation required'
firmware=$(realpath -e -- "$1")
[[ -f $firmware && -s $firmware ]] || fail 'Expected firmware file'
link=$2
[[ $link == /dev/disk/by-id/usb-* && -L $link ]] || fail 'Use a USB whole-disk by-id symlink'
dev=$(realpath -e -- "$link")
[[ -b $dev ]] || fail 'Expected block device'
size=$(blockdev --getsize64 "$dev")
(( size >= 1705984 * 512 && size % 512 == 0 && size / 512 <= 4294967295 )) || fail 'Invalid capacity'
[[ $(blockdev --getss "$dev") == 512 ]] || fail 'Expected 512-byte logical sectors'
identity=$(lsblk -dn -o MAJ:MIN,SERIAL,MODEL -- "$dev")
[[ -n $identity ]] || fail 'Cannot identify device'
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=tools/sd_safety.sh
source "$script_dir/sd_safety.sh"
check_target "$link" "$dev" "$identity" "$size"
exec 9<"$dev"
flock -n 9 || fail 'Device locked'
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# 検証と書き込みには同じ firmware のコピーを使う。
cp -- "$firmware" "$work/input.fw"
"$script_dir/check_provisioning.sh" "$work/input.fw" "$work/preflight.img"
lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,SERIAL,RO,MOUNTPOINTS -- "$dev"
echo 'Disconnect the known-good SD and disable automount. ALL DATA on the target will be destroyed.'
read -r -p "Type ERASE $link : " answer
[[ $answer == "ERASE $link" ]] || fail 'Confirmation rejected'
check_target "$link" "$dev" "$identity" "$size"
[[ $(stat -Lc '%t:%T' /proc/$$/fd/9) == $(stat -Lc '%t:%T' "$dev") ]] || fail 'Opened device mismatch'
# 実デバイスへの書き込みは fwup に任せる。
NERVES_SERIAL_NUMBER=provisioning-test fwup -a -d "$dev" -i "$work/input.fw" -t complete
sync
blockdev --flushbufs "$dev"
check_target "$link" "$dev" "$identity" "$size"
mkdir "$work/readback"
"$script_dir/verify_provisioning.sh" "$work/input.fw" "$dev" "$size" "$work/readback"
check_target "$link" "$dev" "$identity" "$size"
echo 'PASS: critical region readback; hardware boot is not verified.'
