"""Runs the real app in the Tab5 simulator against the stand-in server.
python3 test_app.py [simulator]   (built in tab5eagle/firmware with: pio run -e sim)"""
import json, os, re, shutil, subprocess, sys, tempfile, uuid
import server
from server import W, iso, sec
HERE = os.path.dirname(os.path.abspath(__file__)); SIM = sys.argv[1] if len(sys.argv) > 1 else '/home/ubuntu/tab5eagle/firmware/.pio/build/sim/program'
FW = '/home/ubuntu/tab5eagle/firmware'
srv = server.serve(); port = srv.server_port
app = tempfile.mkdtemp(); shutil.copytree(HERE + '/../app', app, dirs_exist_ok=True)
j = json.load(open(app + '/app.json')); j['hosts'] = [f'http://10.0.0.1:{port}']; json.dump(j, open(app + '/app.json', 'w'))
open(app + '/config.lua', 'w').write(f'return {{ base = "http://10.0.0.1:{port}/api" }}')
P = subprocess.Popen([SIM, app, str(port)], cwd=FW, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
clock = [1798425000]; W.now = lambda: clock[0]; fails = 0
def line(): return P.stdout.readline().strip()
def do(c):
    P.stdin.write(c + '\n'); P.stdin.flush(); return line()
def run(n):  # the server's clock follows
    for _ in range(n): do('run 1'); clock[0] = int(do('now'))
def ok(v, what):
    global fails
    if not v: fails += 1; print('FAIL:', what, '\n   screen:', do('texts')[:700])
def tap(t):
    r = do('tap ' + t)
    if r != 'ok': ok(False, r)
def has(*t): s = do('texts'); [ok(x in s, 'missing "%s"' % x) for x in t]
def hasnt(*t): s = do('texts'); [ok(x not in s, 'should not say "%s"' % x) for x in t]
def alive(): l = json.loads(do('log')); ok(not l['failed'], 'the app stopped: ' + l['failed'])
kind = lambda t: [e for e in W.entries if e['type'] == t]
def phone(t, at, baby=0, by='Sarah', **d):
    e = dict(type=t, id=str(uuid.uuid4()), baby=W.babies[baby]['id'], at=at, by=by, saved=at, data=d); W.entries.append(e); return e
def sleeping(at, end=None, **k): return phone('sleep', at, endedAt=end and iso(end), location='CRIB', quality=None, **k)
assert line() == 'ready'

# Pairing: no server at first, a new code when it runs out, an answer that gets lost
do('offline'); do('open babydaily'); run(2); has('Connect to BabyDaily', 'No connection'); do('online'); run(16); has('K7RM-4PQX', 'Premium', 'New code in', 'Add a shared device'); do('shot bd1_pairing')
run(605); has('K7RM-4PQX'); ok(len(W.pair) == 2, 'no new code after 10 minutes: %d' % len(W.pair))
list(W.pair.values())[-1]['approved'] = True
do('lose'); run(6); ok(W.tokens, 'did not poll'); first = list(W.tokens)[0]; do('keep'); run(12)
ok(list(W.tokens)[0] != first, 'lost answer'); has('Zoë', 'Ava', 'Awake', 'Nothing yet', 'Today: 0 feeds'); hasnt('Premium'); do('shot bd2_empty'); alive()
ok('btd_' not in do('store') and 'btd_' not in do('log'), 'token in storage or log')

# Sleep, from here and from the phone
tap('Start sleep'); has('Asleep', 'End sleep', 'Sleep started', 'Undo'); run(3); s = kind('sleep'); ok(len(s) == 1 and s[0]['by'] == 'Kitchen' and s[0]['data']['endedAt'] is None, 'start'); has('0:00:0')
run(12); hasnt('Undo'); run(70); has('0:01:'); tap('How was it: not set'); has('How was it: Good'); tap('End sleep'); has('Awake', 'Zoë slept 1 min'); hasnt('Undo'); run(3)
ok(s[0]['data']['quality'] == 'GOOD' and s[0]['data']['endedAt'], 'end %r' % s[0]); has('Awake')
p = sleeping(clock[0] - 1200); run(62); has('Asleep', 'Sarah', '0:21:'); do('shot bd3_asleep'); p['data']['endedAt'] = iso(clock[0]); run(62); has('Awake')
tap('Where: not set'); has('Where: Crib')
p = sleeping(clock[0]); tap('Start sleep'); run(3); ok(len(kind('sleep')) == 3, 'merged'); has('Already logged', 'Asleep'); hasnt('Undo')   # both started it
p['data']['endedAt'] = iso(clock[0]); tap('End sleep'); run(3); has('Awake')      # already ended there
alive()

# Undo: sent, still waiting, and after an answer was lost
tap('Wet'); run(2); ok(len(kind('diaper')) == 1, 'diaper'); has('Wet diaper', '1 diapers' if 0 else 'Undo'); tap('Undo'); run(3); ok(not kind('diaper'), 'undo'); has('Nothing yet', '0 diapers')
do('offline'); tap('Rash'); tap('Dirty'); run(1); has('Dirty diaper with rash', '1 waiting to send', 'Dirty, rash'); do('shot bd4_offline'); tap('Undo'); run(1); has('Nothing yet')
do('online'); run(70); ok(not kind('diaper'), 'undone entry was sent'); hasnt('waiting')
do('lose'); tap('Mixed'); run(1); ok(len(kind('diaper')) == 1, 'arrived though the answer was lost'); tap('Undo'); do('keep'); run(20); ok(not kind('diaper'), 'undo after a lost answer'); hasnt('waiting'); alive()

# Bottle
tap('Bottle'); do('shot bd5_bottle'); has('Zoë', 'Formula', '90 ml', 'Now'); tap('Formula'); tap('120 ml'); tap('Save'); run(3); f = kind('feeding'); ok(len(f) == 1 and f[0]['data']['amountMl'] == 120 and f[0]['data']['source'] == 'FORMULA', 'bottle %r' % f)
run(12); has('Just now', 'Formula 120 ml', 'Today: 1 feed, 120 ml milk')
# Nursing goes on while the app is closed
tap('Nursing'); has('Left', 'Right'); do('home'); do('open babydaily'); tap('Nursing'); tap('Start'); run(130); do('shot bd6_nursing'); do('home'); run(60); do('open babydaily'); run(1); has('Nursing...'); tap('Nursing...'); tap('Pause')
tap('+ 1 min'); tap('Save'); run(3); f = kind('feeding'); ok(len(f) == 2 and f[1]['data']['leftBreastMinutes'] in (4, 5) and f[1]['data']['rightBreastMinutes'] is None and clock[0] - f[1]['at'] > 180, 'nursing %r' % f[1:]); hasnt('Nursing...')
# Solids
tap('Solids'); do('shot bd7_solids'); tap('Pumpkin purée'); tap('Peas'); tap('Most or all'); tap('Mashed'); do('shot bd7b_picked'); tap('Save'); run(3); f = kind('feeding'); ok(len(f) == 3 and f[2]['data']['foods'] == ['Pumpkin purée', 'Peas'] and any('MASHED' in l[3] for l in W.log), 'solids %r' % f[2:]); alive()

# A long time offline: order, ids that change, once only, times kept, also when the app is closed
W.saved = 0; n = len(W.entries); do('offline'); t0 = clock[0]
tap('Start sleep'); run(120); tap('End sleep'); run(5); tap('Wet'); run(5); tap('Start sleep'); run(30); has('4 waiting', 'Asleep')
do('home'); run(600); do('open babydaily'); run(1); has('4 waiting', 'Asleep')
do('home'); do('online'); run(130); ok(W.saved == 3, 'sent in the background: %d' % W.saved); s = kind('sleep')[-2:]
ok(s[0]['at'] - t0 <= 1 and s[0]['data']['endedAt'] and 118 <= sec(s[0]['data']['endedAt']) - s[0]['at'] <= 122 and s[1]['data']['endedAt'] is None, 'offline sleeps %r' % s)
do('shot bd8_tile'); has('Zoë: asleep'); do('open babydaily'); run(2); has('Asleep'); hasnt('waiting'); tap('End sleep'); run(2)
# A start that was merged offline: its end must go to the other sleep
do('offline'); p = sleeping(clock[0] - 30); tap('Start sleep'); run(60); tap('End sleep'); do('online'); run(70); ok(p['data']['endedAt'], 'end of a merged sleep'); has('Awake'); hasnt('waiting')
# A late start before a sleep that is already recorded comes back ended
do('offline'); tap('Start sleep'); at = clock[0]; run(300); sleeping(clock[0] - 100, clock[0] - 10); do('online'); run(320); has('Awake'); hasnt('waiting'); alive()

# Today's sleep counts from midnight, with the running one, and not twice when it ends offline
import re
def total(): m = re.search(r'Today: .*? milk, (?:(\d+) h )?(\d+)(?: min)? sleep', do('texts')); return int(m[1] or 0) * 60 + int(m[2]) if m else -1
keep = W.entries[:]; midnight = (clock[0] + 28800) // 86400 * 86400 - 28800; W.entries[:] = [e for e in keep if e['type'] != 'sleep']
sleeping(midnight - 5 * 3600); run(62); want = lambda: (clock[0] - midnight) // 60
ok(abs(total() - want()) <= 1, 'running: %d, not %d' % (total(), want())); do('offline'); run(600); ok(abs(total() - want()) <= 1, 'running offline: %d, not %d' % (total(), want()))
tap('End sleep'); w = want(); run(12); ok(abs(total() - w) <= 1, 'ended offline: %d, not %d' % (total(), w)); do('online'); run(310); ok(abs(total() - w) <= 1, 'ended: %d, not %d' % (total(), w)); W.entries[:] = keep; run(62)

# Faults: 5xx, 429 and broken answers are retried, a refusal is dropped with a message
W.fail = [500, 429]; n = len(kind('diaper')); tap('Dry'); run(2); ok(len(kind('diaper')) == n, 'fault'); run(40); ok(len(kind('diaper')) == n + 1, 'not sent again after a fault'); hasnt('waiting')
W.fail = [400]; tap('Wet'); run(1); has('was not accepted'); hasnt('Undo'); run(5); hasnt('waiting'); ok(len(kind('diaper')) == n + 1, 'refused entry')

# The other baby, and none
tap('Ava'); has('Nothing yet', 'Today: 0 feeds'); tap('Wet'); run(3); ok(kind('diaper')[-1]['baby'] == W.babies[1]['id'], 'wrong baby'); tap('Zoë')
# Two nursing sessions at once, kept apart, also while the app is closed; whose entry it was
n = len(kind('feeding')); tap('Nursing'); tap('Start'); run(120); do('home'); do('open babydaily'); tap('Ava'); hasnt('Nursing...'); tap('Nursing'); has('Nursing Ava', '00:00'); tap('Start'); run(60); tap('Pause'); do('home'); do('open babydaily'); has('Nursing...')
tap('Zoë'); has('Nursing...'); tap('Nursing...'); has('Nursing Zoë', '03:0'); tap('Save'); has('Nursing, 3 min for Zoë'); hasnt('Nursing...'); run(3); tap('Ava'); has('Nursing...'); tap('Nursing...'); has('01:0'); tap('Save'); has('Nursing, 1 min for Ava'); run(3); hasnt('Nursing...')
f = kind('feeding')[n:]; ok([(e['baby'], e['data']['leftBreastMinutes']) for e in f] == [(W.babies[0]['id'], 3), (W.babies[1]['id'], 1)], 'two sessions %r' % f)
tap('Start sleep'); has('Sleep started for Ava'); run(70); tap('End sleep'); has('Ava slept 1 min'); tap('Dirty'); has('Dirty diaper for Ava'); tap('Zoë'); m = len(kind('diaper')); run(1); tap('Undo'); run(3); ok(len(kind('diaper')) == m - 1, 'undo after changing babies')
W.fail = [400]; tap('Wet'); run(1); has('The diaper change for Zoë was not accepted')
# More babies than fit
two = W.babies[:]; W.babies += [dict(id=str(uuid.uuid4()), name=x) for x in ('Mia', 'Noah', 'Bartholomew-Alexander')]; run(62); has('Zoë', 'All babies'); do('shot bd14_five'); tap('All babies'); has('Which baby', 'Noah'); do('shot bd15_choose'); tap('Noah'); has('Noah', 'Nothing yet'); tap('Dry'); has('Dry diaper for Noah'); run(3)
ok(kind('diaper')[-1]['baby'] == W.babies[3]['id'], 'fifth baby'); do('home'); do('open babydaily'); has('Noah'); W.babies = two; run(62); has('Zoë', 'Ava'); hasnt('All babies'); alive()
# History: pages, day headings, foods, somebody who left, and going back before the answer
for i in range(70): phone('diaper', clock[0] - 5000 * i - 3000, type='WET' if i % 2 else 'ODD', hasRash=i % 3 == 0, by=None if i % 5 == 0 else 'Sarah')
tap('History'); run(1); has('Today', 'Yesterday', 'Pumpkin purée, Peas', 'Formula 120 ml', 'left', 'Older'); do('shot bd9_history'); tap('Older'); run(1); has('Newer', 'Other', 'Sarah'); tap('Older'); run(1); hasnt('Loading'); do('shot bd10_older'); tap('Newer'); run(1); has('Older')
do('home'); do('open babydaily'); do('offline'); tap('History'); run(1); has('No connection'); do('online'); do('home'); do('open babydaily'); run(2); alive()
# Times follow the household's zone, also over a clock change
W.offset = -300; run(62); p = sleeping(clock[0]); run(62); now = clock[0]; has('since ' + iso(p['at'] - 300 * 60)[11:16]); W.change = dict(at=iso(p['at'] - 10), utcOffsetMinutes=-240); run(62); has('since ' + iso(p['at'] - 240 * 60)[11:16]); p['data']['endedAt'] = iso(clock[0])
W.units = 'imperial'; run(62); tap('Bottle'); has('oz', '4 oz'); tap('4 oz'); tap('Save'); run(3); ok(kind('feeding')[-1]['data']['amountMl'] == 118, 'ounces %r' % kind('feeding')[-1]); W.units = 'metric'
W.name = 'Nursery'; run(62); tap('Wet'); run(2); W.babies = []; run(62); has('No baby yet'); do('shot bd11_nobaby'); W.foods = []; W.babies = [dict(id=str(uuid.uuid4()), name='Müşerref Ünal-Çelik the Third of Her Name')]; run(62); has('Müşerref'); hasnt('Solids'); do('home'); do('open babydaily'); run(1); do('shot bd12_long'); alive()

# Removed on the phone, while the app is closed and while it is open; then nothing is left
tap('Wet'); run(3); do('home'); W.tokens = {}; run(130); has('Not connected'); st = do('store'); ok('Müşerref' not in st and 'secrets:0' in st, 'family data left: ' + st); do('open babydaily'); run(2); has('K7RM-4PQX')
list(W.pair.values())[-1]['approved'] = True; run(12); has('Awake'); do('offline'); tap('Wet'); W.tokens = {}; do('online'); run(70); has('Connect to BabyDaily'); st = do('store'); ok('"queue"' not in st and '"status"' not in st, 'left: ' + st)
list(W.pair.values())[-1]['approved'] = True; run(12); run(2)
# point at the settings button: it has no text
do('point 1210 100'); run(1); has('Set-up', 'Nursery'); do('shot bd13_setup'); tap('Erase and disconnect'); has('Erase everything'); tap('Erase'); run(1); has('Connect to BabyDaily'); st = do('store'); ok('secrets:0' in st, st); alive()
bad = [l for l in W.log if l[2] == 404 or (l[2] == 400 and 'made' not in l[3] and not W.fail)]
ok(len(bad) <= 2,   # the two refusals made above
    'requests the server did not understand: %r' % bad[:3])
P.stdin.close(); P.wait(10); ok(P.returncode == 0, 'simulator exit %s' % P.returncode)
print('%d failed' % fails if fails else 'all passed', '-', len(W.log), 'requests'); sys.exit(bool(fails))
