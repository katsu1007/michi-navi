#!/usr/bin/env python3
"""録音の声のファイルを作る: make-voice.py 名前 出す.wav 録音1.wav 目次1.txt [録音2.wav 目次2.txt …]
目次は1行に1つ、録音の順番どおりに「印 <タブ> 言葉」（印は Core/VoicePack.swift の Cue.keys。使わない行は「-」）。
録音は、行と行の間が 0.6 秒以上空いた、16bit・モノラルの WAV。言葉の途中では切らない。
出来たファイルは公開のリポジトリに入れない（声を配ってよいか分からないため）。"""
import json, struct, sys, wave
import numpy as np

def load(f):
    w = wave.open(f)
    assert w.getnchannels() == 1 and w.getsampwidth() == 2, f
    return w.getframerate(), np.frombuffer(w.readframes(w.getnframes()), '<i2')

def lines(x, sr, want):
    h = sr // 100
    r = np.sqrt((x[:len(x) // h * h].reshape(-1, h).astype(float) ** 2).mean(1)) / 32768
    v = np.where(r >= max(.006, np.percentile(r, 10) * 2))[0]
    runs = [[v[0], v[0]]]
    for i in v[1:]:
        if i - runs[-1][1] > 20: runs.append([i, i])
        else: runs[-1][1] = i
    # 間の広い順に、行の数だけ分ける（行の中の「……」より、行の間の方が広い）
    gaps = sorted(range(1, len(runs)), key=lambda k: runs[k][0] - runs[k - 1][1], reverse=True)
    return h, runs, gaps, want

name, out, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
body, clips, rate = [], [], None
for f, t in zip(rest[::2], rest[1::2]):
    sr, x = load(f)
    assert rate in (None, sr); rate = sr
    rows = [l.rstrip('\n').split('\t') for l in open(t) if l.strip()]
    h, runs, gaps, _ = lines(x, sr, len(rows))
    # 目次に「=3」とある行は、その行の中の広い間を3つに数える（切らずに1つにする）
    parts = [int(r[2]) if len(r) > 2 and r[2][0] != '@' else 1 for r in rows]
    cut = sorted(gaps[:sum(parts) - 1])
    # 行の間が詰まっている録音は、3つ目の欄に「@始まりの秒」を書いて、切る所を決める
    if rows[0][2:] and rows[0][2][0] == '@':
        at = [round(float(r[2][1:]) * 100) for r in rows]
        cut = [min(range(len(runs)), key=lambda i: abs(runs[i][0] - t)) for t in at[1:]]
        assert all(abs(runs[c][0] - t) <= 3 for c, t in zip(cut, at[1:])), '切る所に声の始まりが無い'
        parts = [1] * len(rows)
    seg = [(runs[a][0], runs[b - 1][1]) for a, b in zip([0] + cut, cut + [len(runs)])]
    assert len(seg) == sum(parts), (len(seg), sum(parts))
    k = 0
    for (key, text, *_), n in zip(rows, parts):
        a, b = max(0, seg[k][0] * h - sr // 25), min(len(x), (seg[k + n - 1][1] + 1) * h + sr // 8); k += n
        y = x[a:b].astype(float); p, q = sr // 125, sr // 20
        y[:p] *= np.linspace(0, 1, p); y[-q:] *= np.linspace(1, 0, q)
        print(f'{key}\t{len(y) / sr:.2f}秒\t{text}')
        if key == '-': continue
        at = sum(map(len, body)); body += [y.round().astype('<i2'), np.zeros(sr // 20, '<i2')]
        clips.append({'key': key, 'from': at, 'count': len(y)})
pcm = np.concatenate(body).tobytes()
j = json.dumps({'name': name, 'clips': clips}, ensure_ascii=False).encode(); j += b' ' * (len(j) % 2)
fmt = struct.pack('<4sIHHIIHH', b'fmt ', 16, 1, 1, rate, rate * 2, 2, 16)
rest = fmt + struct.pack('<4sI', b'data', len(pcm)) + pcm + struct.pack('<4sI', b'koe ', len(j)) + j
open(out, 'wb').write(struct.pack('<4sI4s', b'RIFF', 4 + len(rest), b'WAVE') + rest)
print(out, len(clips), '個')
