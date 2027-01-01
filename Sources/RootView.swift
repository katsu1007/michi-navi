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
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var search: SearchModel
    @EnvironmentObject var saved: SavedModel
    @State private var keeping = false
    @State private var searching = false
    @State private var setting = false
    @State private var history = false
    @State private var meter = false
    @State private var topH: CGFloat = 0
    @State private var bottomH: CGFloat = 0
    @State private var guideLeft: CGFloat = 8

    var body: some View {
        ZStack {
            MapView(nav: nav, search: search, prefs: prefs, saved: saved, insets: UIEdgeInsets(
                // 案内中は、お知らせや車線が増えても車の場所を変えない（下の枠に隠れるため）
                top: nav.phase == .guide ? min(topH, 130) : topH,
                left: nav.phase == .guide && !meter ? guideLeft : 8, bottom: bottomH, right: 8))
                .ignoresSafeArea()
            if meter, nav.phase == .browse || nav.phase == .guide { MeterView() }
            if nav.phase == .guide && !meter {
                GeometryReader { proxy in
                    let layout = DriveLayout(proxy.size)
                    drive(layout)
                        .onAppear { applyMargins(layout) }
                        .onChange(of: proxy.size) { _, size in applyMargins(DriveLayout(size)) }
                }
            } else {
                standardControls
            }
        }
        .sheet(isPresented: $searching) { SearchSheet() }
        .sheet(isPresented: $setting) { SettingsSheet() }
        .sheet(isPresented: $keeping) { SavedSheet() }
        .sheet(isPresented: $history) { HistorySheet { searching = true } }
        .onChange(of: nav.phase) { _, p in if p == .place { meter = false } }
        .modifier(CameraAsk(cams: nav.cams))
        .preferredColorScheme(prefs.scheme)
        .onChange(of: prefs.voice) { nav.hush() }
        .onChange(of: prefs.avoidTolls) { nav.rulesChanged() }
        .onChange(of: prefs.avoidHighways) { nav.rulesChanged() }
        #if DEBUG
        .task { await demo() }
        #endif
    }

    private func applyMargins(_ layout: DriveLayout) {
        topH = layout.mapTop
        bottomH = layout.mapBottom
        guideLeft = layout.mapLeft
    }

    private var standardControls: some View {
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                if nav.phase == .guide { GuideCard(); GuideDetails() }
                mapNotices
            }
            .background(HeightReader(value: $topH))
            if nav.phase == .browse || nav.phase == .guide { HStack { Spacer(); WeatherChip() } }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if !meter, nav.phase == .browse || nav.phase == .guide { SpeedView().padding(.bottom, 24) }   // 下に Apple の印と法律の字が出る
                Spacer()
                if !meter, nav.phase == .browse || nav.phase == .guide { SideButtons() }
            }
            VStack(spacing: 8) {
                switch nav.phase {
                case .browse: BrowseBar(searching: $searching)
                case .place: PlacePanel()
                case .choose: ChoosePanel()
                case .guide: GuideBar()
                }
                if nav.phase == .browse || nav.phase == .guide {
                    MenuBar(meter: $meter, keep: { keeping = true }, history: { history = true }, setting: { setting = true })
                }
            }
            .background(HeightReader(value: $bottomH))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var mapNotices: some View {
        if nav.denied {
            Notice("現在地を使えません。設定アプリで、位置情報を許可してください。")
        } else if nav.rough {
            Notice("だいたいの場所しか届いていません。設定アプリで、このアプリ（LiveContainer で使う時は LiveContainer）の「位置情報」を開き、「正確な位置情報」をオンにしてください。")
        }
        if !nav.online { Notice("電波がありません。スマホの中の地図で案内します。") }
        if nav.guessing { Notice("現在地が届いていません。さっきの速さで進めています。") }
        if nav.outside { Notice("ここの地図は、スマホに入っていません。岐阜県と三重県は、電波のある所で、設定の「オフラインの地図」から入れられます。") }
        if let d = nav.cameraAhead { Notice("オービスの情報があります　\(NavText.shown(d))") }
        FreshCamera(cams: nav.cams)
        if let n = nav.notice, nav.phase == .browse || nav.phase == .guide {
            Notice(n)
        }
    }

    private func drive(_ layout: DriveLayout) -> some View {
        ZStack(alignment: .topLeading) {
            GuideCard(previewWidth: layout.previewWidth)
                .driveFrame(layout.turn)
            ViewThatFits(in: .vertical) {
                driveDetails.fixedSize(horizontal: false, vertical: true)
                ScrollView { driveDetails }.scrollBounceBehavior(.basedOnSize)
            }
            .driveFrame(layout.details)
            WeatherChip(compact: true).driveFrame(layout.weather, alignment: .topLeading)
            SpeedView(compact: true).driveFrame(layout.speed, alignment: .leading)
            SideButtons(compact: true).driveFrame(layout.tools)
            GuideBar(compact: true).driveFrame(layout.arrival)
            MenuBar(meter: $meter, keep: { keeping = true }, history: { history = true },
                    setting: { setting = true }, compact: true)
                .driveFrame(layout.menu)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var driveDetails: some View {
        VStack(spacing: 4) {
            mapNotices
            GuideDetails()
        }
    }

    #if DEBUG
    /// 画面の確かめ用（GitHub の Mac だけ。配るアプリには入らない）
    private func demo() async {
        let e = ProcessInfo.processInfo.environment
        if e["DEMO_OWN"] != nil { nav.demoOffline() }
        if let q = e["DEMO_SEARCH"] {
            try? await Task.sleep(for: .seconds(5))
            search.text = q
            searching = true
        }
        if e["DEMO_SET"] != nil { setting = true }
        if e["DEMO_SAVED"] != nil {
            // 公開の場所だけ。試し用
            saved.save(Place(name: "稲沢駅", address: "愛知県稲沢市駅前", lat: 35.2514, lon: 136.8222), .home)
            saved.save(Place(name: "名古屋駅", address: "愛知県名古屋市中村区", lat: 35.1709, lon: 136.8815), .work)
            saved.save(Place(name: "名古屋城", address: "愛知県名古屋市中区", lat: 35.1850, lon: 136.8997), .want)
            saved.save(Place(name: "小正中央公園", address: "愛知県稲沢市", lat: 35.2487, lon: 136.8121), .favorite)
            try? await Task.sleep(for: .seconds(9))
            keeping = true
            try? await Task.sleep(for: .seconds(6))
            keeping = false
            nav.show(saved.of(.home)[0].place)
        }
        if e["DEMO_NAME"] != nil {
            for s in saved.list { saved.remove(s) }
            saved.save(Place(name: "名古屋城", address: "愛知県名古屋市中区", lat: 35.1850, lon: 136.8997), .favorite)
            keeping = true
        }
        if e["DEMO_METER"] != nil { meter = true }
        if e["DEMO_HIST"] != nil { search.text = "コメダ"; _ = await search.submit(); search.clear(); history = true }
        if let t = e["DEMO_TO"]?.split(separator: ",").compactMap({ Double($0) }), t.count == 2 {
            while nav.puck == nil { try? await Task.sleep(for: .seconds(1)) }
            nav.show(Place(name: e["DEMO_TO_NAME"] ?? "名古屋駅", address: e["DEMO_TO_NAME"] == nil ? "愛知県名古屋市" : "", lat: t[0], lon: t[1]))
            try? await Task.sleep(for: .seconds(10))
            nav.openRoutes()
            try? await Task.sleep(for: .seconds(8))
            if e["DEMO_GO"] != nil { nav.start() }
        }
    }
    #endif
}

private extension View {
    func driveFrame(_ rect: CGRect, alignment: Alignment = .topLeading) -> some View {
        frame(width: rect.width, height: rect.height, alignment: alignment)
            .position(x: rect.midX, y: rect.midY)
    }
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

/// 足したばかりのオービス。間違えて押した時に取り消せる
private struct FreshCamera: View {
    @ObservedObject var cams: CameraModel
    var body: some View {
        if cams.fresh != nil {
            HStack {
                Text("ここにオービスを足しました").font(.subheadline.weight(.medium))
                Spacer()
                Button("取り消す") { cams.undo() }.font(.headline).buttonStyle(.bordered)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// 地図のオービスの印を押した時
private struct CameraAsk: ViewModifier {
    @ObservedObject var cams: CameraModel
    func body(content: Content) -> some View {
        content.confirmationDialog(cams.picked?.maybe == true ? "昔の情報のオービス" : cams.picked?.own == true ? "自分で足したオービス" : "オービス", isPresented: Binding(get: { cams.picked != nil }, set: { if !$0 { cams.picked = nil } }),
                                   titleVisibility: .visible, presenting: cams.picked) { c in
            if c.maybe == true { Button("今もあるので、声でも知らせる") { cams.trust(c) } }
            Button("このオービスを消す", role: .destructive) { cams.remove(c) }
            Button("閉じる", role: .cancel) {}
        } message: { c in
            Text(c.maybe == true ? "今もあるか確かめられていません。地図に出すだけで、声では知らせません。" : (c.high == true ? "高速道路に付いています。" : c.high == false ? "一般の道に付いています。" : "") + (c.heading == nil ? "どちら向きに走っていても知らせます。" : "片方の向きに走っている時だけ知らせます。"))
        }
    }
}

// MARK: 下のメニューとメーター

private struct MenuBar: View {
    @Binding var meter: Bool
    var keep: () -> Void
    var history: () -> Void
    var setting: () -> Void
    var compact = false
    var body: some View {
        if compact {
            HStack(spacing: 0) {
                item("star.fill", "保存", false, keep)
                item("clock.arrow.circlepath", "履歴", false, history)
                item("gearshape.fill", "設定", false, setting)
                item("speedometer", "メーター", meter) { meter = true }
                item("map.fill", "地図", !meter) { meter = false }
            }
            .background(.regularMaterial, in: Capsule())
        } else {
            regularMenu
        }
    }
    private var regularMenu: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                item("star.fill", "保存", false, keep)
                item("clock.arrow.circlepath", "履歴", false, history)
                item("gearshape.fill", "設定", false, setting)
            }
            .padding(4).background(.regularMaterial, in: Capsule())
            HStack(spacing: 0) {
                item("speedometer", "メーター", meter) { meter = true }
                item("map.fill", "地図", !meter) { meter = false }
            }
            .frame(width: 142)
            .padding(4).background(.regularMaterial, in: Capsule())
        }
    }
    private func item(_ icon: String, _ name: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.title3)
                Text(name).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(on ? Color.accentColor.opacity(0.16) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 地図の代わりに、速度を大きく出す
private struct MeterView: View {
    @EnvironmentObject var nav: NavModel
    private let top = 140.0
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            ZStack {
                ring(1).stroke(Color(.tertiarySystemFill), style: StrokeStyle(lineWidth: 18, lineCap: .round))
                ring(min(1, Double(nav.speedKmh) / top)).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                    .animation(.linear(duration: 0.8), value: nav.speedKmh)
                VStack(spacing: -6) {
                    Text("\(nav.speedKmh)").font(.system(size: 104, weight: .bold)).monospacedDigit()
                    Text("km/h").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 270, height: 270)
            .overlay(alignment: .bottom) { if nav.limit > 0 { LimitSign(limit: nav.limit) } }
            .accessibilityElement(children: .combine)
        }
    }
    private func ring(_ to: Double) -> some Shape { Circle().trim(from: 0, to: 0.75 * to).rotation(.degrees(135)) }
}

/// 見た場所と検索した言葉
private struct HistorySheet: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var search: SearchModel
    @Environment(\.dismiss) private var dismiss
    var again: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if search.recent.isEmpty && search.words.isEmpty { Text("まだ履歴はありません。").foregroundStyle(.secondary) }
                if !search.recent.isEmpty {
                    Section("最近見た場所") {
                        ForEach(search.recent) { p in
                            Button { dismiss(); nav.show(p) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).foregroundStyle(Color.primary)
                                    if !p.address.isEmpty { Text(p.address).font(.subheadline).foregroundStyle(Color.secondary) }
                                }
                            }
                            .disabled(nav.phase == .guide)
                            .swipeActions { Button("消す", role: .destructive) { search.forget(p) } }
                        }
                    }
                }
                if !search.words.isEmpty {
                    Section("検索した言葉") {
                        ForEach(search.words, id: \.self) { w in
                            Button {
                                search.text = w
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { again() }
                            } label: { Text(w).foregroundStyle(Color.primary) }
                                .disabled(nav.phase == .guide)
                                .swipeActions { Button("消す", role: .destructive) { search.forget(word: w) } }
                        }
                    }
                }
                if nav.phase == .guide { Text("案内を終了すると、ここから行き先を選べます。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("履歴").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
        }
    }
}

// MARK: 走っている時

private struct GuideCard: View {
    @EnvironmentObject var nav: NavModel
    @Environment(\.colorScheme) private var scheme
    var previewWidth: CGFloat = 150

    var body: some View {
        HStack(spacing: 9) {
            if let g = nav.guide {
                if g.showJunction, let plan = nav.route?.plan {
                    JunctionDiagram(plan: plan, update: g, roads: nav.roads,
                                    lanes: nav.lanes?.kind == g.next.kind ? nav.lanes : nil)
                        .id(g.next.along)
                        .id(nav.route?.id)
                        .frame(width: previewWidth, height: previewWidth * 0.58)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: g.next.kind.icon)
                            .font(.system(size: 25, weight: .heavy))
                            .foregroundStyle(scheme == .dark ? Color.mint : Color(red: 0, green: 0.42, blue: 0.34))
                        Text(g.turnDistance).font(.system(size: 34, weight: .bold)).monospacedDigit()
                    }
                    .lineLimit(1).minimumScaleFactor(0.55)
                    Text(g.next.text).font(.headline).lineLimit(2).minimumScaleFactor(0.72)
                        .accessibilityIdentifier(g.showJunction ? "junction.turn" : "guide.turn")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("現在地を確かめています").font(.headline).frame(maxWidth: .infinity)
            }
        }
        .padding(8)
        .background(scheme == .dark ? Color(red: 0.055, green: 0.085, blue: 0.13) : Color.white,
                    in: RoundedRectangle(cornerRadius: 19))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .accessibilityElement(children: .combine)
    }
}

private struct GuideDetails: View {
    @EnvironmentObject var nav: NavModel
    var body: some View {
        if let g = nav.guide {
            VStack(spacing: 0) {
                if let l = nav.lanes {
                    ViewThatFits(in: .horizontal) {
                        LaneRow(lanes: l, kind: l.kind)
                        ScrollView(.horizontal) { LaneRow(lanes: l, kind: l.kind) }
                    }
                }
                if let left = nav.side {
                    HStack(spacing: 8) {
                        Image(systemName: left ? "arrow.left.to.line" : "arrow.right.to.line")
                        Text(left ? "左側の車線へ" : "右側の車線へ")
                        Spacer(minLength: 0)
                    }
                    .font(.headline).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.22))
                }
                if let a = g.after, let distance = g.followingDistance {
                    HStack(spacing: 8) {
                        Text("その後 \(distance)").fixedSize()
                        Image(systemName: a.kind.icon)
                        Text(a.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.white.opacity(0.14))
                }
            }
            .foregroundStyle(.white)
            .background(Color(red: 0.05, green: 0.24, blue: 0.34), in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct GuideBar: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var prefs: Prefs
    var compact = false
    var body: some View {
        HStack(spacing: 0) {
            if let g = nav.guide, let a = nav.arrival {
                let min = max(1, Int((a.timeIntervalSinceNow / 60).rounded()))
                cell(a.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "ja_JP"))), "到着")
                cell(min >= 60 ? "\(min / 60):\(String(format: "%02d", min % 60))" : "\(min)", min >= 60 ? "時間" : "分")
                if g.remaining < 1000 {
                    cell(String(Int(g.remaining.rounded())), "m")
                } else {
                    cell(g.remaining >= 10_000 ? "\(Int((g.remaining / 1000).rounded()))" : String(format: "%.1f", g.remaining / 1000), "km")
                }
            } else { Spacer() }
            Button { nav.stop() } label: {
                Text("終了").font(.headline).foregroundStyle(.white).padding(.horizontal, compact ? 12 : 20).frame(height: compact ? 48 : 52)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(compact ? 8 : 10)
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
    @EnvironmentObject var prefs: Prefs
    var compact = false
    var body: some View {
        let stack = compact ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 6))
        stack {
            if nav.limit > 0 { LimitSign(limit: nav.limit) }
            VStack(spacing: -2) {
                Text("\(nav.speedKmh)").font(compact ? .title2.bold() : .title.bold()).monospacedDigit()
                Text("km/h").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: compact ? 54 : 66, height: compact ? 54 : 66)
            .background(.regularMaterial, in: Circle())
            .accessibilityElement(children: .combine)
        }
    }
}

private struct SideButtons: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var prefs: Prefs
    var compact = false
    var body: some View {
        VStack(spacing: compact ? 4 : 10) {
            round("camera.fill", "ここにオービスを足す") { nav.addCameraHere() }
            round(prefs.voice ? "speaker.wave.2.fill" : "speaker.slash.fill", prefs.voice ? "声の案内を消す" : "声の案内を出す") { prefs.voice.toggle() }
            round(prefs.northUp ? "n.circle" : "location.north.line.fill", prefs.northUp ? "進む向きを上にする" : "北を上にする") { prefs.northUp.toggle(); nav.follow = true }
            round(nav.follow ? "location.fill" : "location", "現在地に戻る") { nav.follow = true; nav.recenter += 1 }
        }
    }
    private func round(_ icon: String, _ label: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: icon).font(.title3.weight(.semibold)).frame(width: compact ? 46 : 52, height: compact ? 46 : 52)
                .background(.regularMaterial, in: Circle())
        }
        .tint(.primary)
        .accessibilityLabel(label)
    }
}

// MARK: 探す

private struct BrowseBar: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var prefs: Prefs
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
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var saved: SavedModel
    @EnvironmentObject var search: SearchModel
    var body: some View {
        HStack(spacing: 8) {
            // 家と職場はすぐ選べるように先頭へ（押しても確かめる画面が出るだけ）
            ForEach(saved.of(.home) + saved.of(.work)) { s in
                Button { nav.show(s.place) } label: {
                    Label { Text(s.kind.name) } icon: { Image(systemName: s.kind.icon).foregroundStyle(s.kind.color) }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(.regularMaterial, in: Capsule())
                }
                .tint(.primary)
            }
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
    @EnvironmentObject var prefs: Prefs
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
                        Section("最近見た場所") {
                            ForEach(search.recent) { p in
                                row(p, "clock").swipeActions { Button("消す", role: .destructive) { search.forget(p) } }
                            }
                        }
                    }
                    if !search.words.isEmpty {
                        Section("検索した言葉") {
                            ForEach(search.words, id: \.self) { w in
                                Button { search.text = w } label: { line("clock.arrow.circlepath", AttributedString(w), "", nil) }
                                    .swipeActions { Button("消す", role: .destructive) { search.forget(word: w) } }
                            }
                        }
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
        .onDisappear { search.halt() }
    }

    private func go(_ p: Place) { dismiss(); nav.show(p) }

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

private struct WeatherChip: View {
    @EnvironmentObject var nav: NavModel
    var compact = false
    var body: some View {
        if let h = nav.weatherHere {
            VStack(alignment: .trailing, spacing: 6) {
                one(h, "今いる所", nav.phase == .guide ? "今" : nil)
                if nav.phase == .guide, let t = nav.weatherThere { one(t, "着くころの行き先", "着くころ") }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
    private func one(_ w: Weather, _ at: String, _ label: String?) -> some View {
        HStack(spacing: 6) {
            if let l = label { Text(l).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            Image(systemName: w.icon).symbolRenderingMode(.hierarchical)
                .foregroundStyle(w.icon.contains("sun") ? Color.orange : w.icon.contains("rain") ? Color.blue : Color.primary)
            Text("\(w.temp)°").font(label == nil || compact ? .headline : .title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(at)の天気は\(w.word)、\(w.temp)度")
    }
}

// MARK: 行き先を確かめる

private struct PlacePanel: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var saved: SavedModel
    @Environment(\.openURL) private var openURL
    @State private var which = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("行き先はここで合っていますか").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Text(nav.target.map { saved.find($0)?.place.name ?? $0.name } ?? "").font(.title2.bold()).lineLimit(2)
                    if let a = nav.target?.address, !a.isEmpty { Text(a).font(.body).textSelection(.enabled) }
                }
                Spacer()
                Button { nav.cancel() } label: { Image(systemName: "xmark.circle.fill").font(.title).frame(width: 44, height: 44) }
                    .tint(.secondary).accessibilityLabel("やめる")
            }
            if nav.loading {
                HStack { ProgressView(); Text("ルートを調べています") }
            } else if let r = nav.route {
                Text("約\(minutes(r.time))・\(NavText.shown(r.distance))\(r.tolls ? "・有料道路あり" : "")\(r.own ? "（渋滞は入っていません）" : "")").font(.headline).monospacedDigit()
            } else if let n = nav.notice {
                HStack { Text(n); Spacer(); Button("もう一度") { nav.load() }.buttonStyle(.bordered) }
            }
            HStack(spacing: 10) {
                Button { nav.openRoutes() } label: { Text("ルートを選ぶ").font(.headline).frame(maxWidth: .infinity).frame(height: 44) }
                    .buttonStyle(.bordered).disabled(nav.choices.isEmpty)
                Button { nav.start() } label: { Text("出発").font(.title3.bold()).frame(maxWidth: .infinity).frame(height: 44) }
                    .buttonStyle(.borderedProminent).disabled(nav.route == nil)
            }
            HStack {
            Button {
                // 開き方は Yahoo! が公開している決まり（map.yahoo.co.jp/blog/archives/20220218_map_urlspec.html）
                if let t = nav.target, let u = URL(string: String(format: "https://map.yahoo.co.jp/place?lat=%.6f&lon=%.6f&zoom=19", t.lat, t.lon)) { openURL(u) }
            } label: { Label("Yahoo!マップで開く", systemImage: "arrow.up.right.square").frame(height: 36) }
                Spacer()
                if let t = nav.target { SaveButton(place: t) }
            }
            Button {
                let k = nav.target.map(nav.roadKinds) ?? []
                if k.count > 1 { which = true } else if let t = nav.target { nav.addCamera(at: t, high: nil) }
            } label: { Label("ここにオービスを足す", systemImage: "camera.fill").frame(height: 36) }
                .confirmationDialog("どちらの道に付いていますか", isPresented: $which, titleVisibility: .visible) {
                    Button("高速道路") { if let t = nav.target { nav.addCamera(at: t, high: true) } }
                    Button("下の道") { if let t = nav.target { nav.addCamera(at: t, high: false) } }
                }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }
}

private func minutes(_ t: TimeInterval) -> String {
    let m = max(1, Int((t / 60).rounded()))
    return m >= 60 ? "\(m / 60)時間\(m % 60)分" : "\(m)分"
}

// MARK: ルートを選ぶ

private struct ChoosePanel: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var saved: SavedModel
    @EnvironmentObject var prefs: Prefs
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(nav.target.map { saved.find($0)?.place.name ?? $0.name } ?? "").font(.title2.bold()).lineLimit(2)
                    if let a = nav.target?.address, !a.isEmpty { Text(a).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { nav.backToPlace() } label: { Label("戻る", systemImage: "chevron.left").frame(height: 44) }
            }
            if nav.loading { HStack { ProgressView(); Text("ルートを調べています") }.frame(height: 60) }
            if let n = nav.notice {
                HStack {
                    Text(n)
                    Spacer()
                    Button("もう一度") { nav.load() }.buttonStyle(.bordered)
                }
            }
            ForEach(nav.choices) { c in
                Button { nav.chosen = c.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(minutes(c.time)).font(.title3.bold())
                            Text(c.name).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(NavText.shown(c.distance)).monospacedDigit()
                            Text((c.tolls ? "有料道路あり" : "無料") + (c.own ? "・渋滞なしの計算" : "")).font(.subheadline).foregroundStyle(c.tolls ? Color.orange : Color.secondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(nav.chosen == c.id ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .tint(.primary)
                .accessibilityAddTraits(nav.chosen == c.id ? .isSelected : [])
            }
            Toggle("有料道路を使わない", isOn: $prefs.avoidTolls)
            Button { nav.start() } label: {
                Text("出発").font(.title3.bold()).frame(maxWidth: .infinity).frame(height: 52)
            }
            .buttonStyle(.borderedProminent)
            .disabled(nav.route == nil)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }
}
