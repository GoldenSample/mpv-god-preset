"""Build the light Free Envy package: a ready-to-run folder, a .7z and a self-extracting .exe.

    python setup/build_bundle.py --mpv C:\\Apps\\mpv --out C:\\somewhere\\dist [--sevenzip "C:\\Program Files\\7-Zip"]

What goes in:
  * mpv.exe / mpv.com and what they need, from the --mpv folder (a shinchiro build);
  * a minimal embedded Python from the same folder (the music library scanner runs on it);
  * scripts, shaders, fonts, art and tools from portable_config of this repository,
    WITHOUT what belongs to one machine or needs the neural stack:
    gpu-clock-lock.lua (graphics card clocks, needs admin), the .vpy graphs;
  * the universal mpv.conf and input.conf from bundle/;
  * Setup.cmd, Uninstall.cmd, setup/setup.ps1 and the two READMEs from bundle/.

The neural stack (VapourSynth, TensorRT, the models) is several gigabytes and is not part of
this package: the neural keys answer with a plain sentence instead.

Standard library only. 7-Zip (7z.exe and 7z.sfx) builds the archives.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
NAME = 'Free Envy'

# from the mpv folder: the player itself
MPV_FILES = ['mpv.exe', 'mpv.com', 'd3dcompiler_43.dll']
MPV_DIRS = ['mpv', 'installer']                       # fonts.conf; the icon and upstream's own scripts
# from the mpv folder: just enough Python for tools/fe_library.py (pure standard library)
PY_FILES = ['python.exe', 'python3.dll', 'vcruntime140.dll', 'vcruntime140_1.dll']
PY_GLOBS = ('python3', )                              # python314.dll, python314.zip
PY_LICENSE = 'LICENSE.txt'

CONFIG_FILES = [                                       # repository portable_config -> package portable_config
    'scripts/music.lua', 'scripts/gui.lua', 'scripts/console.lua', 'scripts/smart-modes.lua',
    'scripts/nls.lua', 'scripts/help.lua', 'lib/fe_common.lua',
    'shaders/aero-stage.glsl', 'shaders/nls-scope.glsl', 'shaders/nls-superview.glsl',
    'art/no-cover.png', 'tools/fe_library.py',
]
CONFIG_DIRS = ['fonts', 'licenses']
BUNDLE_CONFIG = ['mpv.conf', 'input.conf']             # bundle/ -> package portable_config
BUNDLE_ROOT = ['Setup.cmd', 'Uninstall.cmd', 'README.txt', 'README.ru.txt']
BUNDLE_SETUP = ['setup.ps1']                           # bundle/setup -> package setup

SCRIPT_OPTS = {
    'music.conf': 'lang=auto\n',
    'gui.conf': 'lang=auto\npanel=no\n',
    'help.conf': 'lang=auto\n',
    'smart-modes.conf': 'lang=auto\n',
}


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def copy(src, dst):
    if not os.path.exists(src):
        sys.exit('missing: ' + src)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)


def build(mpv, out, sevenzip):
    root = os.path.join(out, NAME)
    if os.path.exists(root):
        shutil.rmtree(root)
    os.makedirs(root)
    cfg = os.path.join(root, 'portable_config')

    for f in MPV_FILES:
        copy(os.path.join(mpv, f), os.path.join(root, f))
    for d in MPV_DIRS:
        if os.path.isdir(os.path.join(mpv, d)):
            shutil.copytree(os.path.join(mpv, d), os.path.join(root, d))

    for f in PY_FILES:
        copy(os.path.join(mpv, f), os.path.join(root, f))
    versioned = [f for f in os.listdir(mpv) if f.lower().startswith(PY_GLOBS) and f.lower().endswith(('.dll', '.zip'))
                 and f.lower() != 'python3.dll']
    if not versioned:
        sys.exit('no pythonXY.dll / pythonXY.zip in ' + mpv)
    for f in versioned:
        copy(os.path.join(mpv, f), os.path.join(root, f))
    # the ._pth file pins the embedded Python to its own zip: nothing from the user's Python leaks in
    stem = [f for f in versioned if f.lower().endswith('.zip')][0][:-4]
    with open(os.path.join(root, stem + '._pth'), 'w', encoding='ascii', newline='\n') as f:
        f.write(stem + '.zip\n.\n')
    if os.path.exists(os.path.join(mpv, PY_LICENSE)):
        copy(os.path.join(mpv, PY_LICENSE), os.path.join(root, 'licenses', 'PYTHON-LICENSE.txt'))

    src_cfg = os.path.join(REPO, 'portable_config')
    for f in CONFIG_FILES:
        copy(os.path.join(src_cfg, f), os.path.join(cfg, f))
    for d in CONFIG_DIRS:
        shutil.copytree(os.path.join(src_cfg, d), os.path.join(cfg, d))
    for f in BUNDLE_CONFIG:
        copy(os.path.join(REPO, 'bundle', f), os.path.join(cfg, f))
    os.makedirs(os.path.join(cfg, 'script-opts'), exist_ok=True)
    for name, text in SCRIPT_OPTS.items():
        with open(os.path.join(cfg, 'script-opts', name), 'w', encoding='utf-8', newline='\n') as f:
            f.write(text)
    for f in BUNDLE_ROOT:
        copy(os.path.join(REPO, 'bundle', f), os.path.join(root, f))
    for f in BUNDLE_SETUP:
        copy(os.path.join(REPO, 'bundle', 'setup', f), os.path.join(root, 'setup', f))
    copy(os.path.join(REPO, 'LICENSE'), os.path.join(root, 'licenses', 'FREE-ENVY-CONFIG-LICENSE.txt'))

    files = sum(len(fs) for _, _, fs in os.walk(root))
    size = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(root) for f in fs)
    print('folder: %s  files %d  %.1f MB' % (root, files, size / 1e6))

    z = os.path.join(sevenzip, '7z.exe')
    sfx = os.path.join(sevenzip, '7z.sfx')
    if not (os.path.exists(z) and os.path.exists(sfx)):
        sys.exit('7z.exe and 7z.sfx are needed in ' + sevenzip)
    arc = os.path.join(out, 'free-envy.7z')
    exe = os.path.join(out, 'free-envy-setup.exe')
    for p in (arc, exe):
        if os.path.exists(p):
            os.remove(p)
    # the folder itself is the top entry of the archive: unpacking anywhere gives one "Free Envy" folder
    subprocess.run([z, 'a', '-t7z', '-mx=9', '-m0=lzma2', '-md=64m', '-ms=on', '-bso0', '-bsp0', arc, NAME],
                   cwd=out, check=True)
    with open(exe, 'wb') as o:
        for part in (sfx, arc):
            with open(part, 'rb') as i:
                shutil.copyfileobj(i, o)
    sums = os.path.join(out, 'SHA256SUMS.txt')
    with open(sums, 'w', encoding='ascii', newline='\n') as f:
        for p in (exe, arc):
            f.write('%s  %s\n' % (sha256(p), os.path.basename(p)))
            print('%s  %.1f MB' % (os.path.basename(p), os.path.getsize(p) / 1e6))
    print('done:', out)


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--mpv', required=True, help='folder with mpv.exe and an embedded Python (a shinchiro build)')
    ap.add_argument('--out', required=True, help='where to put the package')
    ap.add_argument('--sevenzip', default=r'C:\Program Files\7-Zip')
    a = ap.parse_args()
    build(os.path.abspath(a.mpv), os.path.abspath(a.out), a.sevenzip)
