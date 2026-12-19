#!/usr/bin/env python3
"""SD の読み取り専用診断。差異は観測結果であり故障判定ではない。"""
import argparse
import datetime
import hashlib
import json
import os
import stat
import struct
from collections import Counter
import subprocess
import sys
from pathlib import Path
from semantic_sd import semantic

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


def identity(st):
    return (st.st_dev, st.st_ino, st.st_rdev, st.st_size, st.st_mtime_ns)


def classify(reads, expected):
    if len(set(reads)) != 1:
        return 'unstable'
    return 'match' if reads[0] == expected else 'stable_difference'


def capacity_only(a, b, size_a, size_b):
    # p4 の終端 CHS とセクタ数だけの差異を許容する。
    if size_a == size_b or min(size_a, size_b) < 873463808:
        return False
    for data, size in ((a, size_a), (b, size_b)):
        if len(data) != 512 or data[510:] != b'\x55\xaa' or size % 512:
            return False
        if struct.unpack_from('<II', data, 502) != (1181696, size // 512 - 1181696):
            return False
        if data[498] != 0x83:
            return False
    return a[:499] == b[:499] and a[502:506] == b[502:506] and a[510:] == b[510:]


def kernel_log():
    try:
        result = subprocess.run(['dmesg', '--color=never'], capture_output=True, text=True, timeout=10)
        return {'exit_code': result.returncode, 'stderr': result.stderr,
                'tail': result.stdout.splitlines()[-200:]}
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {'error': str(exc)}


def check_idle(info, swaps, holders):
    # マウント、swap、device mapper 等の利用中デバイスを拒否する。
    def visit(node):
        name = node['name']
        if any(node['mountpoints'] or []) or name in swaps or holders(name):
            raise OSError(f'device in use: {name}')
        for child in node.get('children', []):
            visit(child)
    visit(info)


def block_preflight(source):
    info = json.loads(command('lsblk', '-Jbp', '-o',
        'NAME,TYPE,TRAN,SIZE,RO,LOG-SEC,MODEL,SERIAL,MAJ:MIN,MOUNTPOINTS',
        str(source)))['blockdevices'][0]
    if info['type'] != 'disk' or info['tran'] != 'usb' or info['log-sec'] != 512:
        raise OSError('expected USB disk with 512-byte logical sectors')
    swaps = {os.path.realpath(x) for x in command('swapon', '--noheadings', '--raw', '--show=NAME').splitlines()}
    check_idle(info, swaps, lambda name: any(Path('/sys/class/block', Path(name).name, 'holders').iterdir()))
    return info


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source')
    parser.add_argument('reference', help='verified regular image')
    parser.add_argument('--firmware', help='enable semantic comparison using original firmware')
    parser.add_argument('--allow-unverified-reference', action='store_true')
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
    report = {'schema': 2, 'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'source': str(source), 'reference': str(reference), 'hardware_boot_verified': False,
              'read_mode': 'direct' if block else 'buffered', 'regions': []}
    with source.open('rb') as src, reference.open('rb') as ref:
        fd = src.fileno()
        initial = identity(os.fstat(fd))
        ref_initial = identity(os.fstat(ref.fileno()))
        def revalidate():
            if (Path(args.source).resolve(strict=True) != source or
                    identity(source.stat()) != initial or identity(os.fstat(fd)) != initial or
                    identity(reference.stat()) != ref_initial or identity(os.fstat(ref.fileno())) != ref_initial):
                raise OSError('source or reference changed')
            if block:
                if int(command('blockdev', '--getsize64', pinned)) != capacity:
                    raise OSError('device capacity changed')
                if block_preflight(source) != info:
                    raise OSError('device metadata changed')

        if block:
            pinned = f'/proc/{os.getpid()}/fd/{fd}'
            try:
                info = block_preflight(source)
            except (OSError, subprocess.SubprocessError, ValueError, KeyError) as exc:
                parser.error(f'physical preflight failed: {exc}')
            if source.stat().st_rdev != os.fstat(fd).st_rdev:
                parser.error('device changed')
            capacity = int(command('blockdev', '--getsize64', pinned))
            report['device'] = info
            report['kernel_before'] = kernel_log()
        else:
            capacity = os.fstat(fd).st_size
        refsize = os.fstat(ref.fileno()).st_size
        report.update(capacity_bytes=capacity, reference_capacity_bytes=refsize)
        manifest = Path(str(reference) + '.json')
        if manifest.exists():
            try:
                data = json.loads(manifest.read_text())
                if (data['schema'] != 2 or data['capacity_bytes'] != refsize or
                        data['image_sha256'] != digest(ref.fileno(), 0, refsize)):
                    raise ValueError('reference manifest mismatch')
                report['reference_verification'] = 'manifest_match'
            except (OSError, ValueError, KeyError, TypeError) as exc:
                parser.error(f'invalid reference manifest: {exc}')
        elif args.allow_unverified_reference and not block:
            report['reference_verification'] = 'unverified'
        else:
            parser.error('reference manifest required (unverified override only for regular files)')
        revalidate()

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
                    revalidate()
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
                    revalidate()
                    entry['reads'].append(value)
                entry['status'] = classify(entry['reads'], entry['reference_sha256'])
                if name in ('mbr', 'metadata') and entry['status'] == 'stable_difference':
                    a = os.pread(fd, 512, 0)
                    b = os.pread(ref.fileno(), 512, 0)
                    if capacity_only(a, b, capacity, refsize):
                        # metadata の MBR 以外も一致する場合に限る。
                        if name == 'mbr' or digest(fd, 512, length-512) == digest(ref.fileno(), 512, length-512):
                            entry['capacity_difference_candidate'] = True

            except (OSError, subprocess.SubprocessError) as exc:
                entry.update(status='read_error', error=str(exc))
        if args.firmware:
            if report['reference_verification'] != 'manifest_match':
                parser.error('semantic comparison requires verified reference')
            try:
                report['semantic'] = semantic(fd, ref.fileno(), args.firmware, data, digest, revalidate)
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
                report['semantic'] = {'error': str(exc)}
        if block:
            report['kernel_after'] = kernel_log()
        report['summary'] = dict(Counter(r['status'] for r in report['regions']))
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return int('error' in report.get('semantic', {}) or report['inspection']['exit_code'] != 0 or any(r['status'] != 'match' for r in report['regions']))


if __name__ == '__main__':
    sys.exit(main())
