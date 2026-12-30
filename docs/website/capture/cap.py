#!/usr/bin/env python3
"""Walks every state the site shows of a test copy of Kavoom and saves each as a PNG, to be encoded by encode.py.

cap.py <ctl> <states.json> <out dir> <day|night> <step> [Space …]

Steps, each a walk of its own so they can be done again one by one:
  sb        every state of the sidebar, the interface at 150%: three pixels to a point
  pg        every page, at two pixels to a point, with the command bar and Downloads open over each space's first page
  settings  every section of Settings in each space: its page, and the column with it chosen (at 150%)
  shots     the static pictures: the window, a split, the command bar with a query

`states.json` is the site's own: names, rows and places come from it, and every state is checked against it, so new
pictures always lie under the buttons already there. Never clicks a folder (a click leaves the keyboard's ring).
"""
import json, os, subprocess, sys, time
from PIL import Image

CTL, STATES, OUT, LOOK, STEP = sys.argv[1:6]
ONLY = sys.argv[6:]
S = json.load(open(STATES))
SPACES = S['meta']['spaces']
SB = S['meta']['sidebar']
QUERY = {'Personal': 'lisbon', 'Work': 'css', 'Studio': 'type', 'Reading': 'pride'}
PANES = ['general', 'downloads', 'appearance', 'tabs', 'spaces', 'profiles', 'search', 'mini', 'translation', 'ai',
         'passwords', 'privacy', 'extensions', 'shortcuts', 'automation', 'developer']
os.makedirs(OUT, exist_ok=True)
scale = 1.0

def log(*a): print(time.strftime('%T'), *a, flush=True)
def ctl(*a): subprocess.run([CTL, *map(str, a)], check=False)

def wait(path, t=8.0):
    end, last = time.time() + t, -1
    while time.time() < end:
        n = os.path.getsize(path) if os.path.exists(path) else 0
        if n and n == last: return True
        last = n
        time.sleep(0.12)
    return False

def layout():
    p = f'{OUT}/layout-{STEP}.json'
    for _ in range(5):
        if os.path.exists(p): os.remove(p)
        ctl('layout', p)
        if wait(p, 4):
            # The app counts in window points, which a larger interface takes more of; the site in the interface's own.
            try: return [{**r, **{k: r[k] / scale for k in 'xywh'}} for r in json.load(open(p))]
            except ValueError: pass
    return []

def shot(name, box=None):
    raw = f'{OUT}/raw-{STEP}.png'
    for _ in range(3):
        if os.path.exists(raw): os.remove(raw)
        ctl('capture', raw)
        if wait(raw): break
    else: log('!! no picture', name); return
    im = Image.open(raw).convert('RGBA')
    if box: im = im.crop(box)
    im.save(f'{OUT}/{name}.png', compress_level=1)

def size(to, w=1280, h=800):
    global scale
    scale = to
    ctl('interfacesize', int(to * 100)); time.sleep(0.4)
    ctl('resize', int(w * to), int(h * to)); time.sleep(1.2)

def rows_of(L, *kinds): return sorted([r for r in L if r['name'].split(':', 1)[0] in kinds], key=lambda r: (r['y'], r['x']))
def click(r): ctl('sendclick', (r['x'] + min(60, r['w'] / 2)) * scale, (r['y'] + r['h'] / 2) * scale)
def release():
    """A click leaves the keyboard's ring; the command bar opening and closing hands the focus back."""
    ctl('commandbar'); time.sleep(0.45); ctl('dismissbar'); time.sleep(0.45)

def is_as(state, L):
    """Whether every row stands where the site has it in `state`."""
    want = sorted((h['l'], *h['r'][:2]) for h in state['hot'] if h['t'] in ('row', 'tog'))
    have = sorted((r['name'].split(':', 1)[1], r['x'], r['y']) for r in L if r['name'].split(':', 1)[0] in ('pin', 'tab', 'folder', 'group'))
    return len(want) == len(have) and all(abs(a[1] - b[1]) < 1.1 and abs(a[2] - b[2]) < 1.1 for a, b in zip(sorted((l, x, y) for l, x, y in want), have))

def to_flags(space, now, flags):
    groups = 0
    for j, c in enumerate(space['containers']):
        if now[j] != flags[j]:
            if c['kind'] == 'folder': ctl('togglefolder', c['label'])
            else: ctl('groupfold', groups)
            time.sleep(0.15)
        groups += c['kind'] == 'group'
    return flags

def reach(key, tries=16):
    for i in range(tries):
        if is_as(S['states'][key], layout()): return True
        if i == 7: ctl('age', 0, 0)   # refreshes the rows, which a reopened folder's last ones wait for
        time.sleep(0.3)
    log('!! never as the site has it:', key)
    return False

def gray(n): return [format((~(i ^ (i >> 1))) & ((1 << n) - 1), f'0{n}b') for i in range(1 << n)]

def spaces():
    for i, sp in enumerate(SPACES):
        if ONLY and sp['name'] not in ONLY: continue
        ctl('gospace', i); time.sleep(1.6)
        log('==', LOOK, STEP, sp['name'])
        # A walk that was cut short may have left a folder shut, and every state after would be another one.
        if len(rows_of(layout(), 'pin', 'tab', 'folder', 'group')) != len(sp['rows']) + len(sp['containers']):
            sys.exit(f"Open every folder and group in {sp['name']} first")
        yield sp

def select(sp, target):
    """Selects a row or a favorite with everything open."""
    L = layout()
    pool = rows_of(L, 'pin', 'tab') if target[0] == 'r' else sorted(rows_of(L, 'fav'), key=lambda r: r['x'])
    click(pool[int(target[1:])])

def targets(sp): return [r['id'] for r in sp['rows']] + [f['id'] for f in sp['favs']]

def wake(sp):
    """Every page once: a row whose page sleeps is drawn faded."""
    for t in targets(sp): select(sp, t); time.sleep(1.3)

ctl('appearance', 'light' if LOOK == 'day' else 'dark')

if STEP == 'sb':
    size(1.5)
    for sp in spaces():
        n = len(sp['containers']); every = '1' * n
        wake(sp)
        for t in targets(sp):
            select(sp, t); time.sleep(0.9); release()
            now = every
            for flags in gray(n) or ['']:
                key = f"{sp['name']}|{t}|{flags}"
                now = to_flags(sp, now, flags)
                if reach(key):
                    time.sleep(0.5)
                    shot(S['states'][key]['sb'].replace('/', '-'), (0, 0, int(SB * 3), 2400))
            now = to_flags(sp, now, every); reach(f"{sp['name']}|{t}|{every}")
    size(1)

elif STEP == 'pg':
    size(1)
    for sp in spaces():
        every = '1' * len(sp['containers'])
        wake(sp)
        for t in targets(sp):
            select(sp, t); time.sleep(3.2); release()
            reach(f"{sp['name']}|{t}|{every}")
            shot(S['pages'][f"{sp['name']}|{t}"].replace('/', '-'), (int(SB * 2), 0, 2560, 1600))
        select(sp, sp['default']); time.sleep(2.2); release()
        ctl('commandbar', QUERY[sp['name']]); time.sleep(1.8); shot(f"cmd-{sp['name']}"); ctl('dismissbar'); time.sleep(0.6)
        ctl('downloads'); time.sleep(1.2); shot(f"dl-{sp['name']}"); ctl('downloads'); time.sleep(0.6)

elif STEP == 'settings':
    for k, tall, name in ((1, 1400, 'page'), (1.5, 930, 'column')):
        size(k, 1280, tall)
        for sp in spaces():
            ctl('settings'); time.sleep(1.0)
            for pane in PANES:
                ctl('settingspane', pane); time.sleep(0.75)
                shot(f"set-{name}-{sp['name']}-{pane}", (480, 0, 2560, tall * 2) if name == 'page' else (0, 0, 720, tall * 3))
            ctl('closesettings'); time.sleep(0.5)
    size(1)

elif STEP == 'shots':
    size(1); ctl('gospace', 0); time.sleep(1.5)
    ctl('selecttitle', 'Lisbon - Wikipedia'); time.sleep(2); release(); shot('shot-personal')
    ctl('commandbar', 'lisbon'); time.sleep(2); shot('shot-command-bar'); ctl('dismissbar'); time.sleep(0.8)
    ctl('groupnamed', 'OpenStreetMap|Lisbon - Wikipedia'); time.sleep(5); ctl('unfocus'); time.sleep(0.6); shot('shot-split'); ctl('unsplit')
log('DONE', LOOK, STEP)
