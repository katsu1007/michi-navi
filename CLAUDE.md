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
- 検索の履歴を残す／場所を選んだら、合っているか確かめてから「出発」／設定のボタン／お気に入り（自宅・職場・行ってみたい・お気に入り。`SavedModel.swift`）／「ペリカン」（Pelican: Automotive assistant）の**メニューの並べ方**を参考に（下に丸いメニュー、メーターと地図の切り替え。丸写しはしない）

## 作り方
- main に push すると GitHub Actions が計算のテスト。コミットの文に `[画面]` で画面を撮って release `shots` へ（`[画面:確認]` は行き先を確かめる画面だけ）、`[IPA]` で release `ipa-latest` へ。**IPA は、かつが「作って」と言うまで作らない**
- 非公開なので Mac の時間に限りがある。`[画面]` は見た目を変えた時だけ
- 出す前に `project.yml` の `CURRENT_PROJECT_VERSION` を上げる

## 道と地図のデータ（2026-12-28）

- 元は OpenStreetMap（ODbL。設定の画面に「© OpenStreetMap contributors」を出している）。`.github/workflows/osm.yml` が GitHub の ubuntu で作り、release「osm」に置く（`roads.bin.gz`・`map.bin.gz`・元の `tokai.osm.pbf`。Geofabrik の中部＋関西。**三重県は関西側**で、無いと海岸線が切れて陸まで海の色になる）。**大きいのでリポジトリには入れない**。組み立ての時に `tools/fetch-data.sh` が取ってくる。新しくしたい時は osm.yml を手で動かす
  - この作業場所からは download.geofabrik.de・overpass-api.de が途中で切れる（許可してあってもだめ）。release からは取れる
- `Core/Roads.swift`＝道（車線・制限速度・オービス・曲がれない所）、`Core/Router.swift`＝電波が無い時の道探し、`Core/MapData.swift`＝自前の地図と名前の検索、`Sources/OfflineMap.swift`＝それを描く
- **数えた結果（愛知のまわり）**：車線の矢印は道91万本のうち161本だけ＝**車線ごとの案内はできない**。車線の数は大きい道の6〜9割にある → 曲がる前に「右側・左側の車線へ」と出す（`RoadGuide.sides`）。制限速度は、駅から駅の24本のルートで走る道の58%。オービスは範囲全体で10か所（愛知は5か所くらい、岐阜も含む）。建物の形は249万棟
- **Apple のルートとの重なり**（`tools/check`）：24本・550km でほぼ100%。ルートの例は `.github/workflows/routes.yml` が release「routes」に置く（Mac で `-AppleLanguages "(ja)"` を付けないと英語で返る）
- **自前の道探し**（`tools/check-route`）：時間の見積もりは Apple の平均0.98倍（一番ずれた物で0.66〜1.25倍。街の中の渋滞は分からないので短く出る）。1回 0.02〜0.2秒（この作業場所で。iPhone では測っていない）
- 手元のテスト：公式の Swift（Docker の swift:6.1-noble を展開して chroot）で `swiftc Core/*.swift Tests/main.swift` が回る。画面のコードは Mac でしか組み立てられない
- 画面を撮る印：`[画面]`＝全部、`[画面:確認]`＝保存と行き先、`[画面:電波なし]`＝自前の地図だけ
- オービス：固定式は県警が場所を公表していない。移動式は県警が予定（町の名前まで）を PDF と X で公開している（アプリには入れていない）

## 画面の確かめ（2026-12-28）

- リポジトリは**公開**（かつが切り替えた。GitHub の Mac を無料で使うため）。秘密の物・個人の連絡先を入れない
- 新しい型の Mac（macos-15）は混んで借りられない事があるので、画面は `macos-15-intel` で撮る（遅い。待ち時間は shots.sh が倍にする）。`[画面:全部]` で電波なし＋普段をまとめて撮る
- 撮って見た：電波なしの地図（近く・遠く・暗い）と案内中、普段の案内中の制限速度・気温。落ちた記録なし
- **まだ見ていない**：電波なしの「ルートを選ぶ」画面（撮影が間に合わず真っ白）、寄っておく車線の表示と声、オービスの表示と声、実機・LiveContainer、本物の圏外での切り替え

## 実際に走ってもらって直した物（2026-12-29）

- **追尾しない（かつの写真）**：「N」（北が上）の時に、見る場所をいつも北へずらしていた。南へ走ると車が下の枠に隠れた → 進む方へずらす（`MapView.puckSync`）
- **声が小さい・音楽も小さくなる**：`Voice` は、いったん音にして `Core/Loud.swift` で大きくしてから鳴らす（約5倍）。音楽は小さくしないのが初め（設定で変えられる）。1文を終えたら `turn` を進める事（進めないと、短い文を2回言う）。最初の声は準備に数秒かかるので、行き先を見ている間に `warm()`
- 保存した場所の名前：一覧の「…」と、確かめる画面の保存ボタンから変えられる。`UITests/Taps.swift` が本当に押して確かめる（`[画面:直し]`。一覧の中のメニューは isHittable が false と言うので、場所で押す）
- まだ：確かめる画面で名前を変えても、地図の赤い印の名前は開き直すまで前のまま。音楽と一緒に鳴らした時の聞こえ方は、実機でしか分からない
- IPA はかつが「作って」と言ってから。今出ているのは build 5（この直しは入っていない）
