"""OpenStreetMap に、車線・制限速度・オービスがどれだけ入っているか数える（愛知のまわり）"""
import collections, sys, osmium
from osmium.geom import haversine_distance
MAJOR = ['motorway', 'trunk', 'primary', 'secondary', 'tertiary', 'unclassified', 'residential']
def new(): return collections.defaultdict(collections.Counter)
class H(osmium.SimpleHandler):
    def __init__(s):
        super().__init__(); s.places = {'愛知のまわり': new(), '稲沢から15km': new()}; s.cam = []; s.rel = collections.Counter(); s.sig = 0; s.names = 0
    def node(s, n):
        h = n.tags.get('highway')
        if h == 'speed_camera': s.cam.append((round(n.location.lat, 5), round(n.location.lon, 5), n.timestamp.year, dict(n.tags)))
        if h == 'traffic_signals': s.sig += 1; s.names += 'name' in n.tags
    def relation(s, r):
        if r.tags.get('type') == 'enforcement': s.rel[r.tags.get('enforcement')] += 1
        if r.tags.get('type') == 'restriction': s.rel['曲がれない決まり'] += 1
    def way(s, w):
        h = (w.tags.get('highway') or '').replace('_link', '')
        if h not in MAJOR: return
        try: d = haversine_distance(w.nodes) / 1000; p = w.nodes[0].location
        except Exception: return
        t = w.tags
        near = abs(p.lat - 35.25) < .135 and abs(p.lon - 136.81) < .165
        for name, a in s.places.items():
            if name.startswith('稲沢') and not near: continue
            c = a[h]; c['km'] += d
            if 'lanes' in t: c['車線の数'] += d
            if any(k.startswith('turn:lanes') for k in (x.k for x in t)): c['車線の矢印'] += d
            if any(k.startswith('maxspeed') for k in (x.k for x in t)): c['制限速度'] += d
h = H(); h.apply_file(sys.argv[1], locations=True)
for n, a in h.places.items():
    print('==', n)
    for k in MAJOR:
        c = a[k]
        if c['km']: print(f"{k:13} {c['km']:8.0f}km", *(f"{x} {100 * c[x] / c['km']:.0f}%" for x in ('車線の数', '車線の矢印', '制限速度')))
print('信号', h.sig, '名前つき', h.names, '関係', dict(h.rel))
print('オービス', len(h.cam)); [print('CAM', *c) for c in h.cam]
