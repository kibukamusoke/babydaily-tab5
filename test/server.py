"""A stand-in for the BabyDaily server that follows the contract (documentation/tab5-api.md). Keeps everything in memory.
/test/* is for the tests: approve, cancel, phone entries, faults."""
import json, re, secrets, sys, threading, time, uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

iso = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z')
sec = lambda s: datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()
UUID4 = re.compile(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
class No(Exception):
    def __init__(s, code, msg): s.code, s.msg = code, msg

class World:
    def __init__(s):
        s.now = time.time; s.offset = 480; s.change = None; s.units = 'metric'
        s.pair = {}; s.tokens = {}; s.name = 'Kitchen'; s.fail = []; s.log = []; s.saved = 0
        s.babies = [dict(id=str(uuid.uuid4()), name='Zoë'), dict(id=str(uuid.uuid4()), name='Ava')]
        s.entries = []   # dicts: type id baby at by saved data
        s.foods = ['Pumpkin purée', 'Banana', 'Avocado', 'Oats', 'Peas', 'Broccoli with banana, mango and yogurt', 'Blueberry, banana and quinoa porridge with coconut milk and a spoon of crème fraîche, served warm after the nap', 'é' * 45]
    def sleeps(s, b): return sorted((e for e in s.entries if e['type'] == 'sleep' and e['baby'] == b), key=lambda e: e['at'])
    def item(s, e): return {'type': e['type'], 'id': e['id'], 'at': iso(e['at']), 'utcOffsetMinutes': s.offset, 'loggedBy': e['by'], e['type']: e['data']}
    def status(s):
        now = s.now(); out = []; day = lambda t: (t + s.offset * 60) // 86400
        for b in s.babies:
            es = sorted((e for e in s.entries if e['baby'] == b['id']), key=lambda e: e['at']); last = lambda t: next((e for e in reversed(es) if e['type'] == t), None)
            run = next((e for e in es if e['type'] == 'sleep' and not e['data']['endedAt']), None); f, d = last('feeding'), last('diaper'); T = [e for e in es if day(e['at']) == day(now)]
            out.append(dict(id=b['id'], name=b['name'], activeSleep=run and dict(id=run['id'], startedAt=iso(run['at']), loggedBy=run['by']),
                lastFeed=f and dict(id=f['id'], at=iso(f['at']), source=f['data']['source'], feedingMethod=f['data'].get('feedingMethod'), amountMl=f['data'].get('amountMl'), loggedBy=f['by']),
                lastDiaper=d and dict(id=d['id'], at=iso(d['at']), type=d['data']['type'], hasRash=d['data']['hasRash'], loggedBy=d['by']),
                today=dict(feedCount=sum(e['type'] == 'feeding' for e in T), milkMl=sum(e['data'].get('amountMl') or 0 for e in T if e['type'] == 'feeding'),
                           sleepMinutes=int(sum(max(0, (sec(e['data']['endedAt']) if e['data']['endedAt'] else now) - max(e['at'], day(now) * 86400 - s.offset * 60)) for e in es if e['type'] == 'sleep') // 60), diaperCount=sum(e['type'] == 'diaper' for e in T))))
        return dict(serverTime=iso(now), timeZone='Asia/Kuala_Lumpur', utcOffsetMinutes=s.offset, nextOffsetChange=s.change, device=dict(id='d1', name=s.name), babies=out, future='ignored',
            options=dict(feedingSources=['BREAST_MILK', 'FORMULA', 'MIXED', 'SOLIDS', 'OTHER'], feedingMethods=['BOTTLE', 'NURSING', 'BOTTLE_AND_NURSING'], diaperTypes=['WET', 'DIRTY', 'MIXED', 'DRY', 'SPARKLY'],
                sleepLocations=['CRIB', 'BASSINET', 'CONTACT', 'STROLLER', 'CAR', 'OTHER'], recentFoods=s.foods, unitSystem=s.units))
    def start(s, b, q, by):
        at = sec(q['startedAt'])
        for e in s.sleeps(b):
            end = e['data']['endedAt'] and sec(e['data']['endedAt'])
            if e['at'] <= at + 60 and (end is None or at < end): return dict(sleep=s.sleep(e), merged=e['id'] != q['id'])
        later = [e for e in s.sleeps(b) if e['at'] > at]
        e = dict(type='sleep', id=q['id'], baby=b, at=at, by=by, saved=s.now(), data=dict(endedAt=iso(later[0]['at']) if later else None, location=q.get('location'), quality=None))
        s.entries.append(e); return dict(sleep=s.sleep(e), merged=False)
    def sleep(s, e): return dict(id=e['id'], startedAt=iso(e['at']), endedAt=e['data']['endedAt'], loggedBy=e['by'])
    def end(s, b, i, q):
        e = next((e for e in s.entries if e['id'] == i and e['type'] == 'sleep'), None)
        if not e: raise No(404, 'no such sleep')
        if e['data']['endedAt']: return dict(sleep=s.sleep(e), alreadyEnded=True)
        later = [x['at'] for x in s.sleeps(b) if x['at'] > e['at']]; e['data']['endedAt'] = iso(min([sec(q['endedAt'])] + later)); e['data']['quality'] = q.get('quality')
        return dict(sleep=s.sleep(e), alreadyEnded=False)

W = World()
def need(q, k, ok, why='bad'):
    if k not in q or not ok(q[k]): raise No(400, f'{k}: {why} {q.get(k)!r}')
def check_feed(q):
    need(q, 'id', UUID4.match); need(q, 'startedAt', lambda s: s.endswith('.000Z') and sec(s)); need(q, 'source', lambda v: v in ('BREAST_MILK', 'FORMULA', 'MIXED', 'SOLIDS', 'OTHER'))
    known = {'id', 'startedAt', 'source', 'feedingMethod', 'amountMl', 'leftBreastMinutes', 'rightBreastMinutes', 'solidFoods', 'endedAt', 'notes'}
    if set(q) - known: raise No(400, f'unknown {set(q) - known}')
    if q['source'] == 'SOLIDS':
        need(q, 'solidFoods', lambda v: isinstance(v, list) and 1 <= len(v) <= 20)
        for f in q['solidFoods']:
            need(f, 'name', lambda v: 1 <= len(v) <= 120); need(f, 'intake', lambda v: v in ('NONE', 'TASTED', 'A_LITTLE', 'SOME', 'MOST_ALL'))
            if 'texture' in f: need(f, 'texture', lambda v: v in ('SMOOTH', 'MASHED', 'LUMPY', 'FINGER_FOOD'))
            if 'acceptance' in f: need(f, 'acceptance', lambda v: v in ('ACCEPTED', 'UNSURE', 'REFUSED'))
    elif q.get('feedingMethod') == 'BOTTLE': need(q, 'amountMl', lambda v: isinstance(v, (int, float)) and 0 <= v <= 2000)
    elif q.get('feedingMethod') == 'NURSING':
        if q['source'] != 'BREAST_MILK' or not ({'leftBreastMinutes', 'rightBreastMinutes'} & set(q)): raise No(400, 'nursing')
        for k in ('leftBreastMinutes', 'rightBreastMinutes'):
            if k in q: need(q, k, lambda v: isinstance(v, int) and 0 <= v <= 120)
    else: raise No(400, 'method')

lock = threading.Lock()
class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(s, *a): pass
    def out(s, code, d):
        b = json.dumps(d, ensure_ascii=False).encode()
        s.send_response(code); s.send_header('Content-Type', 'application/json'); s.send_header('Content-Length', str(len(b))); s.send_header('Connection', 'close'); s.end_headers(); s.wfile.write(b); s.close_connection = True
    def go(s):
        n = int(s.headers.get('Content-Length') or 0); raw = s.rfile.read(n)
        with lock:
            try: code, d = s.answer(urlparse(s.path), raw)
            except No as e: code, d = e.code, dict(statusCode=e.code, message=e.msg)
            W.log.append((s.command, s.path, code, raw.decode() if raw else ''))
        s.out(code, d)
    do_GET = do_POST = do_DELETE = go
    def answer(s, u, raw):
        p = u.path; q = json.loads(raw) if raw else {}
        if W.fail: 
            f = W.fail.pop(0)
            if f: raise No(f, 'made to fail')
        if not p.startswith('/api'): raise No(404, 'outside /api')
        p = p[4:]; m = s.command + ' ' + p; now = W.now()
        if m == 'POST /device/pairing':
            d, c = secrets.token_urlsafe(24), 'K7RM-4PQX'; W.pair[d] = dict(code=c, until=now + 600, approved=False)
            return 201, dict(deviceCode=d, userCode=c, expiresAt=iso(now + 600), expiresIn=600, interval=5)
        if m == 'POST /device/pairing/token':
            x = W.pair.get(q['deviceCode'])
            if not x or x['until'] < now or x.get('done'): return 200, dict(status='EXPIRED')
            if not x['approved']: return 200, dict(status='PENDING')
            t = 'btd_' + secrets.token_urlsafe(32); W.tokens = {t: x}; return 200, dict(status='APPROVED', token=t, device=dict(id='d1', name=W.name, ownerId='o1'))
        t = (s.headers.get('Authorization') or '')[7:]
        if t not in W.tokens: raise No(401, 'cancelled')
        W.tokens[t]['done'] = True
        if m == 'GET /device/me': return 200, dict(device=dict(id='d1', name=W.name, ownerId='o1'), serverTime=iso(now))
        if m == 'GET /device/status': return 200, W.status()
        g = re.match(r'^(GET|POST) /device/babies/([^/]+)/(.+)$', m)
        if g:
            b, what = g[2], g[3]
            if b not in [x['id'] for x in W.babies]: raise No(404, 'no such baby')
            if what == 'history' and s.command == 'GET':
                a = parse_qs(u.query); n = int(a['limit'][0]); c = int(a.get('cursor', ['x:0'])[0].split(':')[1]); es = sorted((e for e in W.entries if e['baby'] == b), key=lambda e: -e['at'])
                return 200, dict(items=[W.item(e) for e in es[c:c + n]], nextCursor=f'p=&:{c + n}' if len(es) > c + n else None)
            if any(sec(q[k]) > now + 300 for k in ('startedAt', 'changedAt') if k in q): raise No(400, 'in the future')
            old = next((e for e in W.entries if e['id'] == q.get('id')), None)
            if what == 'sleep/start':
                need(q, 'id', UUID4.match)
                if old: return 201, dict(sleep=W.sleep(old), merged=False)
                W.saved += 1; return 201, W.start(b, q, W.name)
            e = re.match(r'^sleep/([^/]+)/end$', what)
            if e: need(q, 'endedAt', sec); return 200, W.end(b, e[1], q)
            if what == 'feedings':
                check_feed(q)
                if not old: old = dict(type='feeding', id=q['id'], baby=b, at=sec(q['startedAt']), by=W.name, saved=now, data=dict(source=q['source'], feedingMethod=q.get('feedingMethod'), amountMl=q.get('amountMl'), leftBreastMinutes=q.get('leftBreastMinutes'), rightBreastMinutes=q.get('rightBreastMinutes'), foods=[x['name'] for x in q.get('solidFoods', [])])); W.entries.append(old); W.saved += 1
                return 201, dict(entry=W.item(old))
            if what == 'diapers':
                need(q, 'id', UUID4.match); need(q, 'changedAt', sec); need(q, 'type', lambda v: v in ('WET', 'DIRTY', 'MIXED', 'DRY'))
                if not old: old = dict(type='diaper', id=q['id'], baby=b, at=sec(q['changedAt']), by=W.name, saved=now, data=dict(type=q['type'], hasRash=q.get('hasRash', False))); W.entries.append(old); W.saved += 1
                return 201, dict(entry=W.item(old))
        g = re.match(r'^DELETE /device/entries/(sleep|feeding|diaper)/([^/]+)$', m)
        if g:
            e = next((e for e in W.entries if e['id'] == g[2] and e['type'] == g[1]), None)
            if e and (e['by'] != W.name or now - e['saved'] > 120): raise No(403, 'too late')
            if e: W.entries.remove(e)
            return 200, dict(success=True)
        raise No(404, 'Cannot ' + m)

def serve(port=0, host='127.0.0.1'):
    srv = ThreadingHTTPServer((host, port), H); threading.Thread(target=srv.serve_forever, daemon=True).start(); return srv
