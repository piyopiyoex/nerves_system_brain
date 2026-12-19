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
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
image=$work/disk.img
fwup --version
sha256sum "$firmware"
truncate -s "$capacity" "$image"
NERVES_SERIAL_NUMBER=provisioning-test fwup -a -d "$image" -i "$firmware" -t complete
"$(dirname "$0")/inspect_sd.sh" "$image"
python3 - "$image" "$work" "$capacity" <<'PY'
import os, struct, sys
with open(sys.argv[1], 'rb') as f:
    m = f.read(512)
    assert m[510:] == b'\x55\xaa'
    expected = [(128,12,2048,131072),(0,131,133120,524288),(0,131,657408,524288),(0,131,1181696,int(sys.argv[3])//512-1181696)]
    for i, want in enumerate(expected):
        p = m[446+i*16:462+i*16]
        assert (p[0],p[4],*struct.unpack_from('<II',p,8)) == want, f'MBR p{i+1}'
    for name,start,count in [('boot',2048,131072),('rootfs',133120,524288)]:
        f.seek(start*512)
        with open(os.path.join(sys.argv[2],name), 'wb') as out:
            for _ in range(count//2048):
                chunk=f.read(1048576)
                assert len(chunk)==1048576
                out.write(chunk)
    for start in (657408,1181696):
        f.seek(start*512)
        assert f.read(256*512)==b'\xff'*(256*512), 'fresh partition marker'
PY
# 既知の label 差異だけを許容し、その他の診断は失敗とする。
fat_status=0
LC_ALL=C fsck.fat -n "$work/boot" > "$work/fat.log" 2>&1 || fat_status=$?
cat "$work/fat.log"
fat_warning=$("$(dirname "$0")/classify_fat.sh" "$fat_status" "$work/fat.log" "$work/boot")
if [[ -n $fat_warning ]]; then
    echo "WARNING: $fat_warning" >&2
fi
e2fsck -fn "$work/rootfs"
unzip -p "$firmware" data/rootfs.img > "$work/rootfs.expected"
[[ -s "$work/rootfs.expected" ]]
cmp -n "$(stat -c %s "$work/rootfs.expected")" "$work/rootfs.expected" "$work/rootfs"
for pair in edsh6exe.bin:edsh6exe.bin zImage:zImage imx28-pwsh6.dtb:imx28-pwsh6.dtb imx28-pwsh6-host.dtb:imx28-pwsh6-host.dtb imx28-pwsh6-peripheral.dtb:imx28-pwsh6-peripheral.dtb uEnv.a.txt:uenv-a.txt uEnv.b.txt:uenv-b.txt uEnv.auto-a.txt:uenv-auto-a.txt uEnv.auto-b.txt:uenv-auto-b.txt uEnv.txt:uenv-auto-a.txt; do
    name=${pair%%:*}; resource=${pair#*:}
    unzip -p "$firmware" "data/brain-$resource" > "$work/expected"
    [[ -s "$work/expected" ]]
    mcopy -o -i "$work/boot" "::$name" "$work/actual"
    cmp "$work/expected" "$work/actual"
done
printf '%s 0x2000 0x2000\n' "$image" > "$work/env"
printf '%s 0x4000 0x4000\n' "$image" > "$work/state"
[[ $(fw_printenv -c "$work/env" -n nerves_fw_active) == a ]]
[[ $(fw_printenv -c "$work/env" -n brain_app_partition_state) == fresh ]]
[[ $(fw_printenv -c "$work/state" -n brain_boot_state) == a ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_validated) == 1 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_platform) == brain ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_devpath) == /dev/mmcblk1p4 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_fstype) == ext4 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_target) == /root ]]
# 排他的な新規ファイル作成により既存ファイルやデバイスを上書きしない。
python3 - "$image" "$output" <<'PYOUT'
import shutil, sys
with open(sys.argv[1], 'rb') as src, open(sys.argv[2], 'xb') as dst:
    shutil.copyfileobj(src, dst)
PYOUT
python3 - "$firmware" "$output" "$fat_warning" <<'PYMANIFEST'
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
sha256sum "$output"
echo 'Host provisioning checks passed; hardware boot is not verified.'
