"""Long-session soak: what builds up in Chudder over hours of use.

Starts a separate, hidden Chudder (a profile build, so the Dart VM service is
there) with a scratch profile of its own, signs it in, and then drives it in
rounds from the inside - every Home tab, search, deep stacks of details pages,
playback with seeks, track switches, the floating player and the next episode,
settings pages, menus and popovers, library grids - each round ending with a
sweep of window sizes across the layout breakpoints. After every round it
records what the app holds: the Dart heap and its instance counts per class,
elements, render objects and layers, the image cache, running animations, the
process's memory, GPU memory, handles and GDI/USER objects, and the crash log.

    python tool/soak/soak.py --rounds 30 [--exe ...] [--data D:\\soak] [--login tool/soak/local.json]
    python tool/soak/analyze.py <run folder>

Nothing goes into Windows' input and the window sits beyond the right-hand
edge of the desktop, never activated: it does not take the focus from anyone
working on the PC. Never point --login at an account someone watches on:
the soak plays films on it (its playback reports are sent to /System/Ping
instead, so resume points stay as they are).

Standard library + websocket-client.
"""
import argparse
import csv
import ctypes
import ctypes.wintypes as wt
import datetime
import json
import os
import random
import shutil
import struct
import subprocess
import sys
import time
import uuid

import websocket  # websocket-client

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))

# Window widths (logical) for the resize sweep: down through the 960 and 600
# breakpoints in steps a drag makes, then wide, then back.
def sweep_widths():
    down = list(range(1400, 359, -40))
    for w in (961, 960, 959, 601, 600, 599):
        if w not in down:
            down.append(w)
    down.sort(reverse=True)
    up = list(range(400, 1921, 80))
    return down + up + [1600, 1400]

# Recorded every round whatever their count: few of them is normal, a steady
# rise is a leak (players, textures, open connections, timers, animations).
WATCH = {'Player', 'VideoController', 'NativePlayer', 'LibMPV', 'AnimationController', 'Ticker', '_WidgetTicker',
         'OverlayEntry', '_Timer', 'FocusNode', 'ScrollController', 'StreamSubscription', '_HttpClientConnection',
         '_HttpClientRequest', '_SecureSocket', '_RawReceivePort', 'Image', 'ImageStreamCompleterHandle',
         'TextEditingController', 'ChangeNotifier', 'ValueNotifier'}

COUNTED_WIDTHS = [1400, 1000, 961, 959, 800, 601, 599, 400, 599, 601, 959, 961, 1400, 1920, 1400]

# --- Windows process counters ------------------------------------------------

k32 = ctypes.windll.kernel32
u32 = ctypes.windll.user32
psapi = ctypes.windll.psapi
try:
    u32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
except Exception:
    pass


class PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
    _fields_ = [('cb', wt.DWORD), ('PageFaultCount', wt.DWORD), ('PeakWorkingSetSize', ctypes.c_size_t),
                ('WorkingSetSize', ctypes.c_size_t), ('QuotaPeakPagedPoolUsage', ctypes.c_size_t),
                ('QuotaPagedPoolUsage', ctypes.c_size_t), ('QuotaPeakNonPagedPoolUsage', ctypes.c_size_t),
                ('QuotaNonPagedPoolUsage', ctypes.c_size_t), ('PagefileUsage', ctypes.c_size_t),
                ('PeakPagefileUsage', ctypes.c_size_t), ('PrivateUsage', ctypes.c_size_t)]


class THREADENTRY32(ctypes.Structure):
    _fields_ = [('dwSize', wt.DWORD), ('cntUsage', wt.DWORD), ('th32ThreadID', wt.DWORD),
                ('th32OwnerProcessID', wt.DWORD), ('tpBasePri', ctypes.c_long), ('tpDeltaPri', ctypes.c_long),
                ('dwFlags', wt.DWORD)]


def process_counters(pid):
    h = k32.OpenProcess(0x1000 | 0x0400, False, pid)  # QUERY_LIMITED_INFORMATION | QUERY_INFORMATION
    if not h:
        return None
    try:
        pmc = PROCESS_MEMORY_COUNTERS_EX()
        pmc.cb = ctypes.sizeof(pmc)
        psapi.GetProcessMemoryInfo(h, ctypes.byref(pmc), pmc.cb)
        handles = wt.DWORD()
        k32.GetProcessHandleCount(h, ctypes.byref(handles))
        gdi = u32.GetGuiResources(h, 0)
        user = u32.GetGuiResources(h, 1)
    finally:
        k32.CloseHandle(h)
    snap = k32.CreateToolhelp32Snapshot(0x4, 0)
    threads = 0
    te = THREADENTRY32()
    te.dwSize = ctypes.sizeof(te)
    if k32.Thread32First(snap, ctypes.byref(te)):
        while True:
            if te.th32OwnerProcessID == pid:
                threads += 1
            if not k32.Thread32Next(snap, ctypes.byref(te)):
                break
    k32.CloseHandle(snap)
    return {
        'private_mb': pmc.PrivateUsage / 2**20,
        'working_set_mb': pmc.WorkingSetSize / 2**20,
        'peak_working_set_mb': pmc.PeakWorkingSetSize / 2**20,
        'handles': handles.value,
        'gdi': gdi,
        'user': user,
        'threads': threads,
    }


def gpu_committed_mb(pid):
    """GPU 'Total Committed' of the process (the counter that is right on
    D3D11; per-process 'Dedicated Usage' is not)."""
    try:
        out = subprocess.run(['typeperf', f'\\GPU Process Memory(pid_{pid}_*)\\Total Committed', '-sc', '1'],
                             capture_output=True, text=True, timeout=30).stdout
    except Exception:
        return None
    rows = [r for r in csv.reader(out.splitlines()) if r]
    if len(rows) < 2:
        return None
    total = 0.0
    for value in rows[1][1:]:
        try:
            total += float(value)
        except ValueError:
            pass
    return total / 2**20


def desktop_right_edge():
    return u32.GetSystemMetrics(76) + u32.GetSystemMetrics(78)  # SM_XVIRTUALSCREEN + SM_CXVIRTUALSCREEN


# --- VM service ----------------------------------------------------------------

class Vm:
    def __init__(self, uri):
        self.ws = websocket.create_connection(uri)
        self.ws.settimeout(None)
        self.next_id = 0
        self.binary = []

    def call(self, method, **params):
        self.next_id += 1
        rid = str(self.next_id)
        self.ws.send(json.dumps({'jsonrpc': '2.0', 'id': rid, 'method': method, 'params': params}))
        while True:
            opcode, data = self.ws.recv_data()
            if opcode == websocket.ABNF.OPCODE_BINARY:
                self.binary.append(data)
                continue
            msg = json.loads(data)
            if msg.get('id') == rid:
                if 'error' in msg:
                    raise RuntimeError(f"{method}: {msg['error']}")
                return msg['result']

    def heap_snapshot(self, path, isolate):
        """Saves the isolate's heap snapshot as the VM sends it (the chunk
        format DevTools' memory page and package:vm_service's HeapSnapshotGraph
        read)."""
        self.binary = []
        try:
            self.call('streamListen', streamId='HeapSnapshot')
        except RuntimeError:
            pass
        self.call('requestHeapSnapshot', isolateId=isolate)
        chunks = []
        pending = list(self.binary)
        self.binary = []
        while True:
            if pending:
                data = pending.pop(0)
            else:
                opcode, data = self.ws.recv_data()
                if opcode != websocket.ABNF.OPCODE_BINARY:
                    continue
            # The first four bytes say where the payload starts; the event's
            # JSON sits between them and it.
            offset = struct.unpack('<I', data[:4])[0]
            meta = json.loads(data[4:offset])
            chunks.append(data[offset:])
            if meta.get('params', {}).get('event', {}).get('last'):
                break
        with open(path, 'wb') as f:
            for c in chunks:
                f.write(struct.pack('<I', len(c)))
                f.write(c)
        self.call('streamCancel', streamId='HeapSnapshot')
        return sum(len(c) for c in chunks)


def main_isolate(vm):
    for iso in vm.call('getVM')['isolates']:
        if iso.get('name') == 'main':
            return iso['id']
    return vm.call('getVM')['isolates'][0]['id']


def run_steps(vm, isolate, steps):
    res = vm.call('ext.chudder.soak.run', isolateId=isolate, steps=json.dumps(steps))
    return res.get('results', [])


def allocation_profile(vm, isolate):
    p = vm.call('getAllocationProfile', isolateId=isolate, gc=True)
    usage = p.get('memoryUsage', {})
    classes = []
    for m in p.get('members', []):
        n = m.get('instancesCurrent', 0)
        if n <= 0:
            continue
        cls = m['class']
        lib = (cls.get('library') or {}).get('uri', '')
        classes.append({'class': cls['name'], 'lib': lib, 'class_id': cls['id'],
                        'instances': n, 'bytes': m.get('bytesCurrent', 0)})
    return usage, classes


# --- what a round does -----------------------------------------------------------

def round_segments(pool, r):
    """The round's steps in segments; a failed segment does not lose the rest."""
    def pick(kind, k=0):
        items = pool[kind]
        return items[(r * 3 + k) % len(items)] if items else None

    films = pool['films']
    playable = pool.get('playable') or films
    film = pick('films')
    film2 = pick('films', 1)
    film3 = pick('films', 2)
    show = pick('shows')
    season = pick('seasons')
    person = pick('people')
    library = next((l for l in pool['libraries'] if l.get('type') == 'movies'), None) or (pool['libraries'] or [None])[0]
    episode = pool.get('episode_with_next')
    play_film = playable[r % len(playable)]
    tabs = ['dashboard', 'library', 'favorites', 'search', 'sync', 'settings', 'dashboard']
    segs = []
    segs.append(('tabs', [{'action': 'tab', 'tab': t, 'name': f'tab-{t}', 'list_requests': False} for t in tabs]))
    if film:
        word = film['name'].split()[0][:5]
        segs.append(('search', [
            {'action': 'tab', 'tab': 'search', 'list_requests': False},
            {'action': 'type', 'text': word, 'submit': False, 'char_delay_ms': 120, 'name': 'suggest', 'list_requests': False},
            {'action': 'type', 'text': word, 'name': 'search-submit', 'list_requests': False},
            {'action': 'unfocus', 'list_requests': False},
            # The search runs a second after the last key (its debouncer).
            {'action': 'sleep', 'ms': 1500, 'measure': False, 'wait': False},
            {'action': 'tap', 'widget': 'PosterWidget', 'at': [0.5, 0.3], 'name': 'open-result', 'expect_route': 'DetailsRoute', 'list_requests': False},
            {'action': 'back', 'list_requests': False},
            {'action': 'tab', 'tab': 'search', 'list_requests': False},
        ]))
    deep = [{'action': 'tab', 'tab': 'dashboard', 'list_requests': False}]
    for it in [film, person, film2, show, season, episode and {'id': episode['id']}, film3]:
        if it:
            deep.append({'action': 'open_item', 'id': it['id'], 'expect_route': 'DetailsRoute', 'list_requests': False})
    if film3:
        deep += [{'action': 'item_menu', 'id': film3['id'], 'name': 'item-menu', 'list_requests': False},
                 {'action': 'dismiss', 'name': 'menu-dismiss', 'list_requests': False}]
    segs.append(('deep-stack', deep))
    lib = [{'action': 'tab', 'tab': 'library', 'list_requests': False}]
    if library:
        lib += [
            {'action': 'push', 'route': 'LibrarySearchRoute', 'args': {'parentId': [library['id']]},
             'expect_route': 'LibrarySearchRoute', 'list_requests': False},
            {'action': 'scroll', 'to': 'end', 'list_requests': False},
            {'action': 'scroll', 'to': 'end', 'list_requests': False},
            {'action': 'scroll', 'to': 0, 'list_requests': False},
            {'action': 'tap', 'widget': 'AnchoredPopover', 'name': 'popover', 'list_requests': False},
            {'action': 'dismiss', 'name': 'popover-dismiss', 'list_requests': False},
        ]
    if film2:
        lib.append({'action': 'open_item', 'id': film2['id'], 'expect_route': 'DetailsRoute', 'list_requests': False})
    lib += [{'action': 'tab', 'tab': 'favorites', 'list_requests': False},
            {'action': 'tab', 'tab': 'dashboard', 'list_requests': False}]
    lib += [{'action': 'back', 'list_requests': False} for _ in range(8)]
    lib += [{'action': 'tab', 'tab': 'library', 'list_requests': False},
            {'action': 'tab', 'tab': 'library', 'list_requests': False},
            {'action': 'tab', 'tab': 'dashboard', 'list_requests': False}]
    segs.append(('library', lib))
    segs.append(('play-film', [
        {'action': 'tab', 'tab': 'dashboard', 'list_requests': False},
        {'action': 'open_item', 'id': play_film['id'], 'expect_route': 'DetailsRoute', 'list_requests': False},
        {'action': 'play_item', 'id': play_film['id'], 'name': 'play', 'list_requests': False},
        {'action': 'player_seek', 'fraction': 0.3, 'measure': False, 'wait': False},
        {'action': 'player_tracks', 'name': 'tracks', 'list_requests': False},
        {'action': 'minimize_player', 'name': 'floating', 'list_requests': False},
        {'action': 'sleep', 'ms': 2500, 'measure': False, 'wait': False},
        {'action': 'open_player', 'name': 'expand', 'list_requests': False},
        {'action': 'player_seek', 'fraction': 0.6, 'measure': False, 'wait': False},
        {'action': 'stop_playback', 'name': 'stop', 'list_requests': False},
        {'action': 'back', 'list_requests': False},
    ]))
    if episode:
        segs.append(('play-episode', [
            {'action': 'play_item', 'id': episode['id'], 'name': 'play-episode', 'list_requests': False},
            {'action': 'next_episode', 'name': 'next-episode', 'list_requests': False},
            {'action': 'stop_playback', 'name': 'stop-episode', 'list_requests': False},
        ]))
    segs.append(('settings', [
        {'action': 'settings_page', 'page': p, 'name': f'settings-{p}', 'list_requests': False}
        for p in ('client', 'player', 'profile', 'about', 'client')
    ] + [{'action': 'tab', 'tab': 'dashboard', 'list_requests': False}]))
    return segs


RESET = [
    {'action': 'dismiss', 'measure': False, 'wait': False},
    {'action': 'dismiss', 'measure': False, 'wait': False},
    {'action': 'tab', 'tab': 'dashboard', 'list_requests': False},
    {'action': 'tab', 'tab': 'dashboard', 'list_requests': False},
]


def summarize_sweep(result):
    steps = result.get('steps') or []
    first = sorted(s['first_frame_ms'] for s in steps if s.get('first_frame_ms') is not None)
    builds = sorted(b for s in steps for b in s.get('build_ms', []))
    raster = sorted(b for s in steps for b in s.get('raster_ms', []))
    call = sorted(s['call_ms'] for s in steps)

    def q(v, p):
        return round(v[min(len(v) - 1, int(round((len(v) - 1) * p)))], 2) if v else None
    return {
        'first_frame_p50': q(first, .5), 'first_frame_p95': q(first, .95), 'first_frame_max': q(first, 1),
        'call_p50': q(call, .5), 'call_p95': q(call, .95),
        'build_p50': q(builds, .5), 'build_p95': q(builds, .95), 'build_max': q(builds, 1),
        'raster_p50': q(raster, .5), 'raster_p95': q(raster, .95),
        'frames': sum(s.get('frames', 0) for s in steps),
        'builds': sum(s.get('builds', 0) for s in steps) if steps and 'builds' in steps[0] else None,
        'layouts': sum(s.get('layouts', 0) for s in steps) if steps and 'layouts' in steps[0] else None,
        'timed_out': sum(1 for s in steps if s.get('timed_out')),
    }


def crash_log_entries(profile):
    for root, _, files in os.walk(profile):
        if 'crash_logs.json' in files:
            try:
                data = json.load(open(os.path.join(root, 'crash_logs.json'), encoding='utf-8'))
                return len(data) if isinstance(data, list) else len(data.get('logs', data))
            except Exception:
                return -1
    return 0


# --- launch --------------------------------------------------------------------

def make_config(args, out_dir, profile, login):
    x = desktop_right_edge() + 200
    cfg = {
        'scenario': 'soak',
        'profile_dir': profile,
        'output': os.path.join(out_dir, 'bench.json'),
        'quiet_ms': 450,
        'step_timeout_ms': 30000,
        'loading_widgets': ['Shimmer', 'ShimmerPosterRow', 'ShimmerBox'],
        # Playback reports go nowhere: the account's resume points stay put.
        'rewrite_requests': [{'method': 'POST', 'path_regex': '^/Sessions/Playing', 'to': '/System/Ping'}],
        'window': {'x': x, 'y': 0, 'width': args.width, 'height': args.height},
        'login': login,
        'steps': [
            {'action': 'launch', 'name': 'launch', 'measure': False},
            {'action': 'login', 'name': 'login', 'expect_route': 'DashboardRoute', 'measure': False},
            {'action': 'set_up_profile', 'name': 'quiet', 'volume': 0, 'sync': False, 'measure': False},
            {'action': 'sleep', 'name': 'hold', 'ms': 48 * 3600 * 1000, 'measure': False, 'wait': False},
        ],
    }
    path = os.path.join(out_dir, 'config.json')
    json.dump(cfg, open(path, 'w'), indent=1)
    return path, x


def load_login(path):
    if not os.path.exists(path):
        sys.exit(f'no login file {path}: {{"server": "https://...", "username": "...", "password": "..."}} '
                 '(gitignored; the demo server\'s address never goes into the repo)')
    return json.load(open(path))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--exe', default=os.path.join(REPO, 'build', 'windows', 'x64', 'runner', 'Profile', 'chudder.exe'))
    ap.add_argument('--data', default=os.path.join(REPO, 'build', 'soak'), help='runs and the scratch profile go here')
    ap.add_argument('--login', default=os.path.join(HERE, 'local.json'))
    ap.add_argument('--rounds', type=int, default=30)
    ap.add_argument('--minutes', type=float, default=0, help='stop starting rounds after this long (0: no limit)')
    ap.add_argument('--width', type=int, default=1400)
    ap.add_argument('--height', type=int, default=900)
    ap.add_argument('--snapshots', default='first,middle,last', help='rounds with a full heap snapshot')
    ap.add_argument('--keep', action='store_true', help='leave the app running at the end')
    ap.add_argument('--release-images', action='store_true',
                    help='after each round, readings, empty the image cache and read memory again: '
                         'what the pictures do not explain')
    args = ap.parse_args()

    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    out_dir = os.path.join(args.data, 'runs', stamp)
    os.makedirs(out_dir, exist_ok=True)
    profile = os.path.join(args.data, 'profile-' + stamp)
    os.makedirs(profile, exist_ok=True)
    cfg_path, x = make_config(args, out_dir, profile, load_login(args.login))
    log = open(os.path.join(out_dir, 'log.txt'), 'a', encoding='utf-8')

    def say(*a):
        line = datetime.datetime.now().strftime('%H:%M:%S ') + ' '.join(str(v) for v in a)
        print(line, flush=True)
        log.write(line + '\n')
        log.flush()

    proc = subprocess.Popen([args.exe, f'--perf-bench={cfg_path}', f'--perf-window={x},0'],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            creationflags=subprocess.CREATE_NEW_PROCESS_GROUP)
    say('started pid', proc.pid, 'window at x', x, 'run', out_dir)
    json.dump({'pid': proc.pid, 'exe': args.exe, 'profile': profile}, open(os.path.join(out_dir, 'process.json'), 'w'))
    uri_file = os.path.join(out_dir, 'bench.json.vmservice')
    for _ in range(120):
        if os.path.exists(uri_file) and open(uri_file).read().strip():
            break
        if proc.poll() is not None:
            sys.exit(f'app exited ({proc.returncode})')
        time.sleep(1)
    vm = Vm(open(uri_file).read().strip())
    iso = main_isolate(vm)
    for _ in range(120):
        if 'ext.chudder.soak.run' in vm.call('getIsolate', isolateId=iso).get('extensionRPCs', []):
            break
        time.sleep(1)
    # Signed in and on Home.
    run_steps(vm, iso, [{'action': 'wait_ready', 'expect_route': 'DashboardRoute', 'list_requests': False}])
    disc = run_steps(vm, iso, [{'action': 'discover', 'name': 'discover', 'list_requests': False}])[0]
    pool = {k: disc.get(k) or [] for k in ('films', 'shows', 'seasons', 'episodes', 'people', 'libraries')}
    # Real footage plays; the synthetic classics play too, but the Blender
    # films are the ones with tracks worth switching.
    pool['playable'] = [f for f in pool['films'] if any(w in f['name'] for w in
                        ('Charge', 'Sintel', 'Tears', 'Sprite', 'Spring', 'Coffee', 'Wing', 'Big Buck', 'Caminandes', 'Agent'))] or pool['films']
    eps = pool['episodes']
    pool['episode_with_next'] = next((e for i, e in enumerate(eps[:-1])
                                      if e.get('series') and eps[i + 1].get('series') == e.get('series')), None)
    random.Random(7).shuffle(pool['films'])
    json.dump(pool, open(os.path.join(out_dir, 'pool.json'), 'w'), indent=1)
    say('pool', {k: len(v) for k, v in pool.items() if isinstance(v, list)})

    snap_rounds = set()
    for s in args.snapshots.split(','):
        snap_rounds.add({'first': 0, 'middle': args.rounds // 2, 'last': args.rounds - 1}.get(s, None) if not s.isdigit() else int(s))

    rounds_csv = os.path.join(out_dir, 'rounds.csv')
    classes_csv = os.path.join(out_dir, 'classes.csv')
    started = time.time()
    fields = None
    class_ids = {}
    for r in range(args.rounds):
        if args.minutes and time.time() - started > args.minutes * 60:
            say('time is up after', r, 'rounds')
            break
        t0 = time.time()
        failures = []
        step_log = []
        for name, steps in round_segments(pool, r):
            try:
                results = run_steps(vm, iso, steps)
            except Exception as e:
                failures.append(f'{name}: {e}'[:300])
                results = []
            step_log.append({'segment': name, 'results': results})
            for res in results:
                if res.get('error') or res.get('timed_out'):
                    failures.append(f"{name}/{res.get('name')}: {res.get('error') or 'timed out ' + str(res.get('waiting_on'))}"[:300])
            if any(res.get('fatal') for res in results):
                try:
                    stop = [{'action': 'stop_playback', 'measure': False, 'wait': False}] if 'play' in name else []
                    run_steps(vm, iso, stop + RESET)
                except Exception:
                    pass
        run_steps(vm, iso, RESET + [{'action': 'forget_history', 'measure': False, 'wait': False}])
        sweep = run_steps(vm, iso, [{'action': 'resize_sweep', 'name': 'sweep', 'widths': sweep_widths(),
                                     'height': args.height, 'list_requests': False}])
        counted = run_steps(vm, iso, [{'action': 'resize_sweep', 'name': 'counted', 'widths': COUNTED_WIDTHS,
                                       'height': args.height, 'count_builds': True, 'list_requests': False}])
        json.dump({'sweep': sweep, 'counted': counted}, open(os.path.join(out_dir, f'sweep-{r:03d}.json'), 'w'))
        json.dump(step_log, open(os.path.join(out_dir, f'steps-{r:03d}.json'), 'w'))
        s_sum = summarize_sweep(sweep[0] if sweep else {})
        c_sum = summarize_sweep(counted[0] if counted else {})
        round_s = time.time() - t0

        census = json.loads(json.dumps(vm.call('ext.chudder.soak.census', isolateId=iso)))
        usage, classes = allocation_profile(vm, iso)
        procs = process_counters(proc.pid) or {}
        gpu = gpu_committed_mb(proc.pid)
        json.dump({'census': census, 'usage': usage}, open(os.path.join(out_dir, f'census-{r:03d}.json'), 'w'))
        with open(classes_csv, 'a', newline='') as f:
            w = csv.writer(f)
            for c in classes:
                class_ids[(c['class'], c['lib'])] = c['class_id']
                if c['instances'] >= 20 or c['bytes'] >= 65536 or c['class'] in WATCH:
                    w.writerow([r, c['class'], c['lib'], c['instances'], c['bytes']])
        row = {
            'round': r, 'minutes': round((time.time() - started) / 60, 2), 'round_s': round(round_s, 1),
            'failures': len(failures),
            **{k: round(v, 1) if isinstance(v, float) else v for k, v in procs.items()},
            'gpu_committed_mb': round(gpu, 1) if gpu is not None else None,
            'dart_heap_mb': round(usage.get('heapUsage', 0) / 2**20, 1),
            'dart_heap_capacity_mb': round(usage.get('heapCapacity', 0) / 2**20, 1),
            'dart_external_mb': round(usage.get('externalUsage', 0) / 2**20, 1),
            'elements': census['elements'], 'offstage_elements': census['offstage_elements'],
            'render_objects': census['render_objects'], 'layers': census['layers'],
            'focus_nodes': census['focus_nodes'], 'transient_callbacks': census['transient_callbacks'],
            'image_cache_count': census['image_cache']['count'],
            'image_cache_mb': round(census['image_cache']['bytes'] / 2**20, 1),
            'live_images': census['image_cache']['live'],
            'crash_entries': crash_log_entries(profile),
            **{'sweep_' + k: v for k, v in s_sum.items()},
            **{'counted_' + k: v for k, v in c_sum.items() if k in ('builds', 'layouts', 'build_p50', 'frames')},
        }
        if args.release_images:
            vm.call('ext.chudder.soak.releaseImages', isolateId=iso)
            run_steps(vm, iso, [{'action': 'sleep', 'ms': 3000, 'measure': False, 'wait': False}])
            vm.call('getAllocationProfile', isolateId=iso, gc=True)
            after = process_counters(proc.pid) or {}
            gpu_after = gpu_committed_mb(proc.pid)
            row['private_mb_no_images'] = round(after.get('private_mb', 0), 1)
            row['gpu_committed_mb_no_images'] = round(gpu_after, 1) if gpu_after is not None else None
        if fields is None:
            fields = list(row.keys())
            with open(rounds_csv, 'w', newline='') as f:
                csv.DictWriter(f, fields).writeheader()
        with open(rounds_csv, 'a', newline='') as f:
            csv.DictWriter(f, fields, extrasaction='ignore').writerow(row)
        say(f"round {r}: {round_s:.0f}s private {row.get('private_mb')} gpu {row['gpu_committed_mb']} heap {row['dart_heap_mb']} "
            f"elements {row['elements']} ro {row['render_objects']} sweep ff p50/p95 {s_sum['first_frame_p50']}/{s_sum['first_frame_p95']} "
            f"build p95 {s_sum['build_p95']} builds {c_sum['builds']} fails {len(failures)}")
        for fl in failures:
            say('   fail', fl)
        if r in snap_rounds:
            size = vm.heap_snapshot(os.path.join(out_dir, f'heap-{r:03d}.data'), iso)
            say(f'   heap snapshot {size / 2**20:.1f} MB')
        if proc.poll() is not None:
            say('app exited', proc.returncode)
            break
    json.dump({f'{k[0]}|{k[1]}': v for k, v in class_ids.items()}, open(os.path.join(out_dir, 'class_ids.json'), 'w'))
    if args.keep:
        say('left running; retaining paths: python tool/soak/analyze.py', out_dir, '--paths')
    else:
        try:
            subprocess.run([sys.executable, os.path.join(HERE, 'analyze.py'), out_dir, '--paths'], timeout=1800)
        finally:
            proc.kill()
    say('done', out_dir)


if __name__ == '__main__':
    main()
