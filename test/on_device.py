"""Pairs a real Tab5 with the stand-in server and lets a copy of the app log by itself, because nobody taps the screen here."""
import json, os, shutil, subprocess, sys, time, tempfile
import server; from server import W
IP = sys.argv[1]; EXE = '/mnt/c/Users/trevo/AppData/Local/Tab5Eagle/flash/t5new.exe'; PACK = '/tmp/claude-1000/s/832977420008/scratchpad/desk/tab5desk'; HERE = os.path.dirname(os.path.abspath(__file__))
FL = '/mnt/c/Users/trevo/AppData/Local/Tab5Eagle/flash/'; OUT = '/tmp/claude-1000/s/832977420008/scratchpad/'
def T(*a, o=None):
    r = subprocess.run([EXE, *a], capture_output=True)
    if r.stderr: print('  ', a[0], r.stderr.decode().strip())
    return r.stdout
srv = server.serve(47811, IP)
app = tempfile.mkdtemp(); shutil.copytree(HERE + '/../app', app, dirs_exist_ok=True)
j = json.load(open(app + '/app.json')); j.update(hosts=[f'http://{IP}:47811'], id='bdtest', name='BD test', background=1); json.dump(j, open(app + '/app.json', 'w'))
open(app + '/config.lua', 'w').write(f'return {{ base = "http://{IP}:47811/api" }}')
open(app + '/main.lua', 'a').write('''
local step = store.get("step", 0)
time.every(4, function()
  local b = core.signed_in() and core.baby()
  if not b then return end
  step = step + 1; store.set("step", step)
  local t = time.now()
  if step == 1 then core.add("start", b.id, t, { startedAt = time.iso(t) })
  elseif step == 2 then core.add("diaper", b.id, t, { changedAt = time.iso(t), type = "WET", hasRash = false })
  elseif step == 3 then core.add("feed", b.id, t, { startedAt = time.iso(t), source = "FORMULA", feedingMethod = "BOTTLE", amountMl = 90 }) end
end)
''')
f = subprocess.run([PACK, '-pack', app], capture_output=True, text=True, cwd=OUT).stdout.strip(); shutil.copy(OUT + f, FL + 'bd.t5app'); os.remove(OUT + f)
T('-install', r'C:\Users\trevo\AppData\Local\Tab5Eagle\flash\bd.t5app'); T('-set', '{"app":"bdtest"}'); time.sleep(5)
open(OUT + 'dev_pair.jpg', 'wb').write(T('-get', '/screen')); print('pairings', len(W.pair))
if W.pair: list(W.pair.values())[-1]['approved'] = True
time.sleep(26); open(OUT + 'dev_home.jpg', 'wb').write(T('-get', '/screen')); print('entries', [(e['type'], e['by']) for e in W.entries], 'saved', W.saved)
W.babies[0]['name'] = 'Zoë'; n = len(W.log); T('-set', '{"app":"photos"}'); time.sleep(70); print('in the background', [l[:3] for l in W.log[n:]])
T('-set', '{"app":""}'); time.sleep(1.5); open(OUT + 'dev_tile.jpg', 'wb').write(T('-get', '/screen')); print(json.loads(T('-get', '/applog'))); st = json.loads(T('-get', '/status')); print(st['fw'], 'up', st['up'], st['net']); T('-remove', 'bdtest')
