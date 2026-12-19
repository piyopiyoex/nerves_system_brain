#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# PW-SH6: FAT provisioning diagnostics (regular files only).
set -euo pipefail
export LC_ALL=C
umask 077

if [[ $# != 1 || ! -f ${1:-} ]]; then
    echo "Usage: $0 firmware.fw" >&2
    exit 2
fi
for cmd in fwup mkfs.fat fsck.fat python3 truncate dd cp tee sha256sum mktemp realpath; do
    command -v "$cmd" >/dev/null || { echo "Missing dependency: $cmd" >&2; exit 2; }
done
FW=$(realpath "$1")
WORK=$(mktemp -d /tmp/brain-fat-provisioning.XXXXXX)
exec > >(tee "$WORK/report.txt") 2>&1
trap 'echo "Results retained in: $WORK"' EXIT

echo '=== Environment ==='
fwup --version
sha256sum "$FW"
echo "Working directory: $WORK"

echo '=== Generate fresh fwup disk ==='
truncate -s 833M "$WORK/fwup.img"
fwup -a -d "$WORK/fwup.img" -i "$FW" -t complete
# Verify partition geometry before extracting it.
python3 - "$WORK/fwup.img" <<'PY'
import struct, sys
with open(sys.argv[1], 'rb') as f:
    m = f.read(512)
assert m[510:512] == b'\x55\xaa', 'Invalid MBR signature'
for i in range(4):
    e = m[446+i*16:462+i*16]
    start, count = struct.unpack_from('<II', e, 8)
    print(f'p{i+1}: flag={e[0]:#04x} type={e[4]:#04x} start={start} count={count}')
    if i == 0:
        assert (start, count) == (2048, 131072), 'Unexpected boot partition geometry'
PY
dd if="$WORK/fwup.img" of="$WORK/fwup-fat.img" bs=512 skip=2048 count=131072 status=none
cp "$WORK/fwup-fat.img" "$WORK/fwup-fat-repaired.img"
truncate -s 64M "$WORK/linux-fat.img"
mkfs.fat -F 32 -S 512 -s 1 -h 2048 -n BOOT "$WORK/linux-fat.img"

check_fat() {
    local name=$1 rc=0
    echo "=== fsck: $name ==="
    fsck.fat -vn "$WORK/$name.img" || rc=$?
    printf '%s\t%s\n' "$name" "$rc" >> "$WORK/status.tsv"
    echo "Exit status: $rc"
}
check_fat fwup-fat
check_fat linux-fat
echo '=== Repair experimental copy ==='
rc=0
fsck.fat -a "$WORK/fwup-fat-repaired.img" || rc=$?
echo "Repair exit status: $rc"
printf 'repair-operation\t%s\n' "$rc" >> "$WORK/status.tsv"
check_fat fwup-fat-repaired

python3 - "$WORK" <<'PY'
import pathlib, struct, sys
p = pathlib.Path(sys.argv[1])
names = ['fwup-fat', 'linux-fat', 'fwup-fat-repaired']
print('=== BPB comparison ===')
for name in names:
    with (p / (name + '.img')).open('rb') as f:
        b = f.read(512)
    u16 = lambda o: struct.unpack_from('<H', b, o)[0]
    u32 = lambda o: struct.unpack_from('<I', b, o)[0]
    total = u16(19) or u32(32)
    fat = u16(22) or u32(36)
    root = (u16(17)*32 + u16(11)-1)//u16(11)
    clusters = (total-u16(14)-b[16]*fat-root)//b[13]
    print(name, dict(oem=b[3:11], sector=u16(11), cluster=b[13], reserved=u16(14), fats=b[16], fat_sectors=fat, clusters=clusters, tracks=u16(24), heads=u16(26), hidden=u32(28), root_cluster=u32(44), backup=u16(50), label=b[71:82], signature=b[510:512].hex()))
print('=== Repair byte differences (zero-based offsets) ===')
count = 0
with (p/'fwup-fat.img').open('rb') as a, (p/'fwup-fat-repaired.img').open('rb') as b, (p/'repair-diff.tsv').open('w') as out:
    out.write('offset\tsector\told_hex\tnew_hex\n')
    offset = 0
    while True:
        x, y = a.read(65536), b.read(65536)
        if len(x) != len(y):
            raise RuntimeError('Repair changed image length')
        if not x: break
        if x != y:
            for i, (old, new) in enumerate(zip(x,y)):
                if old != new:
                    pos = offset+i
                    line = f'{pos}\t{pos//512}\t{old:02x}\t{new:02x}'
                    out.write(line+'\n')
                    if count < 80: print(line)
                    count += 1
        offset += len(x)
print(f'Total changed bytes: {count}')
PY
sha256sum "$WORK/"*.img
echo '=== Summary ==='
cat "$WORK/status.tsv"
# Original inconsistency is a diagnostic finding, not a script execution failure.
# Fail if either clean reference or repaired copy remains inconsistent.
python3 - "$WORK/status.tsv" <<'PY'
import sys
s = dict(line.strip().split('\t') for line in open(sys.argv[1]))
if s['fwup-fat'] not in ('0', '1') or s['linux-fat'] != '0' or s['fwup-fat-repaired'] != '0' or s['repair-operation'] not in ('0', '1'):
    sys.exit(1)
PY
