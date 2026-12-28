import MapKit
import SwiftUI

extension TurnKind {
    var icon: String {
        switch self {
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .slightLeft: "arrow.up.left"
        case .slightRight: "arrow.up.right"
        case .keepLeft: "arrow.up.left"
        case .keepRight: "arrow.up.right"
        case .uturn: "arrow.uturn.down"
        case .straight: "arrow.up"
        case .arrive: "flag.checkered"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var search: SearchModel
    @State private var searching = false
    @State private var topH: CGFloat = 0
    @State private var bottomH: CGFloat = 0

    var body: some View {
        ZStack {
            MapView(nav: nav, search: search, insets: UIEdgeInsets(top: topH, left: 8, bottom: bottomH, right: 8))
                .ignoresSafeArea()
            VStack(spacing: 8) {
                VStack(spacing: 8) {
                    if nav.phase == .guide { GuideCard() }
                    if nav.denied {
                        Notice("現在地を使えません。設定アプリで、位置情報を許可してください。")
                    } else if let n = nav.notice, nav.phase != .choose {
                        Notice(n)
                    }
                }
                .background(HeightReader(value: $topH))
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    if nav.phase != .choose { SpeedView().padding(.bottom, 24) }   // 下に Apple の印と法律の字が出る
                    Spacer()
                    if nav.phase != .choose { SideButtons() }
                }
                Group {
                    switch nav.phase {
                    case .browse: BrowseBar(searching: $searching)
                    case .choose: ChoosePanel()
                    case .guide: GuideBar()
                    }
                }
                .background(HeightReader(value: $bottomH))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .sheet(isPresented: $searching) { SearchSheet() }
        #if DEBUG
        .task { await demo() }
        #endif
    }

    #if DEBUG
    /// 画面の確かめ用（GitHub の Mac だけ。配るアプリには入らない）
    private func demo() async {
        let e = ProcessInfo.processInfo.environment
        if let q = e["DEMO_SEARCH"] {
            try? await Task.sleep(for: .seconds(5))
            search.text = q
            searching = true
        }
        if let t = e["DEMO_TO"]?.split(separator: ",").compactMap({ Double($0) }), t.count == 2 {
            while nav.puck == nil { try? await Task.sleep(for: .seconds(1)) }
            nav.choose(Place(name: "名古屋駅", address: "愛知県名古屋市", lat: t[0], lon: t[1]))
            try? await Task.sleep(for: .seconds(14))
            if e["DEMO_GO"] != nil { nav.start() }
        }
    }
    #endif
}

private struct HeightReader: View {
    @Binding var value: CGFloat
    var body: some View {
        GeometryReader { g in
            Color.clear
                .onAppear { value = g.size.height }
                .onChange(of: g.size.height) { _, h in value = h }
        }
    }
}

private struct Notice: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: 走っている時

private struct GuideCard: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let g = nav.guide {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: g.next.kind.icon).font(.system(size: 38, weight: .bold)).frame(width: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NavText.shown(g.toNext)).font(.system(size: 34, weight: .bold)).monospacedDigit()
                        Text(g.next.text).font(.title3.weight(.semibold)).lineLimit(3).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                if let a = g.after, a.along - g.next.along < 400 {
                    HStack(spacing: 8) {
                        Text("その先")
                        Image(systemName: a.kind.icon)
                        Text(a.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.white.opacity(0.14))
                }
            } else {
                Text("現在地を確かめています").font(.title3.weight(.semibold)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.05, green: 0.27, blue: 0.40))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(radius: 4, y: 2)
        .accessibilityElement(children: .combine)
    }
}

private struct GuideBar: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        HStack(spacing: 0) {
            if let g = nav.guide, let a = nav.arrival {
                let min = max(1, Int((a.timeIntervalSinceNow / 60).rounded()))
                cell(a.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "ja_JP"))), "到着")
                cell(min >= 60 ? "\(min / 60):\(String(format: "%02d", min % 60))" : "\(min)", min >= 60 ? "時間" : "分")
                cell(g.remaining >= 10_000 ? "\(Int((g.remaining / 1000).rounded()))" : String(format: "%.1f", g.remaining / 1000), "km")
            } else { Spacer() }
            Button { nav.stop() } label: {
                Text("終了").font(.headline).foregroundStyle(.white).padding(.horizontal, 20).frame(height: 52)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
    private func cell(_ a: String, _ b: String) -> some View {
        VStack(spacing: 0) {
            Text(a).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(b).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct SpeedView: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        VStack(spacing: -2) {
            Text("\(nav.speedKmh)").font(.title.bold()).monospacedDigit()
            Text("km/h").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: 66, height: 66)
        .background(.regularMaterial, in: Circle())
        .accessibilityElement(children: .combine)
    }
}

private struct SideButtons: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        VStack(spacing: 10) {
            round(nav.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill", nav.voiceOn ? "声の案内を消す" : "声の案内を出す") { nav.voiceOn.toggle() }
            if nav.phase == .browse {
                round(nav.banchiOn ? "number.circle.fill" : "number.circle", nav.banchiOn ? "番地を消す" : "番地を出す") { nav.banchiOn.toggle() }
            }
            round(nav.northUp ? "n.circle" : "location.north.line.fill", nav.northUp ? "進む向きを上にする" : "北を上にする") { nav.northUp.toggle(); nav.follow = true }
            round(nav.follow ? "location.fill" : "location", "現在地に戻る") { nav.follow = true }
        }
    }
    private func round(_ icon: String, _ label: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: icon).font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                .background(.regularMaterial, in: Circle())
        }
        .tint(.primary)
        .accessibilityLabel(label)
    }
}

// MARK: 探す

private struct BrowseBar: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var search: SearchModel
    @Binding var searching: Bool
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { searching = true } label: {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text(search.results.isEmpty ? "行き先を探す" : "\(search.results.count)件見つかりました")
                        Spacer()
                    }
                    .font(.title3.weight(.medium)).frame(height: 52).contentShape(Rectangle())
                }
                .tint(.primary)
                if !search.results.isEmpty {
                    Button { search.clear(); nav.follow = true } label: { Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44, height: 44) }
                        .tint(.secondary).accessibilityLabel("検索を消す")
                }
            }
            .padding(.horizontal, 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            ScrollView(.horizontal, showsIndicators: false) { CategoryRow() }
        }
    }
}

private struct CategoryRow: View {
    @EnvironmentObject var search: SearchModel
    var body: some View {
        HStack(spacing: 8) {
            ForEach(QuickCategory.all) { q in
                Button { Task { await search.near(q) } } label: {
                    Label(q.id, systemImage: q.icon).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(.regularMaterial, in: Capsule())
                }
                .tint(.primary)
            }
        }
    }
}

struct SearchSheet: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var search: SearchModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Bool

    var body: some View {
        NavigationStack {
            List {
                if let m = search.message { Text(m).foregroundStyle(.secondary) }
                if search.busy { HStack { ProgressView(); Text("探しています") } }
                if !search.results.isEmpty {
                    ForEach(search.results) { p in row(p, "mappin.circle.fill") }
                } else if search.text.isEmpty {
                    if !search.recent.isEmpty {
                        Section("最近の行き先") {
                            ForEach(search.recent) { p in
                                row(p, "clock").swipeActions { Button("消す", role: .destructive) { search.forget(p) } }
                            }
                        }
                    }
                    Section("番地について") {
                        Text("地図を大きく拡大すると、番地が出ます（愛知県だけ）。近くの番地をまとめて出すので、建物の位置とは少しずれます。\n出典：「街区レベル位置参照情報」国土交通省（2025年・23_2025.csv）を加工して作成")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(search.hints, id: \.self) { h in
                        Button {
                            Task { if let p = await search.pick(h) { go(p) } }
                        } label: {
                            line(h.subtitle == "近くを検索" ? "magnifyingglass" : "mappin", marked(h), h.subtitle, nil)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("お店の名前・住所", text: $search.text)
                        .focused($focus).submitLabel(.search).autocorrectionDisabled()
                        .onSubmit { Task { if let p = await search.submit() { go(p) } } }
                    if !search.text.isEmpty {
                        Button { search.clear(); focus = true } label: { Image(systemName: "xmark.circle.fill").frame(width: 36, height: 44) }
                            .tint(.secondary).accessibilityLabel("消す")
                    }
                }
                .font(.title3)
                .padding(.horizontal, 14).frame(height: 52)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.background)
            }
            .navigationTitle("行き先を探す").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
        .onAppear { focus = search.results.isEmpty }
    }

    private func go(_ p: Place) { dismiss(); nav.choose(p) }

    private func row(_ p: Place, _ icon: String) -> some View {
        let d = nav.puck.map { GeoPoint($0.coordinate).distance(to: GeoPoint(p.coordinate)) }
        return Button { go(p) } label: { line(icon, AttributedString(p.name), p.address, d.map(NavText.shown)) }
    }
    private func line(_ icon: String, _ title: AttributedString, _ sub: String, _ right: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(Color.secondary) }
            }
            Spacer(minLength: 0)
            if let r = right { Text(r).font(.subheadline).foregroundStyle(Color.secondary).monospacedDigit() }
        }
        .padding(.vertical, 4).contentShape(Rectangle())
    }
    /// 打った字と同じ所を太くする
    private func marked(_ h: MKLocalSearchCompletion) -> AttributedString {
        let s = NSMutableAttributedString(string: h.title)
        var a = AttributedString(s)
        for v in h.titleHighlightRanges {
            if let r = Range(v.rangeValue, in: h.title), let x = Range(r, in: a) { a[x].font = .body.bold() }
        }
        return a
    }
}

// MARK: ルートを選ぶ

private struct ChoosePanel: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(nav.target?.name ?? "").font(.title2.bold()).lineLimit(2)
                    if let a = nav.target?.address, !a.isEmpty { Text(a).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { nav.cancel() } label: { Image(systemName: "xmark.circle.fill").font(.title).frame(width: 44, height: 44) }
                    .tint(.secondary).accessibilityLabel("やめる")
            }
            if nav.loading { HStack { ProgressView(); Text("ルートを調べています") }.frame(height: 60) }
            if let n = nav.notice {
                HStack {
                    Text(n)
                    Spacer()
                    Button("もう一度") { if let t = nav.target { nav.choose(t) } }.buttonStyle(.bordered)
                }
            }
            ForEach(nav.choices) { c in
                Button { nav.chosen = c.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(time(c.time)).font(.title3.bold())
                            Text(c.name).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(NavText.shown(c.distance)).monospacedDigit()
                            Text(c.tolls ? "有料道路あり" : "無料").font(.subheadline).foregroundStyle(c.tolls ? Color.orange : Color.secondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(nav.chosen == c.id ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .tint(.primary)
                .accessibilityAddTraits(nav.chosen == c.id ? .isSelected : [])
            }
            Toggle("有料道路を使わない", isOn: $nav.avoidTolls)
            Button { nav.start() } label: {
                Text("案内を始める").font(.title3.bold()).frame(maxWidth: .infinity).frame(height: 52)
            }
            .buttonStyle(.borderedProminent)
            .disabled(nav.route == nil)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }
    private func time(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m >= 60 ? "\(m / 60)時間\(m % 60)分" : "\(m)分"
    }
}
