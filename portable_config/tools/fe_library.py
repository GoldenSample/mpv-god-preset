#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Music library scanner for the Free Envy music screen.

Walks the disks, keeps what is music and throws out what is not: system
sounds, messenger voice notes, game and program sound effects, speech
recordings, short clips. Nothing is uploaded anywhere, only file headers are
read. Pure standard library, so the Python that ships next to mpv is enough.

    python fe_library.py scan --out <folder> [--roots "D:/Music;E:/"] [--min-sec 60]
    python fe_library.py why <file>           explain why a file is in or out

Output: <folder>/library.json
    tracks   [{p path, t title, a artist, al album, y year, n track number, d seconds}]
    rejected {reason: count}, rejected_samples {reason: [a few paths]}
The scan is incremental: files that did not change are taken from the
previous library.json.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import struct
import sys
import time

MUSIC_EXT = {'.mp3', '.flac', '.m4a', '.ogg', '.opus', '.oga', '.wav', '.ape', '.wv', '.wma', '.aiff', '.aif', '.dsf', '.mpc', '.tta', '.tak'}

# Folders that never hold a music collection: the system, programs, developer
# trees, messengers (voice notes), game and program sound effects.
SKIP_DIRS = {
    'windows', 'program files', 'program files (x86)', 'programdata', 'appdata', '$recycle.bin', 'system volume information',
    'recovery', 'msocache', 'intel', 'amd', 'nvidia', 'drivers', 'perflogs',
    'node_modules', '.git', '.svn', '.hg', '.venv', 'venv', 'env', 'site-packages', '__pycache__', '.cache', 'cache', 'caches',
    'temp', 'tmp', 'steamapps', 'steam', 'epic games', 'riot games', 'gog galaxy', 'origin games', 'ubisoft game launcher',
    'recordings', 'voice recorder', 'sound recordings',
    'sfx', 'sounds', 'sound', 'soundeffects', 'sound effects', 'ringtones', 'notifications', 'alarms', 'ui', 'voice', 'voices', 'vo',
    'tts', 'speech', 'dialogue', 'dialog', 'streamingassets', 'locale', 'locales', 'lang',
}
# a file name that says "this is not a song" when there are no tags to say otherwise
SERVICE_NAME = re.compile(
    r'^(audio|aud|voice|vo|record(ing)?|rec|ptt|msg|message|tts|output|out|sample|test|temp|tmp|untitled|new recording|'
    r'запись|голос|аудио|диктофон|сообщение|звук|whatsapp|telegram|notification|alert|beep|click|ding|chime|ring|alarm)'
    r'([\W_\d]|$)', re.I)
MOSTLY_DIGITS = re.compile(r'^[\W_\d a-fA-F]{6,}$')

R_SHORT = 'short'              # shorter than the minimum length
R_LONG = 'too long'            # hours long: an audiobook or a recording, not an album track
R_SMALL = 'tiny file'
R_SPEECH = 'speech (mono, low rate)'
R_SERVICE = 'service name, no tags'
R_UNREADABLE = 'unreadable'
R_NOEVID = 'no tags, nothing says it is music'
R_DUP = 'duplicate'

# A folder with one of these in it is a software or media project, not a collection:
# whatever audio lies inside is work material (voice-overs, renders, game assets).
PROJECT_MARKERS = {'.git', '.svn', '.hg', 'package.json', 'pyproject.toml', 'requirements.txt', 'cargo.toml', 'cmakelists.txt',
                   'makefile', 'go.mod', 'pom.xml', 'build.gradle', 'claude.md', 'project.godot', '.gitignore'}
PROJECT_EXT = ('.sln', '.csproj', '.vcxproj', '.uproject', '.xcodeproj')
# A path that passes through one of these is where people keep music
MUSIC_DIRS = {'music', 'my music', 'музыка', 'моя музыка', 'mp3', 'flac', 'lossless', 'songs', 'песни', 'albums', 'album', 'альбом',
              'альбомы', 'ost', 'soundtrack', 'soundtracks', 'discography', 'дискография', 'vinyl', 'playlist', 'плейлист', 'hi-res'}
COVER_NAMES = {'cover', 'folder', 'front', 'albumart', 'album'}
ARTIST_TITLE = re.compile(r'^(?!\d+$)[^\W\d_][^\/]{1,60}?\s[-–—]\s\S.{1,}$')


# ---------- tags and stream parameters ----------
def _text(raw, enc):
    try:
        if enc == 1:
            s = raw.decode('utf-16', 'replace')
        elif enc == 2:
            s = raw.decode('utf-16-be', 'replace')
        elif enc == 3:
            s = raw.decode('utf-8', 'replace')
        else:
            # "latin-1" in old Russian collections is almost always Windows-1251
            if any(b > 0x7F for b in raw):
                try:
                    s = raw.decode('utf-8')
                except UnicodeDecodeError:
                    s = raw.decode('cp1251', 'replace')
            else:
                s = raw.decode('latin-1')
    except Exception:
        s = ''
    return s.replace('\x00', ' ').strip()


def _syncsafe(b):
    return (b[0] & 0x7F) << 21 | (b[1] & 0x7F) << 14 | (b[2] & 0x7F) << 7 | (b[3] & 0x7F)


ID3_MAP = {'TIT2': 't', 'TPE1': 'a', 'TALB': 'al', 'TRCK': 'n', 'TDRC': 'y', 'TYER': 'y', 'TPE2': 'aa',
           'TT2': 't', 'TP1': 'a', 'TAL': 'al', 'TRK': 'n', 'TYE': 'y', 'TP2': 'aa'}


def read_id3v2(f):
    """Returns (tags, size of the tag in bytes). The file is left right after the tag."""
    head = f.read(10)
    if len(head) < 10 or head[:3] != b'ID3':
        f.seek(0)
        return {}, 0
    ver = head[3]
    size = _syncsafe(head[6:10])
    end = 10 + size
    tags = {}
    pos = 10
    if head[5] & 0x40:                                   # extended header
        ext = f.read(4)
        if len(ext) == 4:
            n = _syncsafe(ext) if ver == 4 else struct.unpack('>I', ext)[0] + 4
            f.seek(10 + n)
            pos = 10 + n
    while pos + 10 <= end:
        f.seek(pos)
        if ver == 2:
            h = f.read(6)
            if len(h) < 6 or h[0] == 0:
                break
            fid, fsize, hl = h[:3].decode('latin-1'), int.from_bytes(h[3:6], 'big'), 6
        else:
            h = f.read(10)
            if len(h) < 10 or h[0] == 0:
                break
            fid = h[:4].decode('latin-1')
            fsize = _syncsafe(h[4:8]) if ver == 4 else struct.unpack('>I', h[4:8])[0]
            hl = 10
        if fsize <= 0 or pos + hl + fsize > end + 10:
            break
        key = ID3_MAP.get(fid)
        if key and fsize < 4096:
            data = f.read(fsize)
            if data:
                val = _text(data[1:], data[0])
                if val and key not in tags:
                    tags[key] = val
        pos += hl + fsize
    f.seek(end)
    return tags, end


MP3_BITRATES = {
    (1, 1): [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
    (1, 2): [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
    (1, 3): [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
    (2, 1): [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
    (2, 2): [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
    (2, 3): [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
}
MP3_RATES = {3: [44100, 48000, 32000], 2: [22050, 24000, 16000], 0: [11025, 12000, 8000]}


def read_mp3(path, size):
    info = {}
    with open(path, 'rb') as f:
        tags, tag_end = read_id3v2(f)
        info.update(tags)
        buf = f.read(65536)
        i = 0
        while i + 4 <= len(buf):
            if buf[i] == 0xFF and (buf[i + 1] & 0xE0) == 0xE0:
                b1, b2, b3 = buf[i + 1], buf[i + 2], buf[i + 3]
                ver_bits, layer_bits = (b1 >> 3) & 3, (b1 >> 1) & 3
                br_i, sr_i = (b2 >> 4) & 0xF, (b2 >> 2) & 3
                if ver_bits != 1 and layer_bits != 0 and br_i not in (0, 15) and sr_i != 3:
                    layer = 4 - layer_bits
                    mpeg1 = (ver_bits == 3)
                    br = MP3_BITRATES[(1 if mpeg1 else 2, layer)][br_i] * 1000
                    sr = MP3_RATES[ver_bits][sr_i]
                    mono = ((b3 >> 6) & 3) == 3
                    info['sr'], info['ch'], info['br'] = sr, (1 if mono else 2), br
                    spf = 384 if layer == 1 else (1152 if (layer == 2 or mpeg1) else 576)
                    side = (17 if mono else 32) if mpeg1 else (9 if mono else 17)
                    x = i + 4 + side
                    dur = None
                    if buf[x:x + 4] in (b'Xing', b'Info') and len(buf) >= x + 12:
                        flags = struct.unpack('>I', buf[x + 4:x + 8])[0]
                        if flags & 1:
                            frames = struct.unpack('>I', buf[x + 8:x + 12])[0]
                            dur = frames * spf / sr
                            if dur > 0 and (flags & 2) and len(buf) >= x + 16:
                                info['br'] = int(struct.unpack('>I', buf[x + 12:x + 16])[0] * 8 / dur)
                    if dur is None and br > 0:
                        dur = (size - tag_end - i) * 8 / br
                    info['d'] = dur
                    break
            i += 1
        if 't' not in info and size > 128:                 # ID3v1 at the very end
            f.seek(-128, 2)
            tail = f.read(128)
            if tail[:3] == b'TAG':
                for key, a, b in (('t', 3, 33), ('a', 33, 63), ('al', 63, 93), ('y', 93, 97)):
                    val = _text(tail[a:b].rstrip(b'\x00 '), 0)
                    if val:
                        info.setdefault(key, val)
    return info


VORBIS_MAP = {'TITLE': 't', 'ARTIST': 'a', 'ALBUM': 'al', 'DATE': 'y', 'YEAR': 'y', 'TRACKNUMBER': 'n', 'ALBUMARTIST': 'aa'}


def parse_vorbis_comments(data, info):
    try:
        vlen = struct.unpack('<I', data[:4])[0]
        pos = 4 + vlen
        count = struct.unpack('<I', data[pos:pos + 4])[0]
        pos += 4
        for _ in range(min(count, 200)):
            ln = struct.unpack('<I', data[pos:pos + 4])[0]
            pos += 4
            if ln < 4096:
                item = data[pos:pos + ln].decode('utf-8', 'replace')
                k, _, v = item.partition('=')
                key = VORBIS_MAP.get(k.upper())
                if key and v.strip():
                    info.setdefault(key, v.strip())
            pos += ln
    except Exception:
        pass


def read_flac(path, size):
    info = {}
    with open(path, 'rb') as f:
        _tags, _ = read_id3v2(f)
        if f.read(4) != b'fLaC':
            return info
        while True:
            h = f.read(4)
            if len(h) < 4:
                break
            last, btype, blen = h[0] & 0x80, h[0] & 0x7F, int.from_bytes(h[1:4], 'big')
            if btype == 0:
                d = f.read(blen)
                x = int.from_bytes(d[10:18], 'big')
                sr, ch, total = x >> 44, ((x >> 41) & 7) + 1, x & ((1 << 36) - 1)
                info['sr'], info['ch'] = sr, ch
                info['d'] = total / sr if sr else None
            elif btype == 4:
                parse_vorbis_comments(f.read(blen), info)
            else:
                f.seek(blen, 1)
            if last:
                break
    return info


def read_ogg(path, size):
    info = {}
    with open(path, 'rb') as f:
        head = f.read(131072)
        rate = None
        i = head.find(b'OpusHead')
        if i >= 0:
            info['ch'], rate = head[i + 9], 48000
            info['sr'] = struct.unpack('<I', head[i + 12:i + 16])[0] or 48000
            j = head.find(b'OpusTags')
            if j >= 0:
                parse_vorbis_comments(head[j + 8:], info)
        else:
            i = head.find(b'\x01vorbis')
            if i >= 0:
                info['ch'] = head[i + 11]
                rate = info['sr'] = struct.unpack('<I', head[i + 12:i + 16])[0]
                j = head.find(b'\x03vorbis')
                if j >= 0:
                    parse_vorbis_comments(head[j + 7:], info)
        if rate:
            f.seek(max(0, size - 65536))
            tail = f.read()
            k = tail.rfind(b'OggS')
            if k >= 0 and len(tail) >= k + 14:
                granule = struct.unpack('<q', tail[k + 6:k + 14])[0]
                if granule > 0:
                    info['d'] = granule / rate
    return info


def read_m4a(path, size):
    info = {}
    keys = {b'\xa9nam': 't', b'\xa9ART': 'a', b'\xa9alb': 'al', b'\xa9day': 'y', b'aART': 'aa', b'trkn': 'n'}

    def walk(f, start, end, depth):
        pos = start
        while pos + 8 <= end and depth < 8:
            f.seek(pos)
            h = f.read(8)
            if len(h) < 8:
                return
            sz, kind = struct.unpack('>I4s', h)
            hl = 8
            if sz == 1:
                sz = struct.unpack('>Q', f.read(8))[0]
                hl = 16
            elif sz == 0:
                sz = end - pos
            if sz < hl:
                return
            if kind in (b'moov', b'udta', b'ilst', b'trak', b'mdia'):
                walk(f, pos + hl, pos + sz, depth + 1)
            elif kind == b'meta':
                walk(f, pos + hl + 4, pos + sz, depth + 1)
            elif kind == b'mvhd':
                d = f.read(24)
                if d and d[0] == 0 and len(d) >= 20:
                    ts, du = struct.unpack('>II', d[12:20])
                    if ts:
                        info['d'] = du / ts
            elif kind in keys and sz < 8192:
                d = f.read(sz - hl)
                k = d.find(b'data')
                if k >= 0:
                    payload = d[k + 12:]
                    if kind == b'trkn':
                        if len(payload) >= 4:
                            info.setdefault('n', str(struct.unpack('>H', payload[2:4])[0]))
                    else:
                        val = payload.decode('utf-8', 'replace').strip()
                        if val:
                            info.setdefault(keys[kind], val)
            pos += sz

    with open(path, 'rb') as f:
        walk(f, 0, size, 0)
    info.setdefault('ch', 2)
    return info


def read_wav(path, size):
    info = {}
    with open(path, 'rb') as f:
        h = f.read(12)
        if h[:4] != b'RIFF' or h[8:12] != b'WAVE':
            return info
        byterate = None
        while True:
            c = f.read(8)
            if len(c) < 8:
                break
            cid, clen = c[:4], struct.unpack('<I', c[4:8])[0]
            if cid == b'fmt ':
                d = f.read(clen)
                info['ch'], info['sr'], byterate = struct.unpack('<HII', d[2:12])
            elif cid == b'data':
                if byterate:
                    info['d'] = min(clen, size) / byterate
                break
            else:
                f.seek(clen + (clen & 1), 1)
    return info


READERS = {'.mp3': read_mp3, '.flac': read_flac, '.ogg': read_ogg, '.opus': read_ogg, '.oga': read_ogg, '.m4a': read_m4a, '.wav': read_wav}


# ---------- the filter ----------
def judge(path, size, min_sec, max_sec):
    """Returns (track dict or None, reason for rejection or None)."""
    ext = os.path.splitext(path)[1].lower()
    name = os.path.splitext(os.path.basename(path))[0]
    if size < 200 * 1024:
        return None, R_SMALL
    reader = READERS.get(ext)
    info = {}
    if reader:
        try:
            info = reader(path, size)
        except Exception:
            return None, R_UNREADABLE
    d = info.get('d')
    if d is not None:
        if d < min_sec:
            return None, R_SHORT
        if d > max_sec:
            return None, R_LONG
    elif size < 1500 * 1024:
        return None, R_SHORT                                # length unknown and too small to be a song
    tagged = bool(info.get('t') and (info.get('a') or info.get('aa')))
    named = bool(ARTIST_TITLE.match(name))
    ch, sr, br = info.get('ch'), info.get('sr'), info.get('br')
    if not tagged:
        if ch == 1 and ((sr and sr <= 24000) or (br and br <= 72000) or ext in ('.ogg', '.opus', '.oga', '.wav', '.m4a')):
            return None, R_SPEECH
        if SERVICE_NAME.match(name) or MOSTLY_DIGITS.match(name):
            return None, R_SERVICE
        if sr and sr <= 16000:
            return None, R_SPEECH
    title, artist = info.get('t'), info.get('a') or info.get('aa')
    if not title:
        m = re.match(r'^(.+?)\s+[-\u2013\u2014]\s+(.+)$', name)
        if m and not artist and not m.group(1).isdigit():
            artist, title = m.group(1).strip(), m.group(2).strip()
        else:
            title = (m.group(2).strip() if m else name)
    year = re.search(r'\d{4}', info.get('y') or '')
    num = re.match(r'\d+', info.get('n') or '') or re.match(r'\d+', name)
    return {
        'p': path, 't': title, 'a': artist or '', 'al': info.get('al') or '',
        'y': year.group(0) if year else '', 'n': int(num.group(0)) if num else 0, 'd': round(d, 1) if d else 0,
        '_tag': 1 if tagged else 0, '_name': 1 if named else 0,
    }, None


def fixed_drives():
    if os.name != 'nt':
        home = os.path.expanduser('~')
        return [p for p in (os.path.join(home, 'Music'),) if os.path.isdir(p)]
    import ctypes
    out = []
    mask = ctypes.windll.kernel32.GetLogicalDrives()
    for i in range(26):
        if not mask & (1 << i):
            continue
        root = '%s:\\' % chr(65 + i)
        if ctypes.windll.kernel32.GetDriveTypeW(root) != 3:          # fixed disks only
            continue
        label = ctypes.create_unicode_buffer(261)
        fs = ctypes.create_unicode_buffer(261)
        ctypes.windll.kernel32.GetVolumeInformationW(root, label, 261, None, None, None, fs, 261)
        if 'google drive' in label.value.lower() or 'onedrive' in label.value.lower():
            continue                                                  # cloud mounts: every read is a download
        out.append(root)
    return out


def scan(roots, out_dir, min_sec, max_sec, verbose=False):
    os.makedirs(out_dir, exist_ok=True)
    lib_path = os.path.join(out_dir, 'library.json')
    prog_path = os.path.join(out_dir, 'scan_progress.json')
    old = {}
    try:
        with open(lib_path, encoding='utf-8') as fh:
            prev = json.load(fh)
        for tr in prev.get('tracks', []):
            old[tr['p']] = tr
    except Exception:
        prev = {}
    tracks, rejected, samples = [], {}, {}
    stats = {'dirs': 0, 'files': 0, 'music': 0, 'state': 'scanning', 'started': time.time()}
    last_write = 0.0

    def progress(force=False):
        nonlocal last_write
        now = time.time()
        if force or now - last_write > 1.0:
            last_write = now
            stats['music'] = len(tracks)
            tmp = prog_path + '.tmp'
            with open(tmp, 'w', encoding='utf-8') as fh:
                json.dump(stats, fh)
            os.replace(tmp, prog_path)

    def reject(path, reason):
        rejected[reason] = rejected.get(reason, 0) + 1
        s = samples.setdefault(reason, [])
        if len(s) < 25:
            s.append(path)

    stack = [os.path.abspath(r) for r in roots]
    out_abs = os.path.abspath(out_dir).lower()
    seen = set()
    while stack:
        d = stack.pop()
        stats['dirs'] += 1
        try:
            entries = list(os.scandir(d))
        except OSError:
            continue
        names = {e.name.lower() for e in entries}
        if (names & PROJECT_MARKERS or any(n.endswith(PROJECT_EXT) for n in names)) and os.path.abspath(d) not in [os.path.abspath(r) for r in roots]:
            stats['projects'] = stats.get('projects', 0) + 1
            continue                                        # a project tree: skip it whole
        in_music_dir = any(part in MUSIC_DIRS for part in os.path.abspath(d).lower().replace('/', os.sep).split(os.sep))
        has_cover = any(os.path.splitext(n)[0] in COVER_NAMES and os.path.splitext(n)[1] in ('.jpg', '.jpeg', '.png', '.webp') for n in names)
        found = []
        for e in entries:
            try:
                if e.is_symlink():
                    continue
                if e.is_dir(follow_symlinks=False):
                    low = e.name.lower()
                    if low in SKIP_DIRS or low.startswith('.') or low.startswith('$'):
                        continue
                    if os.name == 'nt':
                        attrs = e.stat(follow_symlinks=False).st_file_attributes
                        if attrs & 0x406:                    # hidden, system or a junction
                            continue
                    if os.path.abspath(e.path).lower() == out_abs:
                        continue
                    stack.append(e.path)
                    continue
                ext = os.path.splitext(e.name)[1].lower()
                if ext not in MUSIC_EXT:
                    continue
                stats['files'] += 1
                st = e.stat()
                key = e.path
                prev_tr = old.get(key)
                if prev_tr and prev_tr.get('_m') == int(st.st_mtime) and prev_tr.get('_s') == st.st_size and '_tag' in prev_tr:
                    found.append(prev_tr)
                    continue
                tr, reason = judge(e.path, st.st_size, min_sec, max_sec)
                if tr:
                    tr['_m'], tr['_s'] = int(st.st_mtime), st.st_size
                    found.append(tr)
                else:
                    reject(e.path, reason)
            except OSError:
                continue
        # A file without tags needs something else that says "music": an "Artist - Title" name,
        # a music folder somewhere above it, a cover next to it, or tagged tracks beside it.
        tagged_here = sum(1 for t in found if t['_tag'])
        for tr in found:
            if not (tr['_tag'] or tr['_name'] or in_music_dir or has_cover or tagged_here >= 2):
                reject(tr['p'], R_NOEVID)
                continue
            dup = (tr['_s'], tr['d'], tr['t'].lower())
            if dup in seen:
                reject(tr['p'], R_DUP)
                continue
            seen.add(dup)
            tracks.append(tr)
        progress()
    tracks.sort(key=lambda t: (t['a'].lower(), t['al'].lower(), t['n'], t['t'].lower()))
    stats['state'] = 'done'
    stats['seconds'] = round(time.time() - stats['started'], 1)
    result = {'version': 1, 'scanned': time.strftime('%Y-%m-%dT%H:%M:%S'), 'roots': roots, 'min_sec': min_sec,
              'tracks': tracks, 'rejected': rejected, 'rejected_samples': samples,
              'stats': {'dirs': stats['dirs'], 'files': stats['files'], 'seconds': stats['seconds']}}
    tmp = lib_path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as fh:
        json.dump(result, fh, ensure_ascii=False)
    os.replace(tmp, lib_path)
    progress(force=True)
    if verbose:
        print('music %d, rejected %d, audio files seen %d, folders %d, %.1f s' % (
            len(tracks), sum(rejected.values()), stats['files'], stats['dirs'], stats['seconds']))
        for k, v in sorted(rejected.items(), key=lambda kv: -kv[1]):
            print('  %-28s %d' % (k, v))
    return result


def main():
    try:
        sys.stdout.reconfigure(encoding='utf-8')
    except Exception:
        pass
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    s = sub.add_parser('scan')
    s.add_argument('--out', required=True)
    s.add_argument('--roots', default='')
    s.add_argument('--min-sec', type=float, default=60)
    s.add_argument('--max-sec', type=float, default=6 * 3600)
    s.add_argument('--quiet', action='store_true')
    w = sub.add_parser('why')
    w.add_argument('file')
    w.add_argument('--min-sec', type=float, default=60)
    a = ap.parse_args()
    if a.cmd == 'scan':
        roots = [r for r in a.roots.split(';') if r.strip()] or fixed_drives()
        scan(roots, a.out, a.min_sec, a.max_sec, verbose=not a.quiet)
    else:
        tr, reason = judge(a.file, os.path.getsize(a.file), a.min_sec, 6 * 3600)
        print(json.dumps(tr, ensure_ascii=False) if tr else 'rejected: ' + reason)
    return 0


if __name__ == '__main__':
    sys.exit(main())
