#!/usr/bin/env bash
# 予備 SD 専用。firmware を直接書き込み、重要領域を読み戻す。
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[[ $# == 3 ]] || fail 'Usage: sudo provision_sd.sh FIRMWARE /dev/disk/by-id/usb-... NEW_REPORT.json'
[[ $EUID == 0 ]] || fail 'Run as root'
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=tools/provisioning_fwup.sh
source "$script_dir/provisioning_fwup.sh"
brain_require_provisioning_fwup
FWUP_BIN=$BRAIN_PROVISIONING_FWUP
FWUP_VERSION=$BRAIN_PROVISIONING_FWUP_VERSION_ACTUAL
for cmd in lsblk blockdev findmnt swapon flock udevadm stat sha256sum python3 mcopy fsck.fat e2fsck fw_printenv unzip cmp; do
    command -v "$cmd" >/dev/null || fail "Missing command: $cmd"
done
[[ -t 0 ]] || fail 'Interactive confirmation required'
firmware=$(realpath -e -- "$1")
[[ -f $firmware && -s $firmware ]] || fail 'Expected firmware file'
report=$(realpath -m -- "$3")
[[ -d $(dirname -- "$report") ]] || fail 'Report directory missing'
[[ ! -e $report && ! -L $report && ! -e $report.verified.json && ! -L $report.verified.json ]] || fail 'Report already exists'
serial=${NERVES_SERIAL_NUMBER:-provisioning-test}
[[ $serial =~ ^[a-zA-Z0-9_-]{1,64}$ ]] || fail 'Invalid Nerves serial number'
link=$2
[[ $link == /dev/disk/by-id/usb-* && -L $link ]] || fail 'Use a USB whole-disk by-id symlink'
dev=$(realpath -e -- "$link")
[[ -b $dev ]] || fail 'Expected block device'
size=$(blockdev --getsize64 "$dev")
(( size >= 1705984 * 512 && size % 512 == 0 && size / 512 <= 4294967295 )) || fail 'Invalid capacity'
[[ $(blockdev --getss "$dev") == 512 ]] || fail 'Expected 512-byte logical sectors'
identity=$(lsblk -dn -o MAJ:MIN,SERIAL,MODEL -- "$dev")
[[ -n $identity ]] || fail 'Cannot identify device'
# shellcheck source=tools/sd_safety.sh
source "$script_dir/sd_safety.sh"
check_target "$link" "$dev" "$identity" "$size"
exec 9<"$dev"
flock -n 9 || fail 'Device locked'
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# 検証と書き込みには同じ firmware のコピーを使う。
cp -- "$firmware" "$work/input.fw"
FWUP_BIN=$FWUP_BIN NERVES_SERIAL_NUMBER=$serial "$script_dir/check_provisioning.sh" "$work/input.fw" "$work/preflight.img"
lsblk -o NAME,SIZE,TYPE,TRAN,MODEL,SERIAL,RO,MOUNTPOINTS -- "$dev"
echo 'Disconnect the known-good SD and disable automount. ALL DATA on the target will be destroyed.'
read -r -p "Type ERASE $link : " answer
[[ $answer == "ERASE $link" ]] || fail 'Confirmation rejected'
check_target "$link" "$dev" "$identity" "$size"
[[ $(stat -Lc '%t:%T' /proc/$$/fd/9) == $(stat -Lc '%t:%T' "$dev") ]] || fail 'Opened device mismatch'
# 書き込み前に報告先を排他的に確保する。失敗時も未完了の記録を残す。
python3 - "$report" "$work/preflight.img.json" "$link" "$identity" "$size" "$serial" "$FWUP_VERSION" "$FWUP_BIN" <<'PYREPORT'
import json, os, sys
report, preflight, device, identity, size, serial, fwup_version, fwup_path = sys.argv[1:]
with open(preflight) as f:
    data = json.load(f)
with open(report, 'x') as f:
    json.dump(dict(schema=1, status='incomplete', firmware_sha256=data['firmware_sha256'],
                   device=device, identity=identity, capacity_bytes=int(size), serial=serial,
                   fwup=fwup_version, fwup_path=fwup_path,
                   hardware_boot_verified=False), f, indent=2)
    f.write('\n')
    f.flush()
    os.fsync(f.fileno())
PYREPORT
check_target "$link" "$dev" "$identity" "$size"
# 実デバイスへの書き込みは fwup に任せる。
NERVES_SERIAL_NUMBER=$serial "$FWUP_BIN" -a -d "$dev" -i "$work/input.fw" -t complete
sync
udevadm settle
check_target "$link" "$dev" "$identity" "$size"
blockdev --flushbufs "$dev"
check_target "$link" "$dev" "$identity" "$size"
mkdir "$work/readback"
"$script_dir/verify_provisioning.sh" "$work/input.fw" "$dev" "$size" "$work/readback"
check_target "$link" "$dev" "$identity" "$size"
# 成功時のみ別の完了記録を排他的に作成する。
python3 - "$report" "$work/readback/warning" <<'PYREPORT'
import json, os, sys
report, warning = sys.argv[1:]
with open(report) as f:
    data = json.load(f)
with open(warning) as f:
    value = f.read().strip()
data.update(status='readback_verified', warnings=[value] if value else [])
# 完了記録は書き終えてから公開する。
import tempfile
with tempfile.NamedTemporaryFile(mode='w', dir=os.path.dirname(report), delete=False) as f:
    json.dump(data, f, indent=2)
    f.write('\n')
    f.flush()
    os.fsync(f.fileno())
try:
    os.link(f.name, report + '.verified.json')
finally:
    os.unlink(f.name)
PYREPORT
echo 'PASS: critical region readback; hardware boot is not verified.'
