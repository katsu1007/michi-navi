#!/usr/bin/env python3
"""OpenStreetMap の道をスマホ用にまとめる（車線・制限速度・オービス・オフラインの道案内で使う）
  python3 tools/make-roads.py wide.osm.pbf cells.json 出すフォルダ   （地域ごとに aichi-roads.bin などを作る。cells.json は make-cells.py）
データは release「osm」（.github/workflows/osm.yml）。© OpenStreetMap contributors、ODbL

形（リトルエンディアン。場所は 1e-6 度の i32）
  "ROD1" u32×14: 点の数 出る線の数 道の数 形の点の数 マスの数 マスの中身の数 曲がれない数 字の数 字の大きさ オービスの数 県境の点の数 予備×3
  点 16B: i32緯度 i32経度 u32出る線の始まり u32(名前<<1 | 信号)
  （点は数+1個。最後は終わりの印） 出る線 4B: 道<<1 | 逆向き（通れる向きだけ）
  道 36B: u32始点 u32終点 u32形の始まり u16形の数 u8種類 u8旗 u32長さdm u32名前 u32番号 u8制限前 u8制限後 u16車線前 u16車線後 u8車線の数前 u8車線の数後
     種類 0高速 1国道級 2主要 3県道級 4市道級 5細い道 6住宅 7敷地内 / 旗 1前へ通れる 2後へ通れる 4分岐路 8有料 16環状交差点 32トンネル 64橋
     車線は「left|through|through;right」のような字の番号（0＝無し）。前＝始点から終点
  形 4B: i16緯度 i16経度（ひとつ前との差。両端は入れない）
  マス 16B: i32緯度 i32経度(0.01度) u32始まり u32数 / 中身 u32道 / 曲がれない 8B: u32来る線 u32行く線（出る線と同じ書き方・来る線の順）
  字: u32始まり×(数+1)、UTF-8 / オービス 12B: i32 i32 i16向き(-1不明) u16制限
  県境の点: u64 OpenStreetMap の点の番号（点の先頭から、この数だけが県境の点。ほかの地域のデータと、この番号でつなぐ）
"""
import collections, json, math, re, struct, sys, osmium
from osmium.geom import haversine_distance
src, table, out = sys.argv[1:4]
packs = json.load(open(table)); CELL = {tuple(c): k for k, v in packs.items() for c in v}
def inside(la, lo): return (math.floor(la * 100), math.floor(lo * 100)) in CELL
CLS = {'motorway': 0, 'trunk': 1, 'primary': 2, 'secondary': 3, 'tertiary': 4, 'unclassified': 5, 'road': 5, 'residential': 6, 'living_street': 6, 'service': 7}
NO = {'no', 'private', 'agricultural', 'forestry', 'emergency', 'bus', 'psv'}
def speed(v):
    m = re.match(r'\d+', v or ''); return min(int(m[0]), 255) if m else 0
ways, use, rest, sig, cams = [], collections.Counter(), [], {}, []
class H(osmium.SimpleHandler):
    def node(s, n):
        h = n.tags.get('highway')
        if h == 'traffic_signals' or (n.tags.get('crossing') is None and n.tags.get('junction')): sig[n.id] = (h == 'traffic_signals', n.tags.get('name') or '')
        if h == 'speed_camera':
            d = n.tags.get('direction') or ''
            if inside(n.location.lat, n.location.lon): cams.append((n.location.lat, n.location.lon, int(d) if d.isdigit() else -1, speed(n.tags.get('maxspeed'))))
    def way(s, w):
        t = w.tags; h = t.get('highway') or ''; link = h.endswith('_link'); c = CLS.get(h.replace('_link', ''))
        if c is None or t.get('area') == 'yes': return
        acc = t.get('motorcar') or t.get('motor_vehicle') or t.get('vehicle') or t.get('access')
        if acc in NO and not (c == 7 and acc == 'private'): return
        if c == 7 and t.get('service') in ('parking_aisle', 'driveway', 'drive-through', 'emergency_access'): return
        ns = [(n.ref, n.location.lat, n.location.lon) for n in w.nodes if n.location.valid()]
        if len(ns) < 2 or not any(inside(n[1], n[2]) for n in ns): return
        one = t.get('oneway') or ('yes' if c == 0 or t.get('junction') in ('roundabout', 'circular') else 'no')
        f = 2 if one in ('-1', 'reverse') else 1 if one in ('yes', '1', 'true') else 3
        f |= 4 * link | 8 * (t.get('toll') == 'yes') | 16 * (t.get('junction') in ('roundabout', 'circular')) | 32 * (t.get('tunnel') not in (None, 'no')) | 64 * (t.get('bridge') not in (None, 'no'))
        ms = t.get('maxspeed'); sf, sb = speed(t.get('maxspeed:forward') or ms), speed(t.get('maxspeed:backward') or ms)
        tl = t.get('turn:lanes') or ''
        lf = t.get('turn:lanes:forward') or (tl if (f & 3) == 1 else ''); lb = t.get('turn:lanes:backward') or (tl if (f & 3) == 2 else '')
        nl = speed(t.get('lanes')); nf, nb = speed(t.get('lanes:forward')), speed(t.get('lanes:backward'))
        if (f & 3) == 1: nf = nf or nl
        elif (f & 3) == 2: nb = nb or nl
        elif nl and nl % 2 == 0: nf, nb = nf or nl // 2, nb or nl // 2
        use.update(n[0] for n in ns); use[ns[0][0]] += 1; use[ns[-1][0]] += 1
        ways.append((w.id, ns, c, f, t.get('name') or '', (t.get('ref') or '').split(';')[0], sf, sb, lf, lb, min(nf, 9), min(nb, 9)))
    def relation(s, r):
        t = r.tags
        if t.get('type') == 'restriction' and t.get('restriction') and 'motorcar' not in (t.get('except') or ''):
            m = collections.defaultdict(list)
            for x in r.members: m[x.role].append((x.type, x.ref))
            if m['from'] and m['to'] and len(m['via']) == 1 and m['via'][0][0] == 'n':
                rest.append((t.get('restriction'), [x[1] for x in m['from']], m['via'][0][1], [x[1] for x in m['to']]))
H().apply_file(src, locations=True)
q = lambda v: round(v * 1e6)
nid, nodes, edges, shp, byway = {}, [], [], [], collections.defaultdict(list)
def nd(n):
    if n[0] not in nid:
        s = sig.get(n[0], (False, '')); nid[n[0]] = len(nodes); nodes.append((q(n[1]), q(n[2]), s[0], s[1]))
    return nid[n[0]]
def dist(a, b): return math.hypot((a[1] - b[1]) * 111195, (a[2] - b[2]) * 111195 * math.cos(math.radians(a[1])))
for wid, ns, c, f, name, ref, sf, sb, lf, lb, nf, nb in ways:
    i = 0
    for j in range(1, len(ns)):
        big = max(abs(ns[j][1] - ns[j - 1][1]), abs(ns[j][2] - ns[j - 1][2])) > .03
        if not (use[ns[j][0]] > 1 or ns[j][0] in sig or j == len(ns) - 1 or big): continue
        seg = ns[i:j + 1]; i = j
        a, b = nd(seg[0]), nd(seg[-1]); L = sum(dist(x, y) for x, y in zip(seg, seg[1:]))
        if a == b and len(seg) < 3: continue
        so = len(shp); p = (q(seg[0][1]), q(seg[0][2]))
        for x in seg[1:-1]:
            k = (q(x[1]), q(x[2])); shp.append((k[0] - p[0], k[1] - p[1])); p = k
        byway[wid].append(len(edges))
        edges.append((a, b, so, len(seg) - 2, c, f, round(L * 10), name, ref, sf, sb, lf, lb, nf, nb))
adj = [[] for _ in nodes]; inc = [[] for _ in nodes]
for i, e in enumerate(edges):
    if e[5] & 1: adj[e[0]].append(i << 1); inc[e[1]].append(i << 1)
    if e[5] & 2: adj[e[1]].append(i << 1 | 1); inc[e[0]].append(i << 1 | 1)
ban = set()
for kind, fr, via, to in rest:
    v = nid.get(via)
    if v is None: continue
    F = {e for w in fr for e in byway[w]}; T = {e for w in to for e in byway[w]}
    for a in inc[v]:
        if a >> 1 not in F: continue
        outs = adj[v]
        if kind.startswith('no_'):
            for o in outs:
                if o >> 1 in T and (kind == 'no_u_turn' or o >> 1 != a >> 1): ban.add((a, o))
        elif kind.startswith('only_') and any(o >> 1 in T for o in outs):
            for o in outs:
                if o >> 1 not in T: ban.add((a, o))
ban = sorted(ban)
# 地域ごとに書き出す。道は、始まりの点のマスの地域に入れる
def owner(e):
    for n in e[:2]:
        c = CELL.get((nodes[n][0] // 10000, nodes[n][1] // 10000))
        if c: return c
own = [owner(e) for e in edges]; users = collections.defaultdict(set)
for e, k in zip(edges, own):
    if k: users[e[0]].add(k); users[e[1]].add(k)
osm = {v: k for k, v in nid.items()}; lost = sum(1 for a, b in ban if own[a >> 1] != own[b >> 1])
def write(pack, first):
    E = [i for i, k in enumerate(own) if k == pack]; enew = {o: i for i, o in enumerate(E)}
    ns = {n for i in E for n in edges[i][:2]}
    edge = sorted((n for n in ns if len(users[n]) > 1), key=lambda n: osm[n]); inner = sorted(n for n in ns if len(users[n]) == 1)
    order = edge + inner; nnew = {o: i for i, o in enumerate(order)}      # 県境の点を先頭に並べる
    strs, sid = [''], {'': 0}
    def st(s):
        if s not in sid: sid[s] = len(strs); strs.append(s)
        return sid[s]
    for i in E: st(edges[i][11]); st(edges[i][12])       # 車線は u16 で持つので先に番号を付ける
    assert len(strs) < 65536
    B, flat = [], []
    for n in order:
        la, lo, sg, nm = nodes[n]; B.append(struct.pack('<iiII', la, lo, len(flat), st(nm) << 1 | sg))
        flat += [enew[d >> 1] << 1 | d & 1 for d in adj[n] if d >> 1 in enew]
    B.append(struct.pack('<iiII', 0, 0, len(flat), 0)); B.append(struct.pack(f'<{len(flat)}I', *flat))
    S, cells = [], collections.defaultdict(list)
    for j, i in enumerate(E):
        a, b, so, n, c, f, L, name, ref, sf, sb, lf, lb, nf, nb = edges[i]
        B.append(struct.pack('<IIIHBBIIIBBHHBB', nnew[a], nnew[b], len(S), n, c, f, L, st(name), st(ref), sf, sb, sid[lf], sid[lb], nf, nb))
        S += shp[so:so + n]; la, lo = nodes[a][:2]; P = [(la, lo)]
        for d in shp[so:so + n]: la += d[0]; lo += d[1]; P.append((la, lo))
        P.append(nodes[b][:2]); A = [p[0] // 10000 for p in P]; O = [p[1] // 10000 for p in P]
        for x in range(min(A), max(A) + 1):
            for y in range(min(O), max(O) + 1): cells[(x, y)].append(j)
    B += [struct.pack('<hh', *s) for s in S]; cc = []
    for k in sorted(cells): B.append(struct.pack('<iiII', *k, len(cc), len(cells[k]))); cc += cells[k]
    bans = sorted((enew[a >> 1] << 1 | a & 1, enew[b >> 1] << 1 | b & 1) for a, b in ban if a >> 1 in enew and b >> 1 in enew)
    B.append(struct.pack(f'<{len(cc)}I', *cc)); B += [struct.pack('<II', *b) for b in bans]
    sb_ = [s.encode() for s in strs]; off = [0]
    for s in sb_: off.append(off[-1] + len(s))
    B.append(struct.pack(f'<{len(off)}I', *off)); blob = b''.join(sb_); blob += b'\0' * (-len(blob) % 4); B.append(blob)
    cam = cams if first else []       # オービスは、どの地域の分もアプリに初めから入れる
    B += [struct.pack('<iihH', q(a), q(o), d, s) for a, o, d, s in cam]
    B.append(struct.pack(f'<{len(edge)}Q', *(osm[n] for n in edge)))
    data = b'ROD1' + struct.pack('<14I', len(order), len(flat), len(E), len(S), len(cells), len(cc), len(bans), len(strs), len(blob), len(cam), len(edge), 0, 0, 0) + b''.join(B)
    open(f'{out}/{pack}-roads.bin', 'wb').write(data)
    X = [edges[i] for i in E]
    print(pack, '点', len(order), '県境の点', len(edge), '道', len(E), '曲がれない', len(bans), '字', len(strs), 'オービス', len(cam), 'MB', round(len(data) / 1e6, 1),
          '車線の数つき', sum(1 for e in X if e[13] or e[14]), '速度つき', sum(1 for e in X if e[9] or e[10]), flush=True)
for i, k in enumerate(packs): write(k, i == 0)
print('地域をまたぐので入れられない「曲がれない」', lost)
