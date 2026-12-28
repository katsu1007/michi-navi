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
- 番地：法務省の地図は稲沢市で位置つきが約4%（大矢町は0）だったので、国交省の街区レベル位置参照情報を使う（愛知県・約195万件が約24万か所）。**建物ごとではなく街区ごとの点**。枝番は無い。出典の表示が要る
- 住居表示の街区の番号と信号は、Apple の地図に元から出る
- 画面を消している間の案内は入れていない（LiveContainer で落ちるおそれがある。`allowsBackgroundLocationUpdates` は確かめてから）。案内中は画面を消さない

## 作り方
- main に push すると GitHub Actions がテスト → IPA（release `ipa-latest`）。コミットの文に `[画面]` を入れると、画面も撮って release `shots` に置く
- 非公開なので Mac の時間に限りがある。`[画面]` は見た目を変えた時だけ
- 出す前に `project.yml` の `CURRENT_PROJECT_VERSION` を上げる
