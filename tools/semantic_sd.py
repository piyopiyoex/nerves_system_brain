"""検証済み reference と SD の内容を読み取り専用で比較する。"""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

BOOT_FILES = ('edsh6exe.bin', 'zImage', 'imx28-pwsh6.dtb',
              'imx28-pwsh6-host.dtb', 'imx28-pwsh6-peripheral.dtb',
              'uEnv.a.txt', 'uEnv.b.txt', 'uEnv.auto-a.txt',
              'uEnv.auto-b.txt', 'uEnv.txt')


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True)
    return {'exit_code': result.returncode, 'stdout': result.stdout,
            'stderr': result.stderr}


def extract(fd, offset, length, path):
    with path.open('wb') as out:
        while length:
            n = min(length, 1048576)
            chunk = os.pread(fd, n, offset)
            if len(chunk) != n:
                raise OSError('short semantic read')
            out.write(chunk)
            offset += n
            length -= n


def compare(a, b):
    return {'source': a, 'reference': b, 'status': 'match' if a == b else 'different'}


def file_hash(path):
    with path.open('rb') as f:
        h = hashlib.sha256()
        for chunk in iter(lambda: f.read(1048576), b''):
            h.update(chunk)
        return h.hexdigest()


def semantic(src, ref, firmware, manifest, digest, revalidate):
    # firmware の由来を manifest と照合し、payload の長さを取得する。
    with open(firmware, 'rb') as fw:
        if digest(fw.fileno(), 0, os.fstat(fw.fileno()).st_size) != manifest['firmware_sha256']:
            raise ValueError('firmware SHA256 mismatch')
        with zipfile.ZipFile(fw) as archive:
            length = archive.getinfo('data/rootfs.img').file_size
    if not 0 < length <= 268435456:
        raise ValueError('invalid rootfs payload length')
    report = {'read_mode': 'buffered', 'boot_files': {}, 'environment': {}, 'filesystem_checks': {}}
    with tempfile.TemporaryDirectory(prefix='brain-semantic-') as tmp:
        root = Path(tmp)
        values = {}
        for label, fd in [('source', src), ('reference', ref)]:
            revalidate()
            folder = root / label
            folder.mkdir()
            boot, metadata, fs = (folder / name for name in ('boot', 'metadata', 'rootfs'))
            extract(fd, 1048576, 67108864, boot)
            extract(fd, 0, 1048576, metadata)
            extract(fd, 68157440, 268435456, fs)
            report['filesystem_checks'][label] = {'fat': run('fsck.fat', '-n', str(boot)),
                                                  'ext': run('e2fsck', '-fn', str(fs))}
            files = {}
            for name in BOOT_FILES:
                target = folder / name
                result = run('mcopy', '-i', str(boot), '::' + name, str(target))
                files[name] = {'sha256': file_hash(target)} if result['exit_code'] == 0 else {'error': result}
            envs = {}
            for name, offset, size in [('nerves', '0x2000', '0x2000'), ('brain', '0x4000', '0x4000')]:
                config = folder / (name + '.conf')
                config.write_text(f'{metadata} {offset} {size}\n')
                result = run('fw_printenv', '-c', str(config))
                envs[name] = result
            values[label] = (files, envs, digest(fd, 68157440, length))
            revalidate()
        a, b = values['source'], values['reference']
        for name in BOOT_FILES:
            entry = compare(a[0][name], b[0][name])
            if 'error' in a[0][name] or 'error' in b[0][name]:
                entry['status'] = 'read_error'
            report['boot_files'][name] = entry
        for name in ('nerves', 'brain'):
            x, y = a[1][name], b[1][name]
            if x['exit_code'] or y['exit_code'] or x['stderr'] or y['stderr']:
                report['environment'][name] = {'status': 'read_error', 'source': x, 'reference': y}
                continue
            def fields(result):
                return dict(line.split('=', 1) for line in result['stdout'].splitlines() if '=' in line)
            p, q = fields(x), fields(y)
            report['environment'][name] = {key: compare(p.get(key), q.get(key)) for key in sorted(p.keys() | q.keys())}
        report['rootfs_payload'] = dict(compare(a[2], b[2]), length=length)
    return report
