#!/usr/bin/env python3
"""番号のデータを、県ごとに2つ作る。
  python3 tools/make-numbers.py 23000-24.0a.zip 筆のgeojsonのフォルダ Resources [-21]
  （最後は名前に付ける物。愛知は無し、岐阜は -21、三重は -24）
・chiban.bin：土地ごとの地番（枝番つき）。法務省の登記所備付地図データを AIGID が GeoJSON にした物（aigid-moj-23xxx、2026年、CC BY）
・banchi.bin：街区ごとの番地。国交省「街区レベル位置参照情報」https://nlftp.mlit.go.jp/isj/dls/data/24.0a/23000-24.0a.zip
  （住居表示の街区は Apple の地図に元から出るので入れない。chiban.bin にある番号も抜く）
元のデータには、場所ごと間違っている町がある（平和町西光坊は約80km東）。国交省の点がある町は、その町の範囲（まわり500m）に土地の半分以上が
入っていて、同じ番地の距離の真ん中が 2km 以内の時だけ使う。点が無い町（山あいなど）は、その市の範囲の近く（約25km）にあれば使う。
（国交省の点は粗いので、「300m 以内」のような厳しい決め方をすると、岡崎の樫山町など合っている町まで外れる）

形（リトルエンディアン）: "BAN1" u32マスの数 / マスごとに i32緯度 i32経度(0.01度) u32始まり u32点の数
  / 点: u16緯度 u16経度(マスの中の 1e-6度) u16番号の数 u16枝番(0＝無し) / u32番号...
"""
import collections, csv, glob, io, json, math, os, re, statistics, struct, sys, zipfile
src, folder, out = sys.argv[1:4]; tail = sys.argv[4] if len(sys.argv) > 4 else ''
KAN = '〇一二三四五六七八九'
def kan(n): return KAN[n] if n < 10 else ('' if n < 20 else KAN[n // 10]) + '十' + (KAN[n % 10] if n % 10 else '')
def norm(s):
    s = s.translate(str.maketrans('０１２３４５６７８９ヶケ', '0123456789ヶヶ'))
    s = re.sub(r'(\d+)丁目', lambda m: kan(int(m[1])) + '丁目', s)
    return re.sub(r'^(大字|字)', '', s)
def far(a, b): return math.hypot((a[0] - b[0]) * 111.2, (a[1] - b[1]) * 111.2 * 0.819) * 1000

# 国交省
z = zipfile.ZipFile(src); name = next(n for n in z.namelist() if n.lower().endswith('.csv'))
mlit, town = [], collections.defaultdict(list); skip = collections.Counter()
for r in csv.DictReader(io.TextIOWrapper(z.open(name), 'cp932')):
    s = r['街区符号・地番']
    if r['更新後履歴フラグ'] == '3' or not (s.isascii() and s.isdigit()): skip['無い・数字でない'] += 1; continue
    p = (float(r['緯度']), float(r['経度']))
    k = (r['市区町村名'], norm(r['大字・丁目名']), int(s)); jk = r['住居表示フラグ'] == '1'
    if not jk: town[k].append(p)
    if jk: skip['住居表示'] += 1
    else: mlit.append((k, p))

# 法務省
def ring_c(q):
    x0, y0 = q[0]; a = cx = cy = 0
    for (x, y), (u, v) in zip(q, q[1:] + q[:1]):
        x -= x0; u -= x0; y -= y0; v -= y0
        t = x * v - u * y; a += t; cx += (x + u) * t; cy += (y + v) * t
    if abs(a) < 1e-16: return x0, y0, 0
    return x0 + cx / 3 / a, y0 + cy / 3 / a, abs(a) / 2
def inside(q, x, y):
    c = False
    for (a, b), (u, v) in zip(q, q[1:] + q[:1]):
        if (b > y) != (v > y) and x < (u - a) * (y - b) / (v - b) + a: c = not c
    return c
def label_at(g):
    polys = [g['coordinates']] if g['type'] == 'Polygon' else g['coordinates']
    q = max((p[0] for p in polys), key=lambda q: ring_c(q)[2]); x, y, _ = ring_c(q)
    if inside(q, x, y): return y, x
    # 曲がった土地：真ん中の高さで横に切って、一番広い所の真ん中
    xs = sorted((u - a) * (y - b) / (v - b) + a for (a, b), (u, v) in zip(q, q[1:] + q[:1]) if (b > y) != (v > y))
    if len(xs) < 2: return y, x
    a, b = max(zip(xs[::2], xs[1::2]), key=lambda t: t[1] - t[0]); return y, (a + b) / 2
lots = collections.defaultdict(list)
for f in sorted(glob.glob(os.path.join(folder, '*.geojson'))):
    for x in json.load(open(f))['features']:
        p, g = x['properties'], x['geometry']
        m = re.fullmatch(r'(\d+)(?:-(\d+))?', p['地番'] or '')
        if not m or not g or int(m[2] or 0) > 65535: skip['道・水路など'] += 1; continue
        lots[(p['市区町村名'], norm((p.get('大字名') or '') + (p.get('丁目名') or '')))].append((int(m[1]), int(m[2] or 0), label_at(g)))
good, covered, unk, badt, alld = [], collections.defaultdict(list), 0, [], []
box = collections.defaultdict(lambda: [90, 0, 180, 0]); cnt = collections.Counter()
for (c, t, _), (a, o) in mlit:
    cnt[(c, t)] += 1
    for b in (box[c], box[(c, t)]): b[0] = min(b[0], a); b[1] = max(b[1], a); b[2] = min(b[2], o); b[3] = max(b[3], o)
def within(k, p, m): b = box[k]; return b[0] - m < p[0] < b[1] + m and b[2] - m < p[1] < b[3] + m
for (c, t), L in lots.items():
    d = [min(far(p, q) for q in town[(c, t, n)]) for n, _, p in L if (c, t, n) in town]
    med = statistics.median(d) if d else 0
    if not d: unk += len(L)
    if cnt[(c, t)] >= 5: ok = med < 2000 and sum(within((c, t), p, .005) for _, _, p in L) * 2 >= len(L)
    else: ok = med < 2000 and c in box and within(c, L[0][2], .25)
    if not ok: badt.append((c, t, len(L), round(min(med, 9e9)))); continue
    alld += d; good += L
    for n, _, p in L: covered[(c, t, n)].append(p)
alld.sort()
if alld: print('地番', len(good), '外した町', len(badt), sum(b[2] for b in badt), [(b[0][-5:], *b[1:]) for b in badt], '\n比べられない町の分', unk,
      '比べた数', len(alld), 'ずれの真ん中 m', round(alld[len(alld) // 2]), '9割', round(alld[int(len(alld) * .9)]))

def write(path, pts):
    cells = collections.defaultdict(list)
    for (a, o), br, ns in pts:
        a, o = round(a * 1e6), round(o * 1e6); cells[(a // 10000, o // 10000)].append((a % 10000, o % 10000, br, ns))
    head, body, pos = [], [], 8 + 16 * len(cells)
    for k in sorted(cells):
        b = b''.join(struct.pack('<4H', a, o, len(n), br) + struct.pack(f'<{len(n)}I', *n) for a, o, br, n in sorted(cells[k]))
        head.append(struct.pack('<iiII', *k, pos, len(cells[k]))); body.append(b); pos += len(b)
    open(path, 'wb').write(b'BAN1' + struct.pack('<I', len(cells)) + b''.join(head + body))
    print(os.path.basename(path), '点', len(pts), 'MB', round(pos / 1e6, 1))
write(os.path.join(out, f'chiban{tail}.bin'), [(p, b, [n]) for n, b, p in good])
group = collections.defaultdict(set); cut = 0
for k, p in mlit:
    if k in covered: cut += 1; continue
    group[(round(p[0], 6), round(p[1], 6))].add(k[2])
print('まとめた番号から抜いた', cut, '外した', dict(skip))
write(os.path.join(out, f'banchi{tail}.bin'), [(p, 0, sorted(v)) for p, v in group.items()])
