#!/usr/bin/env bash
# fsck.fat の既知の診断だけを許容する。未知の出力は拒否する。
set -euo pipefail
[[ $# == 3 ]] || exit 2
python3 - "$@" <<'PY'
import re
import sys

status, log, device = sys.argv[1:]
lines = open(log, encoding='utf-8').read().splitlines()
header = r'fsck\.fat [0-9]+\.[0-9]+ \([0-9]{4}-[0-9]{2}-[0-9]{2}\)'
summary = re.escape(device) + r': [0-9]+ files, [0-9]+/[0-9]+ clusters'
known = [
    "There is no label in boot sector, but there is volume label 'BOOT' stored in root directory",
    '  Auto-copying volume label from root directory to boot sector.',
    '',
    'Leaving filesystem unchanged.',
]
if len(lines) >= 2 and re.fullmatch(header, lines[0]) and re.fullmatch(summary, lines[-1]):
    if status == '0' and lines[1:-1] == []:
        sys.exit(0)
    if status == '1' and lines[1:-1] == known:
        print('fat_boot_volume_label_mismatch')
        sys.exit(0)
print('Unexpected fsck.fat result; refusing image', file=sys.stderr)
sys.exit(1)
PY
