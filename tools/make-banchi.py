#!/usr/bin/env python3
"""番地のデータを作る。国土交通省「街区レベル位置参照情報」の zip → Resources/banchi.bin
使い方: python3 tools/make-banchi.py 23000-24.0a.zip Resources/banchi.bin
置き場: https://nlftp.mlit.go.jp/isj/dls/data/24.0a/23000-24.0a.zip（23＝愛知県）

形（リトルエンディアン）: "BAN1" u32マスの数 / マスごとに i32緯度 i32経度(0.01度) u32始まり u32点の数
  / 点: u16緯度 u16経度(マスの中の 1e-6度) u16番号の数 u16空き / u32番号...
住居表示の街区（フラグ1）は Apple の地図に元から番号が出るので入れない。同じ位置の番号は1つにまとめる。
"""
import collections, csv, io, struct, sys, zipfile
src, out = sys.argv[1:3]
z = zipfile.ZipFile(src)
name = next(n for n in z.namelist() if n.lower().endswith('.csv'))
rows = csv.DictReader(io.TextIOWrapper(z.open(name), 'cp932'))
cells = collections.defaultdict(lambda: collections.defaultdict(set))
skip = collections.Counter(); n = 0
for r in rows:
    if r['住居表示フラグ'] == '1': skip['住居表示'] += 1; continue
    if r['更新後履歴フラグ'] == '3': skip['無くなった番地'] += 1; continue
    s = r['街区符号・地番']
    if not (s.isascii() and s.isdigit()): skip['数字でない'] += 1; continue
    la, lo = round(float(r['緯度']) * 1e6), round(float(r['経度']) * 1e6)
    cells[(la // 10000, lo // 10000)][(la % 10000, lo % 10000)].add(int(s)); n += 1
head, body, pos = [], [], 8 + 16 * len(cells)
for k in sorted(cells):
    b = b''.join(struct.pack('<4H', a, o, len(v), 0) + struct.pack(f'<{len(v)}I', *sorted(v)) for (a, o), v in sorted(cells[k].items()))
    head.append(struct.pack('<iiII', *k, pos, len(cells[k]))); body.append(b); pos += len(b)
open(out, 'wb').write(b'BAN1' + struct.pack('<I', len(cells)) + b''.join(head + body))
pts = [v for c in cells.values() for v in c.values()]
print('番地', n, '位置', len(pts), '1つの位置に4つ以上', sum(len(v) > 3 for v in pts), '一番多い', max(map(len, pts)), 'マス', len(cells), '外した', dict(skip), 'MB', round(pos / 1e6, 1))
