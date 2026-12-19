#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
python3 - "$work" <<'PYTEST'
import pathlib, struct, sys
p = pathlib.Path(sys.argv[1]) / 'reference'
with p.open('wb') as f:
    f.truncate(873463808)
    m = bytearray(512)
    struct.pack_into('<II', m, 454, 2048, 131072)
    m[510:] = b'\x55\xaa'
    f.write(m)
    f.seek(1048576)
    b = bytearray(512)
    struct.pack_into('<H', b, 11, 512)
    b[13] = 1
    struct.pack_into('<H', b, 14, 32)
    b[16] = 2
    struct.pack_into('<II', b, 32, 131072, 1025)
    b[510:] = b'\x55\xaa'
    f.write(b)
PYTEST
cp --sparse=always "$work/reference" "$work/source"
python3 tools/diagnose_sd.py --allow-unverified-reference "$work/source" "$work/reference" > "$work/match.json"
printf '\001' | dd of="$work/source" bs=1 seek=$((1181696*512)) conv=notrunc status=none
if python3 tools/diagnose_sd.py --allow-unverified-reference "$work/source" "$work/reference" > "$work/diff.json"; then exit 1; fi
python3 - "$work" <<'PYTEST'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
a = json.loads((p/'match.json').read_text())
b = json.loads((p/'diff.json').read_text())
assert all(r['status']=='match' for r in a['regions'])
assert [r['name'] for r in b['regions'] if r['status']=='stable_difference']==['p4_marker']
assert not b['hardware_boot_verified']
PYTEST
truncate -s 1048576 "$work/source"
if python3 tools/diagnose_sd.py --allow-unverified-reference "$work/source" "$work/reference" > "$work/short.json"; then exit 1; fi
python3 - "$work/short.json" <<'PYTEST'
import json, sys
with open(sys.argv[1]) as f:
    assert any(r['status']=='read_error' for r in json.load(f)['regions'])
PYTEST
python3 - "$work" <<'PYTEST'
import hashlib, json, pathlib, sys, struct
sys.path.insert(0, 'tools')
from diagnose_sd import classify, capacity_only, check_idle
node = {"name": "/dev/test", "mountpoints": [None], "children": [{"name": "/dev/test1", "mountpoints": [None]}]}
check_idle(node, set(), lambda _: False)
for swaps, holders in [({"/dev/test1"}, lambda _: False), (set(), lambda n: n.endswith("1"))]:
    try:
        check_idle(node, swaps, holders)
    except OSError:
        pass
    else:
        raise AssertionError("busy device accepted")
node["children"][0]["mountpoints"] = ["/mnt/test"]
try:
    check_idle(node, set(), lambda _: False)
except OSError:
    pass
else:
    raise AssertionError("mounted device accepted")
assert classify(['a','b','a'], 'a') == 'unstable'
a = bytearray(512)
a[510:] = b'\x55\xaa'
a[498] = 0x83
struct.pack_into('<II', a, 502, 1181696, 524288)
b = bytearray(a)
struct.pack_into('<I', b, 506, 915456)
assert capacity_only(a, b, 873463808, 1073741824)
b[0] = 1
assert not capacity_only(a, b, 873463808, 1073741824)
p = pathlib.Path(sys.argv[1]) / 'reference'
with p.open('rb') as f:
    h = hashlib.sha256()
    for chunk in iter(lambda: f.read(1048576), b''):
        h.update(chunk)
    sha = h.hexdigest()
p.with_suffix('.json').write_text(json.dumps(dict(schema=2, capacity_bytes=p.stat().st_size, image_sha256=sha)))
PYTEST
python3 tools/diagnose_sd.py "$work/reference" "$work/reference" > "$work/verified.json"
python3 - "$work/verified.json" <<'PYTEST'
import json, sys
with open(sys.argv[1]) as f:
    assert json.load(f)['reference_verification'] == 'manifest_match'
PYTEST
printf '{}' > "$work/reference.json"
if python3 tools/diagnose_sd.py "$work/reference" "$work/reference" >/dev/null; then exit 1; fi
echo 'SD diagnostic checks passed'
