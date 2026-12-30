#!/usr/bin/env python3
"""cap.py's captures into the site's pictures: AVIF at full color (4:4:4), one file for each, no smaller copies.

encode.py <captures dir> <site dir> <day|night> <step>        step: sb, pg, settings, shots

The sidebars were captured with the interface at 150%, so they have three pixels to a point. All of it grows with it but
the window's own parts: the traffic lights, the name's distance from them and the window's corners. Those are put where
they are at 100%. The lights are painted as an active window's: a window that isn't in front has them gray.
Where Settings' sections and the Downloads panel are goes into `states.json`: the day first, then the night.
Needs pillow and numpy.
"""
import hashlib, json, os, sys
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from PIL import Image, ImageDraw

SRC, SITE, LOOK, STEP = sys.argv[1:5]
NIGHT = LOOK == 'night'
UI = os.path.join(SITE, 'ui', 'night') if NIGHT else os.path.join(SITE, 'ui')
S = json.load(open(os.path.join(SITE, 'ui', 'states.json')))
SPACES = [s['name'] for s in S['meta']['spaces']]
SB, W, H = (int(v) for v in (S['meta']['sidebar'], *S['meta']['window']))
LIGHTS = ((25, '#FF5F57', '#E0443E'), (48, '#FEBC2E', '#DEA123'), (71, '#28C840', '#1AAB29'))
LIGHTS_Y, LIGHTS_R = 26, 6.75
SHIFT = 20          # What the name stands closer to the lights by, at 150%
PANES = ['general', 'downloads', 'appearance', 'tabs', 'spaces', 'profiles', 'search', 'mini', 'translation', 'ai',
         'passwords', 'privacy', 'extensions', 'shortcuts', 'automation', 'developer']
LABELS = {'mini': 'Kavoom Mini', 'ai': 'AI Features'}
ENDS = {'shortcuts': 1086, 'developer': 1306}     # Longer than the window can be: they end with a group, in points

def open_(name): return Image.open(os.path.join(SRC, name + '.png'))

def save(im, name, quality):
    path = os.path.join(SITE, name) if name.startswith('shots/') else os.path.join(UI, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im.save(path + '.avif', format='AVIF', quality=quality, subsampling='4:4:4', speed=5)
    return os.path.getsize(path + '.avif')

def lights(im, k):
    """An active window's traffic lights over what's there, smooth at any size."""
    n = 8
    box = (int(14 * k), int((LIGHTS_Y - 9) * k), int(82 * k), int((LIGHTS_Y + 9) * k))
    big = im.crop(box).resize(((box[2] - box[0]) * n, (box[3] - box[1]) * n), Image.NEAREST)
    d = ImageDraw.Draw(big)
    for x, fill, line in LIGHTS:
        cx, cy, r = (x * k - box[0]) * n, (LIGHTS_Y * k - box[1]) * n, LIGHTS_R * k * n
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=line)
        r -= 0.5 * k * n
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=fill)
    im.paste(big.resize((box[2] - box[0], box[3] - box[1]), Image.BOX), box[:2])

def corners():
    """How much of each pixel the window covers at its left corners, at three to a point, from a capture at 100%."""
    a = open_(f'cmd-{SPACES[0]}').getchannel('A').crop((0, 0, SB * 2, H * 2))
    return a.resize((SB * 3, H * 3), Image.BICUBIC)

def top_row(a, k=3):
    """The top row as at 100%: the ground where the lights were, and the name further from them."""
    ground = a[int(44 * k):int(46 * k), :, :3].mean(0)
    y0, y1 = int(12 * k), int(41 * k)
    name = a[y0:y1, int(61 * k):int((195 - SHIFT) * k), :3].copy()
    a[y0:y1, int(14 * k):int(195 * k), :3] = ground[int(14 * k):int(195 * k)]
    a[y0:y1, int((61 + SHIFT) * k):int(195 * k), :3] = name
    return a

def sidebar(name):
    a = np.asarray(open_('sb-' + name).convert('RGBA')).copy()
    a = top_row(a)
    # Under the window's round corners the ground goes on; the corners are cut again as they are at 100%.
    ground = a[2070:2130, :, :3].mean(0).round()
    for rows in (slice(0, 36), slice(H * 3 - 60, H * 3)):
        part = a[rows]; hole = part[:, :, 3] < 255
        hole[:, 60:] = False
        part[hole] = 255
        part[:, :, :3][hole] = np.broadcast_to(ground, part[:, :, :3].shape)[hole]
    im = Image.fromarray(a)
    im = im.convert('RGB'); lights(im, 3); im = im.convert('RGBA'); im.putalpha(corners())
    return 'sb/' + name, save(im, 'sb/' + name, 78)

def page(name):
    return 'pg/' + name, save(open_('pg-' + name).convert('RGBA'), 'pg/' + name, 70)

BAR = (320, 182, 640)   # The command bar's place and width; its height is its rows'
DOWNLOADS = (248, 8, 300, 258)

def bar(space):
    x, y, w, h = S['cmd'][space]['r']
    im = open_('cmd-' + space).convert('RGB').crop((int(x * 2), int(y * 2), int((x + w) * 2), int((y + h) * 2)))
    return 'cmd/' + space, save(im, 'cmd/' + space, 74)

def downloads(space):
    x, y, w, h = DOWNLOADS
    im = open_('dl-' + space).convert('RGB').crop((x * 2, y * 2, (x + w) * 2, (y + h) * 2))
    return 'dl/' + space, save(im, 'dl/' + space, 76)

def lift(a, ground):
    """What lies on a flat ground, off it: as little opacity as each pixel needs (spaces.js does the same)."""
    d = a[:, :, :3].astype(float) - ground
    need = np.where(d > 0, d / np.maximum(255 - ground, 1), -d / np.maximum(ground, 1)).max(2)
    alpha = np.where(np.abs(d).max(2) < 0.75, 0, np.ceil(need * 255) / 255).clip(0, 1)
    rgb = np.where(alpha[..., None] > 0, (a[:, :, :3] - (1 - alpha[..., None]) * ground) / np.maximum(alpha[..., None], 1e-6), 0).clip(0, 255)
    # Where there's nothing, the color of what's there: a pixel's color bleeds into the next one's in compression.
    ink = rgb[alpha > 0.5].mean(0) if (alpha > 0.5).any() else np.zeros(3)
    rgb[alpha == 0] = ink
    return np.dstack([rgb, alpha * 255]).round().astype(np.uint8)

def column(space):
    """Settings' column in the sidebar: its ground with the top row, its sections, and all of them as if chosen."""
    shots = {p: np.asarray(open_(f'set-column-{space}-{p}').convert('RGB')).astype(float) for p in PANES}
    k, first, second = 3, shots['general'], shots['downloads']
    ground = first[880 * k:920 * k].mean(0)
    rows = {}
    for p in PANES:
        other = second if p == 'general' else first
        away = np.abs(shots[p] - other).max(2) > 2
        ys = np.where(away[:, 30 * k:200 * k].mean(1) > 0.5)[0]
        # Its own card is where it's chosen; the other's is where that one was: the first or the second row.
        if p not in ('general', 'downloads'): ys = ys[ys > 130 * k]
        elif p == 'general': ys = ys[ys < 111 * k]
        else: ys = ys[ys > 111 * k]
        rows[p] = (int(round(ys.min() / k)), int(round((ys.max() + 1) / k)))
    foot = rows['developer'][1] + 14
    none, chosen = first.copy(), np.broadcast_to(ground, first.shape).copy()
    for p, (y0, y1) in rows.items():
        part = slice((y0 - 3) * k, (y1 + 4) * k)
        chosen[part] = shots[p][part]
        if p == 'general': none[part] = second[part]
    size = save(Image.fromarray(lift(none[44 * k:foot * k], ground)), f'set/{space}-rows', 78)
    size += save(Image.fromarray(lift(chosen[44 * k:foot * k], ground)), f'set/{space}-chosen', 78)
    plate = np.broadcast_to(ground, (H * k, SB * k, 3)).copy()
    plate[:44 * k] = top_row(first[:47 * k].copy())[:44 * k]
    im = Image.fromarray(plate.round().astype(np.uint8))
    hole = np.asarray(open_(f'set-column-{space}-general').getchannel('A'))[:60] < 255
    b = np.asarray(im).copy(); b[:60][hole] = np.broadcast_to(ground.round(), b[:60].shape)[hole]; im = Image.fromarray(b)
    lights(im, k); im = im.convert('RGBA'); im.putalpha(corners())
    size += save(im, f'set/{space}-plate', 80)
    return space, size, {'top': 44, 'foot': foot, 'rows': rows}

def pane(space, p):
    """A section's page, without the card's own edge and corners: they stay as it scrolls."""
    a = np.asarray(open_(f'set-page-{space}-{p}').convert('RGB')).copy()
    ground = a[60, 60].copy()
    inner = a[12:-12, 4:-13]
    busy = np.where((np.abs(inner.astype(int) - ground).max(2) > 3)[30:-30].any(1))[0]
    end = int(busy.max() + 42 + 80) // 2 if len(busy) else H     # In points, with room under the last row
    cut = end * 2 >= a.shape[0] - 24
    end = ENDS.get(p, H if end <= H else min(end, a.shape[0] // 2 - 6))
    a[:30, :] = ground; a[:, :6] = ground; a[:, -14:] = ground; a[a.shape[0] - 12:] = ground
    a[:44, :44] = ground; a[:44, -44:] = ground
    return end, cut and p not in ENDS, a[:end * 2]
def look(args):
    end, cut, a = pane(*args)
    return *args, end, cut, hashlib.sha256(a.tobytes()).hexdigest()
def keep(args):
    space, p, name = args
    return name, save(Image.fromarray(pane(space, p)[2]), name, 72)

if __name__ == '__main__':
    with ProcessPoolExecutor(6) as run:
        done = []
        if STEP == 'sb': done = list(run.map(sidebar, sorted({s['sb'][3:] for s in S['states'].values()})))
        elif STEP == 'pg':
            done = list(run.map(page, sorted({p[3:] for p in S['pages'].values()})))
            done += list(run.map(bar, SPACES)) + list(run.map(downloads, SPACES))
            S['downloads'] = {s: {'f': f'dl/{s}', 'r': list(DOWNLOADS)} for s in SPACES}
        elif STEP == 'settings':
            places = {}
            for space, size, where in run.map(column, SPACES):
                done.append((space, size)); places[space] = where
            assert len({json.dumps(p) for p in places.values()}) == 1, places
            # A section that looks the same in every space is one picture.
            kept, names, tall, wanted = {}, {s: {} for s in SPACES}, {}, []
            for space, p, end, cut, key in run.map(look, [(s, p) for p in PANES for s in SPACES]):
                if cut: print('goes on below the capture, give it an end:', space, p)
                if (p, key) not in kept:
                    kept[p, key] = f'set/{p}' if not any(k[0] == p for k in kept) else f'set/{p}-{space}'
                    wanted.append((space, p, kept[p, key]))
                names[space][p] = kept[p, key]; tall[p] = max(tall.get(p, 0), end)
            done += list(run.map(keep, wanted))
            where = places[SPACES[0]]
            was = S.get('settings', {})
            new = {'top': 44, 'foot': where['foot'], 'head': 102, 'pages': names, 'tall': {**was.get('tall', {}), 'night' if NIGHT else 'day': tall},
                   'rows': [{'id': k, 'l': LABELS.get(k, k.capitalize()), 'r': [6, a, 228, b - a]} for k, (a, b) in where['rows'].items()]}
            if NIGHT: assert (new['rows'], new['pages']) == (was['rows'], was['pages']), 'the night is not laid out as the day: encode the day first'
            S['settings'] = new
        elif STEP == 'shots':
            for name in ('personal', 'split', 'command-bar'):
                im = open_('shot-' + name).convert('RGBA')
                flat = im.convert('RGB'); lights(flat, 2); flat = flat.convert('RGBA'); flat.putalpha(im.getchannel('A'))
                out = f"shots/{name}{'-night' if NIGHT else ''}"
                done += [(out, save(flat.resize((W, H), Image.LANCZOS), out, 72)), (out + '@2x', save(flat, out + '@2x', 68))]
    if STEP in ('pg', 'settings'): json.dump(S, open(os.path.join(SITE, 'ui', 'states.json'), 'w'), ensure_ascii=False, separators=(',', ':'))
    total = sum(d[1] for d in done)
    print(LOOK, STEP, len(done), 'pictures', round(total / 1024), 'KB, each', round(total / 1024 / max(len(done), 1), 1))
