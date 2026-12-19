#!/usr/bin/env bash
# 実際の firmware から新規イメージを作成し、初期状態を検証する。
set -euo pipefail
[[ $# == 2 || $# == 3 ]] || { echo 'Usage: check_provisioning.sh FIRMWARE.fw NEW_IMAGE.img [CAPACITY_BYTES]' >&2; exit 2; }
firmware=$(realpath "$1")
output=$2
capacity=${3:-873463808}
[[ $capacity =~ ^[1-9][0-9]{0,12}$ ]] || exit 2
(( capacity >= 1705984 * 512 && capacity % 512 == 0 && capacity / 512 <= 4294967295 )) || exit 2
[[ ! -e "$output.json" && ! -L "$output.json" ]] || exit 2
[[ -f "$firmware" && -s "$firmware" ]] || exit 2
[[ ! -e "$output" && ! -L "$output" ]] || { echo 'Output must not exist' >&2; exit 2; }
for cmd in fwup python3 mcopy fsck.fat e2fsck fw_printenv unzip cmp; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }; done
work=$(mktemp -d -- "$(dirname -- "$output")/.brain-image.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
image=$work/disk.img
cp -- "$firmware" "$work/input.fw"
firmware=$work/input.fw
fwup --version
sha256sum "$firmware"
truncate -s "$capacity" "$image"
NERVES_SERIAL_NUMBER=${NERVES_SERIAL_NUMBER:-provisioning-test} fwup -a -d "$image" -i "$firmware" -t complete
"$(dirname "$0")/verify_provisioning.sh" "$firmware" "$image" "$capacity" "$work"
fat_warning=$(cat "$work/warning")
# 検証済みの一時ファイルから manifest を作成する。
python3 - "$firmware" "$image" "$fat_warning" <<'PYMANIFEST'
import hashlib, json, os, subprocess, sys, zipfile

def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
        h.update(chunk)
    return h.hexdigest()

firmware, image, fat_warning = sys.argv[1:]
with open(firmware, 'rb') as f, open(image, 'rb') as i, zipfile.ZipFile(firmware) as z:
    manifest = dict(schema=2, warnings=[fat_warning] if fat_warning else [], capacity_bytes=os.path.getsize(image),
                    firmware_sha256=digest(f), image_sha256=digest(i),
                    fwup=subprocess.check_output(['fwup', '--version'], text=True).strip(),
                    boot_assets={}, hardware_boot_verified=False)
    for name in z.namelist():
        if name.startswith('data/brain-'):
            with z.open(name) as asset:
                manifest['boot_assets'][name] = digest(asset)
with open(image + '.json', 'x') as out:
    json.dump(manifest, out, indent=2, sort_keys=True)
    out.write('\n')
PYMANIFEST
# 同一ファイルシステム上で上書きなしに公開する。manifest を完了印とする。
python3 - "$image" "$output" <<'PYPUBLISH'
import os, sys
src, dst = sys.argv[1:]
for path in (src, src + '.json'):
    with open(path, 'rb') as f:
        os.fsync(f.fileno())
os.link(src, dst)
try:
    os.link(src + '.json', dst + '.json')
except BaseException:
    if os.path.samestat(os.stat(src), os.lstat(dst)):
        os.unlink(dst)
    raise
PYPUBLISH
sha256sum "$output"
echo 'Host provisioning checks passed; hardware boot is not verified.'
