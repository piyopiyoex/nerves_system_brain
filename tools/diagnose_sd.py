#!/usr/bin/env python3
"""SD の読み取り専用診断。差異は観測結果であり故障判定ではない。"""
import argparse
import datetime
import hashlib
import json
import os
import stat
import subprocess
import sys
from pathlib import Path

REGIONS = [('mbr', 0, 512), ('metadata', 0, 1048576),
           ('boot', 2048*512, 131072*512), ('rootfs_a', 133120*512, 524288*512),
           ('p3_marker', 657408*512, 131072), ('p4_marker', 1181696*512, 131072)]


def command(*args):
    return subprocess.run(args, capture_output=True, text=True, check=True).stdout.strip()


def digest(fd, offset, length):
    h = hashlib.sha256()
    while length:
        n = min(length, 1048576)
        data = os.pread(fd, n, offset)
        if len(data) != n:
            raise OSError('short read')
        h.update(data)
        offset += n
        length -= n
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source')
    parser.add_argument('reference', help='verified regular image')
    parser.add_argument('--region', nargs=2, type=int, metavar=('OFFSET', 'LENGTH'))
    args = parser.parse_args()
    source = Path(args.source).resolve(strict=True)
    reference = Path(args.reference).resolve(strict=True)
    mode = source.stat().st_mode
    block = stat.S_ISBLK(mode)
    if not (block or stat.S_ISREG(mode)) or not reference.is_file():
        parser.error('expected source image or block device and regular reference image')
    if block and (not args.source.startswith('/dev/disk/by-id/usb-') or not Path(args.source).is_symlink()):
        parser.error('use USB whole-disk by-id symlink')
    regions = list(REGIONS)
    if args.region:
        offset, length = args.region
        if offset < 0 or length <= 0 or offset % 512 or length % 512:
            parser.error('region must be positive and sector aligned')
        regions.append(('custom', offset, length))
    report = {'schema': 1, 'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'source': str(source), 'reference': str(reference), 'hardware_boot_verified': False,
              'read_mode': 'direct' if block else 'buffered', 'regions': []}
    with source.open('rb') as src, reference.open('rb') as ref:
        fd = src.fileno()
        if block:
            pinned = f'/proc/{os.getpid()}/fd/{fd}'
            info = json.loads(command('lsblk', '-Jbd', '-o', 'NAME,TYPE,TRAN,SIZE,RO,LOG-SEC,MODEL,SERIAL', str(source)))['blockdevices'][0]
            if info['type'] != 'disk' or info['tran'] != 'usb' or info['log-sec'] != 512:
                parser.error('expected USB disk with 512-byte logical sectors')
            if source.stat().st_rdev != os.fstat(fd).st_rdev:
                parser.error('device changed')
            capacity = int(command('blockdev', '--getsize64', pinned))
            report['device'] = info
        else:
            capacity = os.fstat(fd).st_size
        refsize = os.fstat(ref.fileno()).st_size
        report.update(capacity_bytes=capacity, reference_capacity_bytes=refsize)
        inspection = subprocess.run([str(Path(__file__).with_name('inspect_sd.sh')), f'/proc/{os.getpid()}/fd/{fd}'], capture_output=True, text=True)
        report['inspection'] = {'exit_code': inspection.returncode, 'stdout': inspection.stdout, 'stderr': inspection.stderr}
        for name, offset, length in regions:
            entry = {'name': name, 'offset': offset, 'length': length, 'reads': []}
            report['regions'].append(entry)
            try:
                if offset + length > min(capacity, refsize):
                    raise OSError('region outside source or reference')
                entry['reference_sha256'] = digest(ref.fileno(), offset, length)
                for _ in range(3):
                    if block:
                        # dd の direct I/O を使い、読み取り済みデータは保存しない。
                        with subprocess.Popen(['dd', f'if={pinned}', 'iflag=direct,fullblock,skip_bytes,count_bytes', 'bs=128K', f'skip={offset}', f'count={length}', 'status=none'], stdout=subprocess.PIPE) as proc:
                            h = hashlib.sha256()
                            total = 0
                            while chunk := proc.stdout.read(1048576):
                                h.update(chunk)
                                total += len(chunk)
                            if proc.wait() or total != length:
                                raise OSError('direct read failed or short read')
                            value = h.hexdigest()
                    else:
                        value = digest(fd, offset, length)
                    entry['reads'].append(value)
                entry['status'] = ('unstable' if len(set(entry['reads'])) != 1 else
                                   'match' if entry['reads'][0] == entry['reference_sha256'] else 'stable_difference')
            except OSError as exc:
                entry.update(status='read_error', error=str(exc))
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return int(report['inspection']['exit_code'] != 0 or any(r['status'] != 'match' for r in report['regions']))


if __name__ == '__main__':
    sys.exit(main())
