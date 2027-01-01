import SwiftUI
import UniformTypeIdentifiers

struct SettingsSheet: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var search: SearchModel
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var regions: RegionStore
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    @State private var picking = false
    @State private var packNote: String?
    @State private var voices = Voice.list()
    @Environment(\.scenePhase) private var scene

    var body: some View {
        NavigationStack {
            Form {
                Section("自分のしるし") {
                    HStack(spacing: 8) {
                        ForEach(PuckArt.all, id: \.id) { i in
                            Button { prefs.icon = i.id } label: {
                                VStack(spacing: 4) {
                                    Image(uiImage: PuckArt.image(i.id))
                                    Text(i.name).font(.footnote.weight(prefs.icon == i.id ? .bold : .regular))
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(prefs.icon == i.id ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(prefs.icon == i.id ? .isSelected : [])
                        }
                    }
                }
                Section {
                    Toggle("声で案内する", isOn: $prefs.voice)
                    if !prefs.packName.isEmpty {
                        Picker("話し方", selection: $prefs.usePack) {
                            Text("ふつう").tag(false); Text(prefs.packName).tag(true)
                        }
                    }
                    Picker("声", selection: $prefs.voiceId) {
                        Text("自動").tag("")
                        ForEach(voices, id: \.identifier) { v in Text(Voice.name(v)).tag(v.identifier) }
                    }
                    Picker("声の速さ", selection: $prefs.voiceRate) {
                        Text("ゆっくり").tag(0.85); Text("ふつう").tag(1.0); Text("速い").tag(1.12)
                    }
                    Picker("声の大きさ", selection: $prefs.voiceBoost) {
                        Text("ふつう").tag(1.0); Text("大きい").tag(2.8); Text("とても大きい").tag(5.0)
                    }
                    Toggle("話す間は音楽を小さくする", isOn: $prefs.duck)
                    Button("声を試す") { nav.tryVoice() }.disabled(!prefs.voice)
                    if prefs.usePack, prefs.packChat {
                        Picker("走行中のひとりごと", selection: $prefs.chatEvery) {
                            Text("なし").tag(0.0); Text("ときどき").tag(240.0); Text("しょっちゅう").tag(60.0)
                        }
                        Button("ひとりごとを聞く") { nav.tryChatter() }.disabled(!prefs.voice)
                    }
                    Button(prefs.packName.isEmpty ? "録音した声を読み込む" : "録音した声を入れ替える") { picking = true }
                    HStack {
                        Text("コピーした声を入れる")
                        Spacer()
                        PasteButton(supportedContentTypes: [.wav]) { paste($0) }.labelStyle(.titleOnly)
                    }
                    if prefs.packOwn {
                        Button("録音した声を消す", role: .destructive) { nav.dropVoice(); packNote = nil }
                    }
                    if let n = packNote { Text(n).font(.footnote).foregroundStyle(.secondary) }
                    if prefs.plainVoice {
                        Text("この声は、アプリで大きくできませんでした。「声」で、ほかの声を選んでください。").font(.footnote).foregroundStyle(.orange)
                    }
                    if !voices.contains(where: { $0.quality != .default || Voice.liked($0) }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("もっと自然な声にする").font(.subheadline.weight(.semibold))
                            Text("今は、iPhone に初めから入っている軽い声だけです。iPhone の「設定」→「アクセシビリティ」→ 読み上げの項目 →「声」→「日本語」で、「拡張」か「プレミアム」と付いた声をダウンロードすると、ここで使えます。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("寄っておく車線を出す", isOn: $prefs.lanes)
                    Toggle("制限速度を出す", isOn: $prefs.limit)
                    Toggle("オービスを知らせる", isOn: $prefs.camera)
                    if !nav.cams.book.gone.isEmpty { Button("消したオービスを元に戻す（\(nav.cams.book.gone.count)）") { nav.cams.bringBack() } }
                    Toggle("有料道路を使わない", isOn: $prefs.avoidTolls)
                    Toggle("高速道路を使わない", isOn: $prefs.avoidHighways)
                    Toggle("いつも北を上にする", isOn: $prefs.northUp)
                } header: { Text("案内") } footer: {
                    Text("オービスは愛知・岐阜・三重です。車線と制限速度は、「オフラインの地図」に入っている県だけ出ます。みんなで作っている地図のデータなので、抜けや古い所があります。車線は、右に曲がる時は右側、左に曲がる時は左側をお知らせします（どの車線が右折専用かまでは、ほとんどの道で分かりません）。実際の標識に従ってください。移動式のオービスは入っていません。無い所は、走っている時に横のカメラのボタンを押すか、地図を長く押すと足せます。足した物は、地図の印を押すと消せます。")
                }
                Section {
                    NavigationLink { RegionsPage() } label: {
                        LabeledContent("オフラインの地図") { Text((["愛知県"] + regions.installed.map(\.name)).joined(separator: "・")) }
                    }
                } footer: {
                    Text("電波が無い所では、スマホの中に入っている地図・検索・道案内に自動で切り替わります。その間は、渋滞と天気は出ません。ほかの県は、ここから入れられます。")
                }
                Section {
                    Picker("画面の色", selection: $prefs.look) {
                        Text("自動").tag("auto"); Text("明るい").tag("light"); Text("暗い").tag("dark")
                    }
                    Toggle("いつも自前の地図を使う", isOn: $prefs.ownMap)
                    Toggle("航空写真", isOn: $prefs.photo)
                    Toggle("渋滞", isOn: $prefs.traffic)
                    Toggle("番地（愛知・岐阜・三重）", isOn: $prefs.banchi)
                    Toggle("オービスの印", isOn: $prefs.showCams)
                    Toggle("料金所の印（愛知・岐阜・三重）", isOn: $prefs.showTolls)
                    Toggle("天気", isOn: $prefs.weather)
                } header: { Text("地図") } footer: {
                    Text("番地は、地図を大きく拡大すると出ます。「33-5」の形は土地の番号で、家の住所と違うことがあります。「10〜13・25」の形は、近くの番地をまとめたものです。")
                }
                Section {
                    Button("履歴をすべて消す", role: .destructive) { asking = true }
                        .disabled(search.recent.isEmpty && search.words.isEmpty)
                        .confirmationDialog("検索した言葉と、見た場所の履歴を消します。", isPresented: $asking, titleVisibility: .visible) {
                            Button("すべて消す", role: .destructive) { search.forgetAll() }
                        }
                }
                Section("地図のデータについて") {
                    Text("""
                    土地の番号：「登記所備付地図データ」（法務省）を（一社）社会基盤情報流通推進協議会が変換したデータ（CC BY 4.0・2026年）を加工して作成
                    https://www.geospatial.jp/ckan/organization/moj-mapdata

                    まとめた番地：「街区レベル位置参照情報」国土交通省（2025年・21_2025.csv・23_2025.csv・24_2025.csv）を加工して作成

                    自前の地図・道・制限速度・オービス・料金所：© OpenStreetMap contributors（ODbL）
                    https://www.openstreetmap.org/copyright

                    天気：Open-Meteo.com（CC BY 4.0）。現在地と行き先を約10kmに丸めて送ります。
                    """)
                    .font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("バージョン", value: "\(info("CFBundleShortVersionString"))（\(info("CFBundleVersion"))）")
                }
            }
            .navigationTitle("設定").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
        }
        .preferredColorScheme(prefs.scheme)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.wav, .audio]) { r in
            guard case let .success(u) = r else { return }
            take(u)
        }
        // 設定アプリで声を入れて戻って来た時
        .onChange(of: scene) { _, s in if s == .active { voices = Voice.list() } }
    }
    private func take(_ u: URL) {
        packNote = nav.loadVoice(u).map { "「\($0)」を読み込みました。録音に無い案内は、ふつうの声で話します。" } ?? "このファイルは使えませんでした。みちナビ用の声のファイルを選んでください。"
    }
    /// 「ファイル」でコピーした声を受け取る（ファイルを選ぶ画面で選べない時のため）
    private func paste(_ p: [NSItemProvider]) {
        let type = UTType.wav.identifier
        guard let p = p.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else { packNote = "コピーした声のファイルがありません。「ファイル」で声のファイルを長押しして「コピー」を選んでから、もう一度押してください。"; return }
        p.loadFileRepresentation(forTypeIdentifier: type) { u, _ in
            // 渡されたファイルは、この後すぐ消えるので写しておく
            let t = FileManager.default.temporaryDirectory.appendingPathComponent("haru-\(UUID().uuidString).wav")
            let ok = u.map { (try? FileManager.default.copyItem(at: $0, to: t)) != nil } ?? false
            DispatchQueue.main.async {
                if ok { take(t); try? FileManager.default.removeItem(at: t) } else { packNote = "コピーした声を受け取れませんでした。" }
            }
        }
    }
    private func info(_ k: String) -> String { Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "-" }
}
