import SwiftUI

/// 残しておく場所の種類。家と職場は1つずつ
enum SavedKind: String, Codable, CaseIterable, Identifiable {
    case home, work, want, favorite
    var id: String { rawValue }
    var name: String {
        switch self {
        case .home: "自宅"
        case .work: "職場"
        case .want: "行ってみたい"
        case .favorite: "お気に入り"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .work: "briefcase.fill"
        case .want: "flag.fill"
        case .favorite: "star.fill"
        }
    }
    var color: Color {
        switch self {
        case .home: .blue
        case .work: .brown
        case .want: .green
        case .favorite: .orange
        }
    }
    var single: Bool { self == .home || self == .work }
}

struct SavedPlace: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: SavedKind
    var place: Place
}

@MainActor
final class SavedModel: ObservableObject {
    @Published private(set) var list: [SavedPlace] = []

    init() {
        if let d = UserDefaults.standard.data(forKey: "saved"), let l = try? JSONDecoder().decode([SavedPlace].self, from: d) { list = l }
    }

    func of(_ k: SavedKind) -> [SavedPlace] { list.filter { $0.kind == k } }

    /// 名前を変えても同じ場所と分かるように、位置で見る（約1m）
    func find(_ p: Place) -> SavedPlace? {
        list.first { abs($0.place.lat - p.lat) < 0.00001 && abs($0.place.lon - p.lon) < 0.00001 }
    }

    func save(_ p: Place, _ k: SavedKind) {
        let old = find(p)
        list.removeAll { $0.id == old?.id || (k.single && $0.kind == k) }
        list.insert(SavedPlace(kind: k, place: old?.place ?? p), at: 0)
        store()
    }
    func rename(_ s: SavedPlace, _ n: String) {
        let n = n.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = list.firstIndex(where: { $0.id == s.id }) else { return }
        list[i].place.name = n
        store()
    }
    func remove(_ s: SavedPlace) { list.removeAll { $0.id == s.id }; store() }
    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "saved") }
}

/// 確かめる画面の「保存」ボタン
struct SaveButton: View {
    @EnvironmentObject var saved: SavedModel
    let place: Place
    @State private var replacing: SavedKind?

    var body: some View {
        let now = saved.find(place)
        Menu {
            ForEach(SavedKind.allCases) { k in
                Button {
                    // 家と職場は1つだけなので、別の場所が入っている時は聞く
                    if k.single, let o = saved.of(k).first, o.id != now?.id { replacing = k } else { saved.save(place, k) }
                } label: { Label(k.name, systemImage: now?.kind == k ? "checkmark" : k.icon) }
            }
            if let n = now {
                Divider()
                Button("保存をやめる", systemImage: "trash", role: .destructive) { saved.remove(n) }
            }
        } label: {
            Label(now?.kind.name ?? "保存", systemImage: now?.kind.icon ?? "star").frame(height: 36)
        }
        .confirmationDialog("今の\(replacing?.name ?? "")（\(replacing.flatMap { saved.of($0).first?.place.name } ?? "")）と入れ替えます。",
                            isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible) {
            Button("入れ替える") { if let k = replacing { saved.save(place, k) } }
        }
    }
}

struct SavedSheet: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var saved: SavedModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedPlace?
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(SavedKind.allCases) { k in
                    let l = saved.of(k)
                    Section(k.name) {
                        if l.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                        ForEach(l) { s in row(s) }
                    }
                }
                Text(nav.phase == .guide ? "案内を終了すると、ここから行き先を選べます。" : "場所を検索するか、地図を長押しして、「保存」を押すと入ります。左にずらすと、名前を変えたり消したりできます。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("保存した場所").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
            .alert("名前を変える", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("名前", text: $name)
                Button("変える") { if let e = editing { saved.rename(e, name) } }
                Button("やめる", role: .cancel) {}
            }
        }
    }

    private func row(_ s: SavedPlace) -> some View {
        Button { dismiss(); nav.show(s.place) } label: {
            HStack(spacing: 12) {
                Image(systemName: s.kind.icon).foregroundStyle(s.kind.color).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.place.name).foregroundStyle(Color.primary)
                    if !s.place.address.isEmpty { Text(s.place.address).font(.subheadline).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 0)
                if let p = nav.puck {
                    Text(NavText.shown(GeoPoint(p.coordinate).distance(to: GeoPoint(s.place.coordinate))))
                        .font(.subheadline).foregroundStyle(Color.secondary).monospacedDigit()
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(nav.phase == .guide)
        .swipeActions {
            Button("消す", role: .destructive) { saved.remove(s) }
            Button("名前") { name = s.place.name; editing = s }.tint(.blue)
        }
    }
}
