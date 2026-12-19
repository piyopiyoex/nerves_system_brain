#!/usr/bin/env bash
# 実際の firmware から新規イメージを作成し、初期状態を検証する。
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: check_provisioning.sh FIRMWARE.fw NEW_IMAGE.img' >&2; exit 2; }
firmware=$(realpath "$1")
output=$2
[[ -f "$firmware" && -s "$firmware" ]] || exit 2
[[ ! -e "$output" && ! -L "$output" ]] || { echo 'Output must not exist' >&2; exit 2; }
for cmd in fwup python3 mcopy fsck.fat e2fsck fw_printenv unzip cmp; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }; done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
image=$work/disk.img
fwup --version
sha256sum "$firmware"
truncate -s $((1705984 * 512)) "$image"
NERVES_SERIAL_NUMBER=provisioning-test fwup -a -d "$image" -i "$firmware" -t complete
"$(dirname "$0")/inspect_sd.sh" "$image"
python3 - "$image" "$work" <<'PY'
import os, struct, sys
with open(sys.argv[1], 'rb') as f:
    m = f.read(512)
    assert m[510:] == b'\x55\xaa'
    expected = [(128,12,2048,131072),(0,131,133120,524288),(0,131,657408,524288),(0,131,1181696,524288)]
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
fsck.fat -n "$work/boot"
e2fsck -fn "$work/rootfs"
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
# 排他的な新規ファイル作成により既存ファイルやデバイスを上書きしない。
python3 - "$image" "$output" <<'PYOUT'
import shutil, sys
with open(sys.argv[1], 'rb') as src, open(sys.argv[2], 'xb') as dst:
    shutil.copyfileobj(src, dst)
PYOUT
sha256sum "$output"
echo 'Host provisioning checks passed; hardware boot is not verified.'
