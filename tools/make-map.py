#!/usr/bin/env python3
"""OpenStreetMap から、オフラインの地図を描くためのデータを作る（道は roads.bin を使うので、ここには細かい道を入れない）
  python3 tools/make-map.py wide.osm.pbf cells.json 出すフォルダ   （地域ごとに aichi-map.bin などを作る。cells.json は make-cells.py）
© OpenStreetMap contributors、ODbL

形（リトルエンディアン）
  "MAP1" u32×8: 細かいマスの数 粗いマスの数 名前のマスの数 名前の数 細かい中身の始まり 粗い中身の始まり 名前の始まり 字の始まり
  マスの表（細かい→粗い→名前の順）16B: i32緯度 i32経度(マスの番号) u32始まり u32長さ（中身の始まりから。名前のマスは番号と数）
  細かい＝0.01度のマス・1目盛り 2e-6度（拡大した時）、粗い＝0.1度のマス・1目盛り 1e-5度（引いた時）
  中身: u8種類 u8輪の数 [u16点の数 i16緯度 i16経度 続きの点(i8 i8。-128 なら次に i16 i16)]×輪
    種類 1海・川 2公園 3林 4田畑 5建物 6学校・病院の敷地 7駐車場 8砂地 / 線 20川 21小川 22線路 23地下鉄 30〜34道（高速・国道・主要・県道・市道。粗い方だけ）
  名前 16B: i32緯度 i32経度(1e-6) u32字の始まり u16字の長さ u8種類 u8出し始める拡大
    種類 0市 1区・町 2町名 3小さい地名 4駅 5交差点 6コンビニ 7ガソリン 8病院 9学校 10公園 11寺社 12店 13食事 14公共 15道の駅・サービスエリア 16駐車場 17その他
"""
import collections, json, math, struct, sys, osmium, shapely
from shapely.geometry import LineString, Polygon, box
from shapely.ops import polygonize, unary_union
src, table, out = sys.argv[1:4]
BOX = tuple(map(float, sys.argv[4].split(',')))      # 切り出した四角（海を作るのに使う）
packs = json.load(open(table)); CELL = {tuple(c): k for k, v in packs.items() for c in v}
WIDE = collections.defaultdict(set)                  # 粗いマスは、かかる地域の全部に入れる
for (a, b), k in CELL.items(): WIDE[(a // 10, b // 10)].add(k)
F, C = .01, .1; UF, UC = 2e-6, 1e-5
fine, coarse = collections.defaultdict(bytearray), collections.defaultdict(bytearray)
names, coast, stat = [], [], collections.Counter()
fl = math.floor

def ring(pts, la0, lo0, u):
    q = []; 
    for lo, la in pts:
        k = (round((la - la0) / u), round((lo - lo0) / u))
        if not q or q[-1] != k: q.append(k)
    b = bytearray(struct.pack('<hh', *q[0])); p = q[0]
    for k in q[1:]:
        a, o = k[0] - p[0], k[1] - p[1]; p = k
        if -127 <= a <= 127 and -127 <= o <= 127: b += struct.pack('<bb', a, o)
        else: b += struct.pack('<bhh', -128, max(-32768, min(32767, a)), max(-32768, min(32767, o)))
    return struct.pack('<H', len(q)) + b
def put(grid, key, size, unit, kind, rings):
    if key not in (CELL if size == F else WIDE): return
    rings = [r for r in rings if len(r) > 1][:255]
    if rings: grid[key] += struct.pack('<BB', kind, len(rings)) + b''.join(ring(r, key[0] * size, key[1] * size, unit) for r in rings); stat[kind, size] += 1

def split(g, size, pad):
    """マスごとに切る。継ぎ目が見えないように、少しだけ重ねる"""
    todo = [g]; clip = shapely.clip_by_rect
    while todo:
        g = todo.pop()
        if g.is_empty: continue
        x0, y0, x1, y1 = g.bounds; a0, a1, b0, b1 = fl(y0 / size), fl(y1 / size), fl(x0 / size), fl(x1 / size)
        if a0 == a1 and b0 == b1: yield (a0, b0), g; continue
        # 大きい物は半分ずつにして速くする
        if (a1 - a0 + 1) * (b1 - b0 + 1) > 6:
            if a1 - a0 >= b1 - b0: m = (a0 + a1 + 1) // 2 * size; todo += [clip(g, x0, y0, x1, m + pad), clip(g, x0, m + 1e-9, x1, y1)]
            else: m = (b0 + b1 + 1) // 2 * size; todo += [clip(g, x0, y0, m + pad, y1), clip(g, m + 1e-9, y0, x1, y1)]
            continue
        for a in range(a0, a1 + 1):
            for b in range(b0, b1 + 1):
                h = clip(g, b * size - pad, a * size - pad, (b + 1) * size + pad, (a + 1) * size + pad)
                if not h.is_empty: yield (a, b), h
def polys(g): return [g] if g.geom_type == 'Polygon' else [p for p in getattr(g, 'geoms', []) if p.geom_type == 'Polygon']
def lines(g): return [g] if g.geom_type == 'LineString' else [p for p in getattr(g, 'geoms', []) if p.geom_type == 'LineString']
def one(pts, size):
    """1つのマスに収まるなら、その番号"""
    la = [p[1] for p in pts]; lo = [p[0] for p in pts]; a, b = fl(min(la) / size), fl(min(lo) / size)
    return (a, b) if fl(max(la) / size) == a and fl(max(lo) / size) == b else None
def near(pts):
    """入れる地域にかかっているか"""
    la = [p[1] for p in pts]; lo = [p[0] for p in pts]
    return any((a, b) in WIDE for a in range(fl(min(la) * 10), fl(max(la) * 10) + 1) for b in range(fl(min(lo) * 10), fl(max(lo) * 10) + 1))
def area(r):
    x0, y0 = r[0]; s = 0.
    for i in range(1, len(r) - 1): s += (r[i][0] - x0) * (r[i + 1][1] - y0) - (r[i + 1][0] - x0) * (r[i][1] - y0)
    return abs(s) / 2
SMALL = 6e-7
def fill(r, inn, kind):
    k, big = one(r, F), area(r) > SMALL
    if k and len(r) < 40: put(fine, k, F, UF, kind, [r[:-1]] + [i[:-1] for i in inn])
    if k and len(r) < 40 and not big: return
    g = Polygon(r, inn)
    if not g.is_valid: g = shapely.make_valid(g)
    for size, unit, tol, grid, small in ((F, UF, 5e-6, fine, 0), (C, UC, 1.2e-4, coarse, SMALL)):
        if size == F and k and len(r) < 40 or size == C and not big: continue
        for c, h in split(g.simplify(tol), size, size * 1e-3):
            for p in polys(h):
                if p.area > small: put(grid, c, size, unit, kind, [p.exterior.coords] + [q.coords for q in p.interiors if area(q.coords) > small / 2])
def line(cs, kind, near=True, far=True):
    for on, size, unit, tol, grid in ((near, F, UF, 5e-6, fine), (far, C, UC, 1.2e-4, coarse)):
        if not on: continue
        k = one(cs, size)
        if k and len(cs) < 6: put(grid, k, size, unit, kind, [cs]); continue
        for c, h in split(LineString(cs).simplify(tol), size, size * 1e-3):
            for p in lines(h): put(grid, c, size, unit, kind, [p.coords])

AREA = {('natural', 'water'): 1, ('waterway', 'riverbank'): 1, ('landuse', 'reservoir'): 1, ('landuse', 'basin'): 1,
        ('leisure', 'park'): 2, ('leisure', 'garden'): 2, ('leisure', 'golf_course'): 2, ('landuse', 'grass'): 2, ('landuse', 'recreation_ground'): 2, ('leisure', 'pitch'): 2, ('natural', 'grassland'): 2, ('landuse', 'cemetery'): 2,
        ('landuse', 'forest'): 3, ('natural', 'wood'): 3, ('natural', 'scrub'): 3,
        ('landuse', 'farmland'): 4, ('landuse', 'orchard'): 4, ('landuse', 'greenhouse_horticulture'): 4, ('landuse', 'plant_nursery'): 4,
        ('amenity', 'school'): 6, ('amenity', 'university'): 6, ('amenity', 'college'): 6, ('amenity', 'hospital'): 6, ('amenity', 'kindergarten'): 6,
        ('amenity', 'parking'): 7, ('natural', 'sand'): 8, ('natural', 'beach'): 8}
ROAD = {'motorway': 30, 'motorway_link': 30, 'trunk': 31, 'trunk_link': 31, 'primary': 32, 'primary_link': 32, 'secondary': 33, 'secondary_link': 33, 'tertiary': 34}
PLACE = {'city': (0, 9), 'town': (1, 11), 'village': (1, 11), 'suburb': (1, 12), 'quarter': (2, 14), 'neighbourhood': (3, 15), 'hamlet': (3, 14)}
FOOD = {'restaurant', 'cafe', 'fast_food', 'pub', 'bar', 'ice_cream', 'food_court'}
PUBLIC = {'post_office', 'police', 'townhall', 'library', 'community_centre', 'fire_station', 'bank', 'courthouse', 'public_bath', 'theatre', 'cinema'}
def label(t):
    """この場所の名前の種類と、出し始める拡大"""
    a, s, r = t.get('amenity'), t.get('shop'), t.get('railway')
    if t.get('place') in PLACE: return PLACE[t.get('place')]
    if r in ('station', 'halt') or t.get('public_transport') == 'station' and r: return 4, 12
    if t.get('highway') == 'traffic_signals': return 5, 16
    if t.get('highway') in ('services', 'rest_area'): return 15, 12
    if s == 'convenience': return 6, 16
    if a == 'fuel': return 7, 15
    if a in ('hospital',): return 8, 14
    if a in ('clinic', 'doctors', 'dentist', 'pharmacy', 'nursing_home', 'social_facility'): return 8, 17
    if a in ('school', 'university', 'college'): return 9, 14
    if a == 'kindergarten': return 9, 16
    if t.get('leisure') in ('park', 'stadium', 'sports_centre', 'golf_course'): return 10, 15
    if a == 'place_of_worship': return 11, 16
    if s in ('supermarket', 'mall', 'department_store', 'doityourself'): return 12, 15
    if s: return 12, 17
    if a in FOOD: return 13, 17
    if a in PUBLIC: return 14, 16
    if a == 'parking': return 16, 17
    if t.get('tourism') in ('museum', 'attraction', 'hotel', 'zoo', 'aquarium', 'theme_park', 'motel'): return 17, 15
    if t.get('building') or t.get('office') or t.get('historic'): return 17, 17
def name(t, la, lo):
    n = t.get('name:ja') or t.get('name') or ''
    if t.get('shop') == 'convenience' or t.get('amenity') == 'fuel': n = n or t.get('brand:ja') or t.get('brand') or ''
    b = t.get('branch')
    if b and b not in n: n += ' ' + b
    k = label(t) if n else None
    if k and len(n) < 40 and (fl(la / F), fl(lo / F)) in CELL: names.append((la, lo, n, *k))

def main():
    keys = ['building', 'natural', 'waterway', 'landuse', 'leisure', 'amenity', 'shop', 'railway', 'highway', 'place', 'tourism', 'office', 'historic', 'public_transport']
    fp = osmium.FileProcessor(src).with_areas(osmium.filter.KeyFilter('building', 'natural', 'waterway', 'landuse', 'leisure', 'amenity', 'shop', 'tourism')).with_filter(osmium.filter.KeyFilter(*keys))
    for o in fp:
        t = o.tags; ty = o.type_str()
        if ty == 'n': name(t, o.location.lat, o.location.lon)
        elif ty == 'a':
            outer = [([(n.lon, n.lat) for n in r], [[(n.lon, n.lat) for n in i] for i in o.inner_rings(r)]) for r in o.outer_rings()]
            if not outer or not any(near(r) for r, _ in outer): continue
            r0 = outer[0][0]; la = sum(p[1] for p in r0[1:]) / (len(r0) - 1); lo = sum(p[0] for p in r0[1:]) / (len(r0) - 1)
            name(t, la, lo)
            if t.get('building') and t.get('building') != 'no' and t.get('location') != 'underground':
                for r, inn in outer:
                    # 面積が小さすぎる物（物置）は省く。12㎡
                    if area(r) < 1.2e-9: continue
                    if len(r) > 12: r = list(LineString(r).simplify(3e-6).coords)
                    r = r[:-1]
                    las = [p[1] for p in r]; los = [p[0] for p in r]
                    for a in range(fl(min(las) / F), fl(max(las) / F) + 1):
                        for b in range(fl(min(los) / F), fl(max(los) / F) + 1): put(fine, (a, b), F, UF, 5, [r] + [i[:-1] for i in inn])
                continue
            for k in ('natural', 'waterway', 'landuse', 'leisure', 'amenity'):
                kind = AREA.get((k, t.get(k)))
                if kind:
                    for r, inn in outer:
                        if len(r) > 3: fill(r, [i for i in inn if len(i) > 3], kind)
                    break
        elif ty == 'w':
            cs = [(n.lon, n.lat) for n in o.nodes if n.location.valid()]
            if len(cs) < 2: continue
            if t.get('natural') == 'coastline': coast.append(cs)
            if not near(cs): continue
            w, r, h = t.get('waterway'), t.get('railway'), t.get('highway')
            if w in ('river', 'canal') and not t.get('tunnel'): line(cs, 20)
            elif w in ('stream', 'drain', 'ditch') and not t.get('tunnel'): line(cs, 21, far=False)
            elif r in ('rail', 'light_rail', 'monorail', 'subway', 'narrow_gauge') and t.get('service') is None: line(cs, 23 if t.get('tunnel') not in (None, 'no') else 22)
            if h in ROAD: line(cs, ROAD[h], near=False)
    # 海：海岸線は左が陸。箱の枠とつないで、右側にある面を海にする
    if coast:
        cl = unary_union([LineString(c) for c in coast]); frame = box(*BOX)
        # 海岸線が箱の中で切れていると、海が陸に流れ込んで全部海になる（三重県の抜けたデータで一度なった）
        inner = frame.buffer(-.001); m = shapely.line_merge(cl)
        gap = [p for g in getattr(m, 'geoms', [m]) if not g.is_ring for p in (g.coords[0], g.coords[-1]) if inner.contains(shapely.Point(p))]
        assert not gap, f'海岸線が途中で切れている {gap[:4]}'
        faces = list(polygonize(unary_union([shapely.intersection(cl, frame), frame.boundary])))
        tree = shapely.STRtree(faces); vote = collections.Counter()
        for c in coast:
            for (x0, y0), (x1, y1) in zip(c, c[1:]):
                L = math.hypot(x1 - x0, y1 - y0)
                if L < 1e-5: continue
                mx, my, nx, ny = (x0 + x1) / 2, (y0 + y1) / 2, (y1 - y0) / L * 3e-6, -(x1 - x0) / L * 3e-6
                for s, v in ((1, 1), (-1, -1)):
                    for i in tree.query(shapely.Point(mx + nx * s, my + ny * s), predicate='within'): vote[i] += v
        sea = [f for i, f in enumerate(faces) if vote[i] > 0]
        for spot, px, py, want in [('名古屋駅', 136.8815, 35.1709, 0), ('稲沢', 136.813, 35.251, 0), ('桑名駅', 136.684, 35.066, 0), ('岡崎', 137.171, 34.918, 0), ('豊橋駅', 137.383, 34.763, 0),
                                 ('伊勢湾', 136.75, 34.85, 1), ('三河湾', 137.1, 34.75, 1),
                                 ('津', 136.505, 34.734, 0), ('尾鷲', 136.18, 34.075, 0), ('高山', 137.255, 36.14, 0), ('熊野灘', 136.55, 34.0, 1)]:
            if not frame.contains(shapely.Point(px, py)): continue
            assert any(f.contains(shapely.Point(px, py)) for f in sea) == bool(want), f'{spot} の海と陸が逆'
        for i, f in enumerate(faces):
            if vote[i] > 0: fill(list(f.exterior.coords), [list(q.coords) for q in f.interiors], 1); print('海', round(f.area * 10100, 1), 'km2')
main()
# 同じ名前が近くに重なる物（点と面の両方にある店）は1つにする
seen, uniq = {}, []
for n in sorted(names, key=lambda n: n[4]):
    k = (n[2], fl(n[0] / .002), fl(n[1] / .002))
    if any((k[0], k[1] + a, k[2] + b) in seen for a in (-1, 0, 1) for b in (-1, 0, 1)): continue
    seen[k] = 1; uniq.append(n)
uniq.sort(key=lambda n: (fl(n[0] / F), fl(n[1] / F), n[4]))
def write(pack):
    text, at, rec, ncell = bytearray(), {}, bytearray(), collections.OrderedDict()
    for la, lo, n, k, z in uniq:
        c = (fl(la / F), fl(lo / F))
        if CELL[c] != pack: continue
        b = n.encode()
        if n not in at: at[n] = len(text); text += b
        s = ncell.setdefault(c, [len(rec) // 16, 0]); s[1] += 1
        rec += struct.pack('<iiIHBB', round(la * 1e6), round(lo * 1e6), at[n], len(b), k, z)
    tab, bodies, cnt = bytearray(), [], []
    for g, has in ((fine, lambda k: CELL[k] == pack), (coarse, lambda k: pack in WIDE[k])):
        body = bytearray(); ks = [k for k in sorted(g) if has(k)]; cnt.append(len(ks))
        for k in ks: tab += struct.pack('<iiII', *k, len(body), len(g[k])); body += g[k]
        bodies.append(body)
    for k, (s, n) in ncell.items(): tab += struct.pack('<iiII', *k, s, n)
    o1 = 36 + len(tab); o2 = o1 + len(bodies[0]); o3 = o2 + len(bodies[1]); o4 = o3 + len(rec)
    data = b'MAP1' + struct.pack('<8I', *cnt, len(ncell), len(rec) // 16, o1, o2, o3, o4) + tab + bodies[0] + bodies[1] + rec + text
    open(f'{out}/{pack}-map.bin', 'wb').write(data)
    print(pack, 'MB', round(len(data) / 1e6, 1), '細かい', round(len(bodies[0]) / 1e6, 1), '粗い', round(len(bodies[1]) / 1e6, 1), '名前', len(rec) // 16)
for k in packs: write(k)
print(sorted(stat.items())); print(sorted(collections.Counter(n[3] for n in uniq).items()))
