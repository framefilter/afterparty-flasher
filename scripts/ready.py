#!/usr/bin/env python3
"""Is this computer ready to flash and install? Lists everything that is missing at once, and prepares what it can.

  scripts/ready.py <this folder> <Afterparty folder> <data folder> [--flash-only]

Downloads nothing and installs nothing. From Harman's files, which you get yourself, it unpacks the flashing tool, takes
the small helper program for restarting the speaker, and builds the changed system. Exit 0: ready. Exit 1: the list says
what is missing. --flash-only: to finish a flash; Afterparty can wait.
"""
import ctypes, glob, gzip, hashlib, importlib.util, os, platform, re, shutil, subprocess, sys, tempfile, zipfile
sys.dont_write_bytecode = True

RELEASES = 'https://github.com/coggy9/HKHacking/releases/tag/'
ZIP, STOCK = 'Harman.Kardon.INVOKE.Flashing.zip', '83_IMAGE'
FILES = {ZIP: ('HarmanFlash', 'e47dc15d64a37c0b5226860290bfa5365f98cc6e595a5f23a2f3a7c6e7108d47'),
         STOCK: ('StockRoot', 'f59d0a56f5d3d4cc90b146e2433ec32da36239e6c4373813d57fe92e19326cc7')}
AFTERPARTY = 'https://github.com/framefilter/afterparty'
BUSYBOX = '5fc83ab6cd37841b8d73e07bf3cd8af47ae5af56c93fe085b2db91e0d1f4207b'      # Harman's, from the flashing tool's 82_IMAGE
RULES = '99-invoke-marvell.rules'
# program: package on Fedora, on Debian and Ubuntu
PROGRAMS = {'adb': ('android-tools', 'adb'), 'nmap': ('nmap', 'nmap'), 'nmcli': ('NetworkManager', 'network-manager'), 'socat': ('socat', 'socat'),
            'mksquashfs': ('squashfs-tools', 'squashfs-tools'), 'ssh': ('openssh-clients', 'openssh-client'), 'curl': ('curl', 'curl'),
            'libusb': ('libusb1', 'libusb-1.0-0')}
NEEDS_GB, NEEDS_TMP_GB = 2, 0.6


def sha(path):
    h = hashlib.sha256()
    try:
        with open(path, 'rb') as f:
            while b := f.read(1 << 20): h.update(b)
    except OSError: return None
    return h.hexdigest()


def out(*cmd):
    try: return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors='replace').stdout
    except OSError: return ''


def tool(root, name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), f'{root}/tools/{name}.py')
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m


def write(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + '.tmp', 'wb') as f: f.write(data)
    os.chmod(path + '.tmp', mode); os.replace(path + '.tmp', path)


def computer(root):
    """What this computer lacks."""
    if platform.system() != 'Linux' or platform.machine() != 'x86_64':
        yield 'A PC with Linux (64-bit Intel or AMD). Harman\'s flashing tool runs on nothing else.'
    lack = [p for p in PROGRAMS if p != 'libusb' and not shutil.which(p)]
    try: ctypes.CDLL('libusb-1.0.so.0')
    except OSError: lack.append('libusb')
    if lack:
        try: ids = re.findall(r'^ID(?:_LIKE)?="?([^"\n]*)', open(os.environ.get('READY_OS', '/etc/os-release')).read(), re.M)
        except OSError: ids = []
        ids = ' '.join(ids).split()
        how = next((f'sudo {cmd} install ' + ' '.join(PROGRAMS[p][i] for p in lack)
                    for i, cmd, names in ((0, 'dnf', ('fedora',)), (1, 'apt', ('debian', 'ubuntu'))) if set(names) & set(ids)), None)
        yield f'Programs. Install them with:\n{how}' if how else 'Programs. Install these: ' + ', '.join(lack)
    if 'mksquashfs' not in lack:
        v = re.search(r'version (\d+)\.(\d+)(?:\.\d+)?', out('mksquashfs', '-version'))
        if not v or (int(v[1]), int(v[2])) < (4, 6):
            yield f'squashfs-tools 4.6 or newer. This computer has {v[0] if v else "an unknown version"}.'
    if 'nmcli' not in lack:
        if 'running' not in out('nmcli', '-t', '-f', 'RUNNING', 'general').split(): yield 'NetworkManager, running. The guide uses it to join the speaker\'s network.'
        elif 'wifi' not in out('nmcli', '-t', '-f', 'TYPE', 'dev').split(): yield 'Wi-Fi in this computer. The guide has to join the speaker\'s own network.'
    rules = [open(f, errors='replace').read() for d in os.environ.get('READY_RULES', '/etc/udev/rules.d:/usr/lib/udev/rules.d').split(':')
             for f in glob.glob(f'{d}/*.rules')]
    if not any('"1286"' in r and '"0d02"' in r for r in rules):
        yield (f'Permission to use the speaker over USB. Allow it with:\nsudo cp "{root}/tools/{RULES}" /etc/udev/rules.d/\n'
               'sudo udevadm control --reload')
    if (free := shutil.disk_usage(root).free / 1e9) < NEEDS_GB: yield f'{NEEDS_GB} GB of free space for the backup. There are {free:.1f} GB.'
    tmp = tempfile.gettempdir()
    if (free := shutil.disk_usage(tmp).free / 1e9) < NEEDS_TMP_GB: yield f'{NEEDS_TMP_GB} GB of free space in {tmp}. There are {free:.1f} GB. Restarting this computer usually empties it.'


def harman(root):
    """Which of Harman's files are missing."""
    for name, (release, want) in FILES.items():
        path = f'{root}/firmware/{name}'; have = sha(path)
        if have == want: continue
        yield (f'{name}' + (' is there, but it is not the right file. Download it again:' if have else '. Download it:')
               + f'\n{RELEASES}{release}\nand put it in {root}/firmware/')


def prepare(root, data):
    """Everything that can be made from Harman's files. What is there and right stays untouched."""
    to = f'{root}/firmware/extracted/flashing'
    with zipfile.ZipFile(f'{root}/firmware/{ZIP}') as z:
        for i in z.infolist():
            if i.is_dir() or not i.filename.startswith('marvell_flash_tool/'): continue
            body = z.read(i); path = f'{to}/{i.filename}'
            if sha(path) != hashlib.sha256(body).hexdigest(): write(path, body)
    box = f'{data}/busybox-arm'
    if sha(box) != BUSYBOX:
        with open(f'{to}/marvell_flash_tool/82_IMAGE', 'rb') as f: ramdisk = gzip.decompress(f.read())
        body = next((b for _, _, b, _ in tool(root, 'mkramdisk').records(ramdisk) if hashlib.sha256(b).hexdigest() == BUSYBOX), None)
        if body is None: raise ValueError('the helper program is not in Harman\'s flashing tool')
        write(box, body, 0o755)
    img = f'{root}/build/image/83_IMAGE'
    try:
        with open(img, 'rb') as f: good = [n for _, n, _ in tool(root, 'build-image').entries(f.read())[0]] == ['rootfs']
    except (OSError, ValueError, LookupError, ImportError, ArithmeticError, __import__('struct').error): good = False
    # made by today's tools/build-image.py? an older one may have made another system
    stamp, want = img + '.made-by', sha(f'{root}/tools/build-image.py')
    if good and (not os.path.exists(stamp) or open(stamp).read() != f'{want} {sha(img)}'): good = False
    if not good:
        os.makedirs(f'{root}/build', exist_ok=True)
        r = subprocess.run([sys.executable, f'{root}/tools/build-image.py', '-i', f'{root}/firmware/{STOCK}', '-o', img],
                           env=dict(os.environ, TMPDIR=f'{root}/build'), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if r.returncode: raise ValueError('the changed system could not be built: ' + r.stdout.strip()[-300:])
        write(stamp, f'{want} {sha(img)}'.encode())


def afterparty(ap):
    """What is missing of Afterparty, the software that goes on the speaker: a ready-made, signed package and its installer."""
    if not all(os.path.exists(f'{ap}/{f}') for f in ('install.sh', 'scripts/verify-release.py', 'docs/release-key.pub')):
        yield f'Afterparty, the software for the speaker. Get it with:\ngit clone {AFTERPARTY} "{ap}"'; return
    found = sorted(glob.glob(f'{ap}/dist/afterparty-*-invoke.tar.gz'))
    if len(found) > 1:
        yield f'One Afterparty package. There are {len(found)} in {ap}/dist: ' + ', '.join(map(os.path.basename, found)) + '. Keep only the newest.'; return
    if not found or not os.path.exists(found[0] + '.sig'):
        yield f'The Afterparty package (afterparty-...-invoke.tar.gz and the same name with .sig). Download both:\n{AFTERPARTY}/releases\nand put them in {ap}/dist/'; return
    with open(f'{ap}/docs/release-key.pub') as f: key = next((l.strip() for l in f if l.strip() and not l.startswith('#')), '')
    r = subprocess.run([sys.executable, '-I', f'{ap}/scripts/verify-release.py', key, found[0], found[0] + '.sig'],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode or r.stdout.split()[1:] != ['invoke']:
        yield f'A good Afterparty package. {os.path.basename(found[0])} is damaged or not genuine. Download it and its .sig again.'


def main():
    root, ap, data = sys.argv[1:4]
    pc, files = list(computer(root)), list(harman(root))
    lack = pc + files + ([] if '--flash-only' in sys.argv[4:] else list(afterparty(ap)))
    if not files and shutil.which('mksquashfs') and shutil.which('unsquashfs'):
        try: prepare(root, data)
        except (OSError, ValueError, zipfile.BadZipFile) as e: lack.append(f'Preparing the files failed: {e}')
    for i, l in enumerate(lack, 1): print(f'{i}. ' + l.replace('\n', '\n   '))
    sys.exit(1 if lack else 0)


if __name__ == '__main__': main()
