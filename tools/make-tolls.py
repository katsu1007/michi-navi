#!/usr/bin/env python3
"""料金所の場所をまとめる（地図に出す印）
  python3 tools/make-tolls.py wide.osm.pbf cells.json Resources/tolls.json
車線ごとの印を、300m 以内は1つの料金所にまとめる。駐車場の入口などの道の物は入れない
"""
import collections, json, math, sys, unicodedata, osmium
ROAD = {'motorway', 'motorway_link', 'trunk', 'trunk_link', 'primary', 'primary_link', 'secondary', 'secondary_link', 'tertiary', 'tertiary_link', 'unclassified'}
def main(src, cells, out):
    ok = {tuple(c) for v in json.load(open(cells)).values() for c in v}
    at = {}
    for o in osmium.FileProcessor(src, osmium.osm.NODE).with_filter(osmium.filter.TagFilter(('barrier', 'toll_booth'))):
        if (math.floor(o.lat * 100), math.floor(o.lon * 100)) in ok: at[o.id] = (o.lat, o.lon, o.tags.get('name:ja') or o.tags.get('name') or '')
    on = set()
    for w in osmium.FileProcessor(src, osmium.osm.WAY).with_filter(osmium.filter.KeyFilter('highway')):
        if w.tags['highway'] in ROAD or w.tags.get('toll') == 'yes': on.update(n.ref for n in w.nodes if n.ref in at)
    left, sets = sorted(on), []
    def near(a, b): return math.hypot((a[0] - b[0]) * 111000, (a[1] - b[1]) * 91000) < 300
    while left:
        g = [left.pop(0)]
        for a in g:
            for b in [b for b in left if near(at[a], at[b])]: g.append(b); left.remove(b)
        sets.append([at[i] for i in g])
    r = []
    for g in sets:
        n = collections.Counter(unicodedata.normalize('NFKC', x[2]).strip() for x in g if x[2] and '円' not in x[2])
        r.append([round(sum(x[0] for x in g) / len(g), 5), round(sum(x[1] for x in g) / len(g), 5), n.most_common(1)[0][0] if n else ''])
    r.sort()
    json.dump(r, open(out, 'w'), ensure_ascii=False, separators=(',', ':'))
    print('車線', len(at), '道の上', len(on), '料金所', len(r), '名前あり', sum(bool(x[2]) for x in r)); print(r[:200])
if __name__ == '__main__': main(*sys.argv[1:4])
