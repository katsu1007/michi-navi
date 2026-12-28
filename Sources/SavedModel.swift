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

/// 名前を変える小さい画面。元の名前が入った所から直せる
private struct Renaming: ViewModifier {
    @EnvironmentObject var saved: SavedModel
    @Binding var item: SavedPlace?
    @State private var name = ""
    func body(content: Content) -> some View {
        content
            .onChange(of: item) { _, s in if let s { name = s.place.name } }
            .alert("名前を変える", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), presenting: item) { s in
                TextField("名前", text: $name)
                Button("変える") { saved.rename(s, name) }
                Button("やめる", role: .cancel) {}
            }
    }
}

/// 確かめる画面の「保存」ボタン
struct SaveButton: View {
    @EnvironmentObject var saved: SavedModel
    let place: Place
    @State private var replacing: SavedKind?
    @State private var editing: SavedPlace?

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
                Button("名前を変える", systemImage: "pencil") { editing = n }
                Button("保存をやめる", systemImage: "trash", role: .destructive) { saved.remove(n) }
            }
        } label: {
            Label(now?.kind.name ?? "保存", systemImage: now?.kind.icon ?? "star").frame(height: 36)
        }
        .confirmationDialog("今の\(replacing?.name ?? "")（\(replacing.flatMap { saved.of($0).first?.place.name } ?? "")）と入れ替えます。",
                            isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible, presenting: replacing) { k in
            Button("入れ替える") { saved.save(place, k) }
        }
        .modifier(Renaming(item: $editing))
    }
}

struct SavedSheet: View {
    @EnvironmentObject var nav: NavModel
    @EnvironmentObject var saved: SavedModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedPlace?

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
                Text(nav.phase == .guide ? "案内を終了すると、ここから行き先を選べます。" : "場所を検索するか、地図を長押しして、「保存」を押すと入ります。名前は、右の「…」から変えられます。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("保存した場所").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } } }
            .modifier(Renaming(item: $editing))
        }
    }

    private func row(_ s: SavedPlace) -> some View {
        HStack(spacing: 4) {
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
        .buttonStyle(.borderless)
        .disabled(nav.phase == .guide)
        Menu {
            Button("名前を変える", systemImage: "pencil") { editing = s }
            Button("消す", systemImage: "trash", role: .destructive) { saved.remove(s) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(s.place.name)の名前を変える・消す")
        }
        .swipeActions {
            Button("消す", role: .destructive) { saved.remove(s) }
            Button("名前") { editing = s }.tint(.blue)
        }
    }
}
