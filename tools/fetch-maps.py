#!/usr/bin/env python3
"""ダウンロード用の岐阜・三重の地図を取って、開いて、テストで使える形にする（計算のテスト用。アプリには入れない）
  python3 tools/fetch-maps.py 置くフォルダ"""
import hashlib, json, os, subprocess, sys, zlib
BASE = 'https://github.com/katsu1007/michi-navi/releases/download/maps/'      # アプリと同じ所から取る
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
subprocess.run(['curl', '-sSLf', '--retry', '3', '-o', f'{out}/regions.json', BASE + 'regions.json'], check=True)
for r in json.load(open(f'{out}/regions.json'))['regions']:
    for f in r['files']:
        subprocess.run(['curl', '-sSLf', '--retry', '3', '-o', f"{out}/{f['file']}", BASE + f['file']], check=True)
        d = zlib.decompress(open(f"{out}/{f['file']}", 'rb').read(), -15); os.remove(f"{out}/{f['file']}")
        assert len(d) == f['raw'] and hashlib.sha256(d).hexdigest() == f['sha256'], f
        open(f"{out}/{r['id']}-{f['kind']}.bin", 'wb').write(d); print(r['name'], f['kind'], len(d))
