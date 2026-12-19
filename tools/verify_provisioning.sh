#!/usr/bin/env bash
# 読み取り専用の共通検証。作業ディレクトリは呼び出し元が管理する。
set -euo pipefail
[[ $# == 4 ]] || exit 2
firmware=$1
image=$2
capacity=$3
work=$4
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
"$script_dir/inspect_sd.sh" "$image"
python3 - "$image" "$work" "$capacity" <<'PY'
import os, struct, sys
with open(sys.argv[1], 'rb') as f:
    metadata = f.read(1048576)
    assert len(metadata) == 1048576
    with open(os.path.join(sys.argv[2], "metadata"), "wb") as out:
        out.write(metadata)
    m = metadata[:512]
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
fat_warning=$("$script_dir/classify_fat.sh" "$fat_status" "$work/fat.log" "$work/boot")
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
    rm -f -- "$work/actual"
    mcopy -i "$work/boot" "::$name" "$work/actual"
    cmp "$work/expected" "$work/actual"
done
printf '%s 0x2000 0x2000\n' "$work/metadata" > "$work/env"
printf '%s 0x4000 0x4000\n' "$work/metadata" > "$work/state"
[[ $(fw_printenv -c "$work/env" -n nerves_fw_active) == a ]]
[[ $(fw_printenv -c "$work/env" -n brain_app_partition_state) == fresh ]]
[[ $(fw_printenv -c "$work/state" -n brain_boot_state) == a ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_validated) == 1 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_platform) == brain ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_devpath) == /dev/mmcblk1p4 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_fstype) == ext4 ]]
[[ $(fw_printenv -c "$work/env" -n a.nerves_fw_application_part0_target) == /root ]]
printf "%s\n" "$fat_warning" > "$work/warning"
