import BinderCore
import SwiftUI

/// 도감: 확장팩의 모든 카드를 번호 순서로 보고 보유한 카드를 체크합니다.
struct DexView: View {
    @EnvironmentObject private var store: MissionStore
    /// 마지막으로 본 확장팩. 처음에는 최신 확장팩, "*"는 전체.
    @AppStorage("dexSet") private var savedSet: String?
    @State private var query = CardQuery()
    @State private var checking = false
    @State private var zoomed: CardSelection?
    @State private var showingSetPicker = false
    @State private var confirmAll: Bool?
    @State private var imageUsage: Int?

    private var currentSet: String? {
        guard let savedSet else { return store.catalog.cardSets.last { !$0.code.hasPrefix("SP") }?.code }
        return savedSet == "*" ? nil : savedSet
    }

    private var setBinding: Binding<String?> {
        Binding(get: { currentSet }, set: { code in
            guard code != currentSet else { return }
            savedSet = code ?? "*"
            query.pack = nil
            query.type = nil
            query.rarity = nil
        })
    }

    var body: some View {
        var active = query
        active.set = currentSet
        let cards = active.apply(to: store.catalog, progress: store.progress)

        return NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    filters(cards)
                    if cards.isEmpty {
                        Text("조건에 맞는 카드가 없습니다.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 12)], spacing: 14) {
                        ForEach(cards, id: \.self) { id in
                            DexTile(id: id, showsSet: currentSet == nil, checking: checking) {
                                if checking {
                                    Haptics.tap()
                                    store.setOwned([id], !store.owns(id))
                                } else {
                                    zoomed = CardSelection(id: id)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(Color.pokeBackground)
            .navigationTitle(checking ? "카드를 눌러 체크" : "도감")
            .navigationBarTitleDisplayMode(checking ? .inline : .large)
            .searchable(text: $query.text, prompt: "카드 이름·번호 (영어)")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(checking ? "완료" : "체크") { withAnimation { checking.toggle() } }
                        .fontWeight(checking ? .semibold : .regular)
                        .disabled(!store.canEdit)
                    menu(cards)
                }
            }
            .overlay { SnackbarHost() }
        }
        .sheet(isPresented: $showingSetPicker) {
            SetPickerSheet(selection: setBinding, countsCards: true)
        }
        .sheet(item: $zoomed) { CardZoom(id: $0.id) }
        .confirmationDialog(confirmTitle(cards), isPresented: Binding(get: { confirmAll != nil }, set: { if !$0 { confirmAll = nil } }),
                            titleVisibility: .visible) {
            if let owned = confirmAll {
                Button(owned ? "모두 보유" : "모두 해제", role: owned ? nil : .destructive) {
                    Haptics.success()
                    store.setOwned(Set(cards), owned)
                }
            }
        } message: {
            Text("지금 필터·검색에 보이는 카드에만 적용됩니다. 조건이 모두 채워진 미션은 함께 달성됩니다. 바로 뒤에 되돌릴 수 있습니다.")
        }
        .confirmationDialog("저장된 카드 이미지 \(byteText(imageUsage ?? 0))", isPresented: Binding(get: { imageUsage != nil }, set: { if !$0 { imageUsage = nil } }),
                            titleVisibility: .visible) {
            Button("이미지 모두 지우기", role: .destructive) {
                Task {
                    await ImageStore.shared.clear()
                    store.notice = "저장된 카드 이미지를 지웠습니다."
                }
            }
        } message: {
            Text("다시 볼 때 새로 받습니다. 미션·보유 기록은 지워지지 않습니다. 200MB를 넘으면 오래 안 본 이미지부터 자동으로 지웁니다.")
        }
    }

    // MARK: - 위쪽

    private var header: some View {
        let ids = store.catalog.cardIDs(in: currentSet)
        let stats = store.progress.cardStats(ids)
        let set = store.catalog.sets.first { $0.code == currentSet }
        return VStack(alignment: .leading, spacing: 10) {
            Button { showingSetPicker = true } label: {
                HStack(spacing: 8) {
                    Text(set.map { "\($0.code) · \($0.name)" } ?? "전체 확장팩")
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("확장팩 고르기")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stats.percentText).font(.title2.weight(.heavy).monospacedDigit())
                Text("\(stats.done) / \(stats.total)장").font(.subheadline.monospacedDigit()).opacity(0.85)
                Spacer()
                if let size = set?.size, size < ids.count {
                    let base = store.progress.cardStats(Array(ids.prefix(size)))
                    Text("기본 \(base.done)/\(base.total)").font(.subheadline.weight(.semibold).monospacedDigit()).opacity(0.85)
                }
            }
            PokeProgress(value: stats.ratio, tint: .white, track: .white.opacity(0.25), height: 8)
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(Color.pokeHeroGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func filters(_ cards: [String]) -> some View {
        let infos = store.catalog.cardIDs(in: currentSet).compactMap { store.catalog.card($0) }
        let types = Self.typeOrder.filter(Set(infos.flatMap(\.types)).contains)
        let rarities = Self.rarityOrder.filter(Set(infos.map(\.rarity)).contains)
        let packs = store.catalog.sets.first { $0.code == currentSet }?.packs ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Picker("보유 여부", selection: $query.status) {
                ForEach(OwnedStatus.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(packs.enumerated()), id: \.offset) { index, name in
                        Button { query.pack = query.pack == index ? nil : index } label: {
                            FilterCapsule(title: "\(name) 팩", active: query.pack == index)
                        }
                        .buttonStyle(.plain)
                    }
                    filterMenu("타입", types, $query.type)
                    filterMenu("희귀도", rarities, $query.rarity)
                }
            }
            Text("\(cards.count)장")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func filterMenu(_ title: String, _ values: [String], _ selection: Binding<String?>) -> some View {
        Menu {
            Picker(title, selection: selection) {
                Text("\(title) 전체").tag(String?.none)
                ForEach(values, id: \.self) { Text($0).tag(String?.some($0)) }
            }
        } label: {
            FilterCapsule(title: selection.wrappedValue ?? title, active: selection.wrappedValue != nil, menu: true)
        }
    }

    private func menu(_ cards: [String]) -> some View {
        let owned = cards.filter { store.owns($0) }.count
        return Menu {
            Section("보이는 카드 \(cards.count)장") {
                Button { confirmAll = true } label: {
                    Label("모두 보유로 표시 (\(cards.count - owned))", systemImage: "checkmark.circle.fill")
                }
                .disabled(owned == cards.count || !store.canEdit)
                Button(role: .destructive) { confirmAll = false } label: {
                    Label("모두 보유 해제 (\(owned))", systemImage: "arrow.uturn.backward.circle")
                }
                .disabled(owned == 0 || !store.canEdit)
            }
            Button { Task { imageUsage = await ImageStore.shared.usage() } } label: {
                Label("이미지 저장 공간…", systemImage: "internaldrive")
            }
            if let title = store.undoTitle {
                Button { store.undoLast() } label: {
                    Label("마지막 \(title) 되돌리기", systemImage: "arrow.uturn.backward")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").accessibilityLabel("메뉴")
        }
    }

    private func confirmTitle(_ cards: [String]) -> String {
        guard let owned = confirmAll else { return "" }
        let count = cards.filter { store.owns($0) != owned }.count
        return owned ? "보이는 카드 \(count)장을 모두 보유로 표시할까요?" : "보이는 카드 \(count)장의 보유 표시를 모두 지울까요?"
    }

    private func byteText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private static let typeOrder = ["Grass", "Fire", "Water", "Lightning", "Psychic", "Fighting", "Darkness", "Metal", "Dragon",
                                    "Colorless", "Item", "Pokémon Tool", "Supporter", "Stadium"]
    private static let rarityOrder = ["◆", "◆◆", "◆◆◆", "◆◆◆◆", "★", "★★", "★★★", "✦", "✦✦", "♛"]
}

private struct FilterCapsule: View {
    let title: String
    let active: Bool
    var menu = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
            if menu { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .foregroundStyle(active ? Color.white : Color.primary)
        .background(active ? Color.pokeRed : Color.pokeSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.secondary.opacity(active ? 0 : 0.2)))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 도감의 카드 한 칸.
private struct DexTile: View {
    @EnvironmentObject private var store: MissionStore
    let id: String
    let showsSet: Bool
    let checking: Bool
    let action: () -> Void

    var body: some View {
        let card = store.catalog.card(id)
        let owned = store.owns(id)
        Button(action: action) {
            VStack(spacing: 3) {
                CardImage(id: id, card: card)
                    .opacity(checking && !owned ? 0.55 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if owned || checking { PokeBall(filled: owned, size: 26).padding(5) }
                    }
                Text(card?.name ?? id)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(showsSet ? CardTile.label(id) : "#\(id.split(separator: "-").last ?? "")").monospacedDigit()
                    Text(card?.rarity ?? "")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card?.name ?? id) \(CardTile.label(id)) \(owned ? "보유" : "미보유")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}
