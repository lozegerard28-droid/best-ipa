#!/usr/bin/env python3
"""Tiny scenario language for simulator tests (uses idb for touches and the accessibility tree).
Commands (one per line, '#' comments):
  sleep 2            tap 120 400           tapLabel Réglages        tapLabelContains Code
  text 1234          swipe 200 700 200 200 shot name              describe name
  url myscheme://x   relaunch              appearance dark|light    home
"""
import json, shlex, subprocess, sys, time, os

udid, bid, outdir, scen = sys.argv[1:5]
def run(cmd, **kw):
    print('$', ' '.join(cmd), flush=True)
    return subprocess.run(cmd, capture_output=True, text=True, timeout=kw.get('timeout', 60))

def ui_tree():
    r = run(['idb', 'ui', 'describe-all', '--udid', udid, '--json'])
    try:
        data = json.loads(r.stdout)
    except Exception:
        print('describe failed', r.stderr[:300]); return []
    return data if isinstance(data, list) else [data]

def find(label, contains=False):
    lab = label.lower()
    best = None
    for el in ui_tree():
        for key in ('AXLabel', 'AXValue', 'title', 'AXUniqueId'):
            v = el.get(key)
            if not isinstance(v, str): continue
            if (v.lower() == lab) or (contains and lab in v.lower()):
                f = el.get('frame') or {}
                if f.get('width', 0) > 0:
                    best = (f['x'] + f['width'] / 2, f['y'] + f['height'] / 2, v); break
        if best: break
    return best

n = 0
for raw in open(scen, encoding='utf-8'):
    line = raw.strip()
    if not line or line.startswith('#'): continue
    parts = shlex.split(line)
    cmd, args = parts[0], parts[1:]
    n += 1
    try:
        if cmd == 'sleep': time.sleep(float(args[0]))
        elif cmd == 'tap': run(['idb', 'ui', 'tap', '--udid', udid, args[0], args[1]])
        elif cmd in ('tapLabel', 'tapLabelContains'):
            label = ' '.join(args)
            hit = None
            for _ in range(4):
                hit = find(label, contains=(cmd == 'tapLabelContains'))
                if hit: break
                time.sleep(1.5)
            if hit:
                print(f'found "{hit[2]}" at {hit[0]:.0f},{hit[1]:.0f}')
                run(['idb', 'ui', 'tap', '--udid', udid, str(int(hit[0])), str(int(hit[1]))])
            else:
                print(f'!! label not found: {label}')
        elif cmd == 'text': run(['idb', 'ui', 'text', '--udid', udid, ' '.join(args)])
        elif cmd == 'swipe': run(['idb', 'ui', 'swipe', '--udid', udid] + args[:4] + ['--duration', '0.3'])
        elif cmd == 'shot': run(['xcrun', 'simctl', 'io', udid, 'screenshot', os.path.join(outdir, f'{n:02d}_{args[0]}.png')])
        elif cmd == 'describe':
            json.dump(ui_tree(), open(os.path.join(outdir, f'{n:02d}_{args[0]}_ui.json'), 'w'), ensure_ascii=False, indent=1)
        elif cmd == 'url': run(['xcrun', 'simctl', 'openurl', udid, args[0]])
        elif cmd == 'relaunch':
            run(['xcrun', 'simctl', 'terminate', udid, bid]); time.sleep(1)
            run(['xcrun', 'simctl', 'launch', udid, bid]); time.sleep(8)
        elif cmd == 'appearance': run(['xcrun', 'simctl', 'ui', udid, 'appearance', args[0]])
        elif cmd == 'home': run(['idb', 'ui', 'button', '--udid', udid, 'HOME'])
        else: print('?? unknown command', cmd)
    except Exception as e:
        print('!! step failed:', line, e)
