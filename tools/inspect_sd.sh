#!/usr/bin/env bash
# MBR と FAT BPB を読み取り専用で調べる。デバイスへの書き込みは行わない。
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: inspect_sd.sh IMAGE_OR_DEVICE' >&2; exit 2; }
[[ -f "$1" || -b "$1" ]] || { echo 'Expected regular file or block device' >&2; exit 2; }
python3 - "$1" <<'PY'
import struct, sys
with open(sys.argv[1], 'rb') as f:
    m = f.read(512)
    if len(m) != 512 or m[510:] != b'\x55\xaa':
        raise SystemExit('Invalid MBR signature')
    for i in range(4):
        p = m[446+i*16:462+i*16]
        start, count = struct.unpack_from('<II', p, 8)
        print(f'p{i+1}: flag=0x{p[0]:02x} type=0x{p[4]:02x} start={start} count={count} chs={p[1:4].hex()}/{p[5:8].hex()}')
        if i == 0:
            boot = start
    f.seek(boot * 512)
    b = f.read(512)
    if len(b) != 512 or b[510:] != b'\x55\xaa':
        raise SystemExit('Invalid FAT boot sector signature')
    u16 = lambda o: struct.unpack_from('<H', b, o)[0]
    u32 = lambda o: struct.unpack_from('<I', b, o)[0]
    sector, cluster, reserved, fats, entries = u16(11), b[13], u16(14), b[16], u16(17)
    total, fat_size = u16(19) or u32(32), u16(22) or u32(36)
    if not sector or not cluster or not fat_size:
        raise SystemExit('Invalid FAT BPB')
    clusters = (total - reserved - fats * fat_size - (entries * 32 + sector - 1)//sector)//cluster
    kind = 12 if clusters < 4085 else 16 if clusters < 65525 else 32
    print(f'FAT{kind}: bytes_per_sector={sector} sectors_per_cluster={cluster} reserved={reserved} fats={fats} root_entries={entries} total={total} fat_sectors={fat_size} clusters={clusters} hidden={u32(28)}')
    print(f'OEM={b[3:11].hex()} boot_sector={b.hex()}')
PY
