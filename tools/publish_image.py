import os, sys
src, dst = sys.argv[1:]
for path in (src, src + '.json'):
    with open(path, 'rb') as f:
        os.fsync(f.fileno())
os.link(src, dst)
try:
    os.link(src + '.json', dst + '.json')
except BaseException:
    if os.path.samestat(os.stat(src), os.lstat(dst)):
        os.unlink(dst)
    raise
