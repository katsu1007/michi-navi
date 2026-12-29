#!/usr/bin/env python3
"""地域ごとのデータを、アプリがダウンロードする形にする
  python3 tools/pack-maps.py データのフォルダ 出すフォルダ 日付
小さくした物（zlib の raw deflate）と、一覧 regions.json（大きさ・確かめの SHA-256）を作る。release「maps」に置く
アプリに初めから入っている愛知は入れない。形を変えたら FORMAT を上げる（Core/Regions.swift と同じ数にする）
"""
import hashlib, json, os, sys, zlib
FORMAT = 1
NAMES = {'gifu': '岐阜県', 'mie': '三重県'}
src, out, day = sys.argv[1:4]; L = []
for k, n in NAMES.items():
    F = []
    for kind in ('map', 'roads'):
        d = open(f'{src}/{k}-{kind}.bin', 'rb').read(); c = zlib.compressobj(9, zlib.DEFLATED, -15); z = c.compress(d) + c.flush()
        f = f'{k}-{kind}-{day}.z'; open(os.path.join(out, f), 'wb').write(z)
        F.append({'kind': kind, 'file': f, 'size': len(z), 'raw': len(d), 'sha256': hashlib.sha256(d).hexdigest()})
    L.append({'id': k, 'name': n, 'files': F}); print(n, [(x['kind'], round(x['size'] / 1e6, 1), round(x['raw'] / 1e6, 1)) for x in F])
json.dump({'format': FORMAT, 'date': day, 'regions': L}, open(os.path.join(out, 'regions.json'), 'w'), ensure_ascii=False, indent=1)
