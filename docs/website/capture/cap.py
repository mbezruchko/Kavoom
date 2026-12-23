#!/usr/bin/env python3
"""Walks every interface state of the site test copy of Kavoom and saves the sidebar and page of each as WebP.

Run with: uv run --no-project --with pillow python cap.py
"""
import json, os, subprocess, sys, time
from PIL import Image, ImageChops

D = '/Users/mbezruchko/.claude/jobs/c920299c/tmp'
SITE = '/Users/mbezruchko/Programming/Github/Personal/kavoom/.claude/worktrees/website/site'
CTL = f'{D}/ctl'
RAW = f'{D}/cap'
NIGHT = bool(os.environ.get('NIGHT'))   # the same walk in the dark, under the same names in ui/night
OUT = f'{SITE}/ui/night' if NIGHT else f'{SITE}/ui'
LOG = open(f'{D}/cap.log', 'a')
X0 = 480            # the page card starts at 240 pt: 480 px at 2x
W, H = 2560, 1600
QUERY = {'Personal': 'lisbon', 'Work': 'css', 'Studio': 'type', 'Reading': 'pride'}
SPACES = [('Personal', 355), ('Work', 240), ('Studio', 140), ('Reading', 80)]

for sub in ('sb', 'pg', 'cmd'):
    os.makedirs(f'{OUT}/{sub}', exist_ok=True)
os.makedirs(RAW, exist_ok=True)

def log(*a):
    s = ' '.join(str(x) for x in a)
    print(s, flush=True)
    LOG.write(s + '\n'); LOG.flush()

def ctl(*a):
    subprocess.run([CTL, *map(str, a)], check=False)

def wait_file(p, t=10.0, stable=True):
    end = time.time() + t
    last = -1
    while time.time() < end:
        if os.path.exists(p):
            n = os.path.getsize(p)
            if n > 0 and (not stable or n == last):
                return True
            last = n
        time.sleep(0.25)
    return os.path.exists(p)

def layout():
    p = f'{RAW}/layout.json'
    if os.path.exists(p): os.remove(p)
    ctl('layout', p)
    wait_file(p, 6, stable=False)
    time.sleep(0.15)
    return json.load(open(p))

def full_layout(expected):
    """The layout once every row is there: folded rows are laid out a moment after the folder opens."""
    L = []
    for _ in range(14):
        L = layout()
        if len([x for x in L if x['name'].startswith(('pin:', 'tab:'))]) == expected: return L
        ctl('age', 0, 0)   # refreshes the list's rows, which a reopened folder's last rows wait for
        time.sleep(0.8)
    log('!! rows never all there')
    return L

def shot(path):
    if os.path.exists(path): os.remove(path)
    ctl('capture', path)
    ok = wait_file(path, 10)
    if not ok: log('!! capture failed', path)
    return ok

def release():
    """A click leaves the keyboard ring on the control; opening and closing the command bar hands focus back to the page."""
    ctl('commandbar'); time.sleep(0.8)
    ctl('dismissbar'); time.sleep(0.9)

def click(r):
    ctl('sendclick', r['x'] + r['w'] / 2, r['y'] + r['h'] / 2)
    time.sleep(0.3)

def find(L, name):
    for r in L:
        if r['name'] == name: return r
    return None

# How many pages each folder and group holds: shut, one of them can still show, if it's the one in front.
KIDS = {('folder', 'Day trips'): 3, ('folder', 'Docs'): 2, ('group', 'Color'): 2, ('group', 'Type'): 3, ('folder', 'Books'): 3}

def is_open(L, kind, name):
    a = find(L, f'area:{kind}:{name}')
    if not a: return False
    inside = [r for r in L if r['name'].startswith(('pin:', 'tab:')) and a['y'] + 30 <= r['y'] < a['y'] + a['h']]
    return len(inside) >= KIDS.get((kind, name), 2)

def containers(L):
    cs = [r for r in L if r['name'].startswith(('folder:', 'group:'))]
    cs.sort(key=lambda r: r['y'])
    return [(r['name'].split(':', 1)[0], r['name'].split(':', 1)[1]) for r in cs]

def set_flags(cons, flags):
    """Opens or shuts each folder and group as the flags say, by the app's own toggles (a click leaves a ring behind)."""
    for j, (kind, name) in enumerate(cons):
        want = flags[j] == '1'
        L = layout()
        if is_open(L, kind, name) != want:
            if kind == 'folder':
                ctl('togglefolder', name)
            else:
                ctl('groupfold', len([1 for k, _ in cons[:j] if k == 'group']))
            time.sleep(1.8)

def gray(n):
    mask = (1 << n) - 1
    out = []
    for i in range(1 << n):
        v = (~(i ^ (i >> 1))) & mask
        out.append(format(v, f'0{n}b') if n else '')
    return out

def paint_lights(img):
    from PIL import ImageDraw
    d = ImageDraw.Draw(img)
    for cx, fill, line in ((50, '#FF5F57', '#E0443E'), (96, '#FEBC2E', '#DEA123'), (142, '#28C840', '#1AAB29')):
        d.ellipse([cx - 13, 52 - 13, cx + 13, 52 + 13], fill=fill, outline=line, width=2)

def save_webp(img, path, quality):
    img.save(path + '.tmp.png')
    subprocess.run(['cwebp', '-quiet', '-q', str(quality), '-m', '4', path + '.tmp.png', '-o', path + '@2x.webp'], check=True)
    subprocess.run(['cwebp', '-quiet', '-q', str(quality), '-m', '4', '-resize', str(img.width // 2), str(img.height // 2),
                    path + '.tmp.png', '-o', path + '.webp'], check=True)
    os.remove(path + '.tmp.png')

BAR = (640, 1920)   # the command bar is 640 pt wide, in the middle of the window
BAR_TOP = 364       # and 182 pt down it
BAR_FIELD, BAR_ROW = 128, 80   # its field with the room round the rows, and each row, at 2x

def bar_box(base, withbar):
    """Where the command bar is: as many rows of results as changed over most of its width. Pages move by themselves
    (Wikipedia's pulsing dot), so the box round every changed pixel isn't it; its shadow isn't either."""
    diff = ImageChops.difference(base, withbar).convert('L').crop((BAR[0] + 40, 0, BAR[1] - 40, H)).point(lambda v: 255 if v > 5 else 0)
    share = diff.resize((1, H), Image.BOX)
    changed = [y for y in range(BAR_TOP, H) if share.getpixel((0, y)) > 150]
    if not changed: return None
    rows = round((changed[-1] + 1 - BAR_TOP - BAR_FIELD) / BAR_ROW)
    return (BAR[0], BAR_TOP, BAR[1], BAR_TOP + BAR_FIELD + BAR_ROW * rows)

def label_of(name):
    s = name.split(':', 1)[1]
    return s

def rect(r):
    return [round(r['x'] * 2) / 2, round(r['y'] * 2) / 2, round(r['w'] * 2) / 2, round(r['h'] * 2) / 2]

states = {}
pages = {}
meta = {'window': [1280, 800], 'sidebar': X0 / 2, 'spaces': []}
cmds = {}

only = sys.argv[1:]  # optional space names to (re)do; the others stay as the last full run left them
if only and os.path.exists(f'{OUT}/states.json'):
    old = json.load(open(f'{OUT}/states.json'))
    keep = lambda k: k.split('|')[0] not in only
    states.update({k: v for k, v in old['states'].items() if keep(k)})
    pages.update({k: v for k, v in old['pages'].items() if keep(k)})
    cmds.update({k: v for k, v in old['cmd'].items() if k not in only})
    meta['spaces'] = [s for s in old['meta']['spaces'] if s['name'] not in only]

ctl('appearance', 'dark' if NIGHT else 'light'); ctl('darkpages', 'always' if NIGHT else 'off'); ctl('resize', 1280, 800); time.sleep(2)
for si, (sname, hue) in enumerate(SPACES):
    if only and sname not in only: continue
    log('== space', sname)
    ctl('gospace', si); time.sleep(3)
    L = layout()
    cons = containers(L)
    set_flags(cons, '1' * len(cons))
    L = layout()
    # Wake every tab once: after a launch they sleep, and a sleeping row is drawn faded.
    for r in sorted([r for r in L if r['name'].startswith(('pin:', 'tab:'))], key=lambda r: r['y']):
        click(r); time.sleep(3.0)
    release()
    L = layout()
    rows = [r for r in L if r['name'].startswith(('pin:', 'tab:'))]
    rows.sort(key=lambda r: r['y'])
    favs = [r for r in L if r['name'].startswith('fav:')]
    favs.sort(key=lambda r: r['x'])
    ids = {r['name']: f'r{i}' for i, r in enumerate(rows)}
    fav_ids = {r['name']: f'f{i}' for i, r in enumerate(favs)}
    row_info = [{'id': ids[r['name']], 'label': label_of(r['name']), 'kind': r['name'].split(':', 1)[0]} for r in rows]
    fav_info = [{'id': fav_ids[r['name']], 'label': label_of(r['name'])} for r in favs]
    tab_rows = [r for r in rows if r['name'].startswith('tab:')]
    default = ids[tab_rows[0]['name']] if tab_rows else ids[rows[0]['name']]
    meta['spaces'].append({'name': sname, 'hue': hue, 'containers': [{'kind': k, 'label': n} for k, n in cons],
                           'rows': row_info, 'favs': fav_info, 'default': default})
    log(' containers', cons, 'rows', [r['name'] for r in rows])

    targets = [(f'r{i}', i, 'row') for i in range(len(rows))] + [(f'f{i}', i, 'fav') for i in range(len(favs))]
    open_all = '1' * len(cons)
    seq = gray(len(cons))
    n_sb = 0
    for tid, tidx, tkind in targets:
        set_flags(cons, open_all)
        L = full_layout(len(rows))
        cur_rows = sorted([x for x in L if x['name'].startswith(('pin:', 'tab:'))], key=lambda x: x['y'])
        cur_favs = sorted([x for x in L if x['name'].startswith('fav:')], key=lambda x: x['x'])
        if len(cur_rows) != len(rows): log('!! row count, skipping', tid, len(cur_rows), 'expected', len(rows)); continue
        ids_now = {x['name']: f'r{i}' for i, x in enumerate(cur_rows)}
        pool = cur_rows if tkind == 'row' else cur_favs
        if tidx >= len(pool):
            log('!! target gone', tid); continue
        click(pool[tidx]); time.sleep(4.0); release()
        for flags in seq:
            set_flags(cons, flags)
            time.sleep(0.7)
            L = layout()
            raw = f'{RAW}/{sname}-{tid}-{flags}.png'
            if not shot(raw): continue
            im = Image.open(raw).convert('RGBA')
            if im.size != (W, H): log('!! size', im.size)
            sb = im.crop((0, 0, X0, H)); paint_lights(sb)
            n_sb += 1
            sbname = f'sb/{sname}-{n_sb}'
            save_webp(sb, f'{OUT}/{sbname}', 82)
            if flags == '1' * len(cons):
                pgname = f'pg/{sname}-{tid}'
                save_webp(im.crop((X0, 0, W, H)), f'{OUT}/{pgname}', 78)
                pages[f'{sname}|{tid}'] = pgname
            hot = []
            for e in L:
                n = e['name']
                if n.startswith(('pin:', 'tab:')):
                    if n not in ids_now: log('!! unknown row', n); continue
                    hot.append({'t': 'row', 'id': ids_now[n], 'l': label_of(n), 'r': rect(e)})
                elif n.startswith(('folder:', 'group:')):
                    j = [c[1] for c in cons].index(n.split(':', 1)[1]) if n.split(':', 1)[1] in [c[1] for c in cons] else -1
                    if j >= 0: hot.append({'t': 'tog', 'id': j, 'l': label_of(n), 'r': rect(e)})
                elif n.startswith('fav:') and n in fav_ids:
                    hot.append({'t': 'fav', 'id': fav_ids[n], 'l': label_of(n), 'r': rect(e)})
                elif n == 'newtab':
                    hot.append({'t': 'new', 'l': 'New Tab', 'r': rect(e)})
                elif n.startswith('dot:'):
                    hot.append({'t': 'dot', 'id': n.split(':', 1)[1], 'l': n.split(':', 1)[1], 'r': rect(e)})
            states[f'{sname}|{tid}|{flags}'] = {'sb': sbname, 'hot': hot}
            log(' state', sname, tid, flags, sbname)
        os.remove(raw) if os.path.exists(raw) else None

    # Command bar over the space's default page, all folders open
    set_flags(cons, '1' * len(cons))
    L = full_layout(len(rows))
    cur_rows = sorted([x for x in L if x['name'].startswith(('pin:', 'tab:'))], key=lambda x: x['y'])
    click(cur_rows[int(default[1:])]); time.sleep(3.5); release()
    base = f'{RAW}/{sname}-base.png'; shot(base)
    ctl('commandbar', QUERY[sname]); time.sleep(2.5)
    withbar = f'{RAW}/{sname}-bar.png'; shot(withbar)
    a = Image.open(base).convert('RGB'); b = Image.open(withbar).convert('RGB')
    bbox = bar_box(a, b)
    log(' command bar bbox', bbox)
    if bbox:
        panel = Image.open(withbar).convert('RGBA').crop(bbox)
        save_webp(panel, f'{OUT}/cmd/{sname}', 84)
        cmds[sname] = {'f': f'cmd/{sname}', 'r': [bbox[0] / 2, bbox[1] / 2, (bbox[2] - bbox[0]) / 2, (bbox[3] - bbox[1]) / 2]}
    ctl('dismissbar'); time.sleep(1)
    for p in (base, withbar):
        if os.path.exists(p): os.remove(p)

    # keep progress between spaces
    out = {'meta': meta, 'states': states, 'pages': pages, 'cmd': cmds}
    json.dump(out, open(f'{RAW}/states-{sname}.json', 'w'), separators=(',', ':'))

meta['spaces'].sort(key=lambda s: [x[0] for x in SPACES].index(s['name']))
json.dump({'meta': meta, 'states': states, 'pages': pages, 'cmd': cmds}, open(f'{OUT}/states.json', 'w'), separators=(',', ':'))
log('ALL DONE', len(states), 'states', len(pages), 'pages')
