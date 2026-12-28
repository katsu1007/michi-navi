# みちナビ の引き継ぎ

- 持ち主は **かつ**（Claude は「くらちゃん」）。会話は関西弁のフランクな口調、**アプリの画面の文言は標準語**。専門用語は少なめに
- iPhone のナビアプリ（Swift・SwiftUI・Apple の地図）。LiveContainer に入れて使う。KAKU（katsu1007/kaku-estimate）とは別のアプリ
- 希望：検索は Google マップみたいに候補が出る／普段は Apple の地図みたいに使う／Yahoo! みたいに番地も出る

## ファイル
- `Core/`：画面に触らない計算（案内・番地）。`Tests/main.swift` で確かめる（Linux でも動く）
- `Sources/`：NavModel（現在地・ルート・案内）、SearchModel（候補と検索）、MapView（地図）、RootView（画面）、Voice（声）
- `Resources/banchi.bin`：番地。`tools/make-banchi.py` で作り直せる

## 分かっている事
- Apple のルートは「案内の文は、その区間の**終わり**で曲がる」形で来る。着く直前に歩きの区間が混ざる（`tools/probe.swift` で確かめた）
- 番号は2つ（`tools/make-numbers.py`）。`chiban.bin`＝法務省の地図の「33-5」の形（愛知県で約65万件。位置が入っている土地だけ：岡崎7.5%・稲沢4%・春日井24%など。大矢町は0）。無い所は `banchi.bin`＝国交省の街区ごとの点（枝番無し）。元のデータに位置が間違っている町があるので、町の場所ごとずれている時だけ外す。出典の表示が要る（設定画面）
- 住居表示の街区の番号と信号は、Apple の地図に元から出る
- 裏での案内：LiveContainer の Info.plist に location と audio がある（2026-12 に確かめた）ので、案内中だけ `allowsBackgroundLocationUpdates` を入れる。GitHub の Mac の画面では、別のアプリに切り替えても声が続いた。実機ではまだ確かめていない
- LiveContainer は `NSLocationDefaultAccuracyReduced` が入っていて「だいたいの場所」になりやすい → 画面で知らせる
- Yahoo!マップの開き方：`https://map.yahoo.co.jp/place?lat=&lon=&zoom=19`（公式のURL仕様）
- 天気は Open-Meteo（無料は商用でない時だけ）

## かつの希望（2026-12-28）
- **方針は「各マップの良いとこどり」**：Apple＝地図の見やすさ、Google＝候補の出る検索、Yahoo!＝番地、ペリカン＝メニュー。考え方だけ取り入れて、データや絵は写さない
- ペリカンの「ナビゲーションエンジン」の表を全部盛りにしたい：今の渋滞・いつもの混み具合（Apple のルートで済み）、車線の案内、OpenStreetMap、オフライン
- **オフライン（地図をダウンロードして使う）の案**：OpenStreetMap から、道・建物・名前を小さくまとめたデータを作る。Apple の地図の部品に `MKTileOverlay` で自分で描いた地図をかぶせ（今の画面・しるし・番地をそのまま使える）、道の探し方も自前で書く。Apple の地図はよそのアプリからは保存できない。データは GitHub の ubuntu で作る（この作業場所からは download.geofabrik.de が途中で切れる）
- オービスを載せたい：固定式は県警が場所を公表していない。OpenStreetMap（overpass-api.de）で数を確かめたかったが、2026-12-28 はつながらなかった。移動式は県警が予定（町の名前まで）を PDF と X で公開している
- 検索の履歴を残す／場所を選んだら、合っているか確かめてから「出発」／設定のボタン／お気に入り（自宅・職場・行ってみたい・お気に入り。`SavedModel.swift`）／「ペリカン」（Pelican: Automotive assistant）の**メニューの並べ方**を参考に（下に丸いメニュー、メーターと地図の切り替え。丸写しはしない）

## 作り方
- main に push すると GitHub Actions が計算のテスト。コミットの文に `[画面]` で画面を撮って release `shots` へ（`[画面:確認]` は行き先を確かめる画面だけ）、`[IPA]` で release `ipa-latest` へ。**IPA は、かつが「作って」と言うまで作らない**
- 非公開なので Mac の時間に限りがある。`[画面]` は見た目を変えた時だけ
- 出す前に `project.yml` の `CURRENT_PROJECT_VERSION` を上げる
