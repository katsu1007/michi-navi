#!/usr/bin/env python3
"""0.01度のマスごとに、どの地域のデータに入れるかを決める
  python3 tools/make-cells.py admin.osm.pbf cells.json   （県の境界だけを抜き出した物。osm.yml）
愛知＝アプリに初めから入れる四角（愛知県のまわり）。残りを県の形（OpenStreetMap の境界）で分ける。県境の外側も約3kmは入れる。
地域を増やす時は PREF に足し、osm.yml の切り出す四角を広げる
"""
import json, sys, osmium, shapely
from shapely.geometry import Point, Polygon
BOX = (3455, 3543, 13666, 13784)         # 緯度・経度の 0.01度の番号（終わりは入らない）
PREF = {'岐阜県': 'gifu', '三重県': 'mie'}
def main(src, out):
    shape = {}
    for o in osmium.FileProcessor(src).with_areas(osmium.filter.TagFilter(('admin_level', '4'))).with_filter(osmium.filter.TagFilter(('admin_level', '4'))):
        if o.type_str() == 'a' and (o.tags.get('name:ja') or o.tags.get('name')) in PREF:
            k = PREF[o.tags.get('name:ja') or o.tags.get('name')]
            shape[k] = shapely.union_all([Polygon([(n.lon, n.lat) for n in r]).buffer(0) for r in o.outer_rings()])
    assert set(shape) == set(PREF.values()), f'県の形が足りない {list(shape)}'
    cells = {'aichi': [[a, b] for a in range(*BOX[:2]) for b in range(*BOX[2:])]}
    for s in shape.values(): shapely.prepare(s)
    x0, y0, x1, y1 = shapely.union_all(list(shape.values())).bounds
    for a in range(int(y0 * 100) - 4, int(y1 * 100) + 5):
        for b in range(int(x0 * 100) - 4, int(x1 * 100) + 5):
            if BOX[0] <= a < BOX[1] and BOX[2] <= b < BOX[3]: continue
            p = Point((b + .5) / 100, (a + .5) / 100); d, k = min((s.distance(p), k) for k, s in shape.items())
            if d < .03: cells.setdefault(k, []).append([a, b])
    json.dump(cells, open(out, 'w')); print({k: len(v) for k, v in cells.items()})
if __name__ == '__main__': main(*sys.argv[1:3])
