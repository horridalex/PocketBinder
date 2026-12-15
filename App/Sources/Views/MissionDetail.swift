import BinderCore
import SwiftUI

/// 확대해서 볼 카드.
struct CardSelection: Identifiable {
    let id: String
}

struct MissionDetail: View {
    @EnvironmentObject private var store: MissionStore
    let mission: Mission
    @State private var zoomed: CardSelection?

    var body: some View {
        let done = store.isDone(mission)
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        KindBadge(kind: mission.kind)
                        Text("\(mission.set) · \(store.catalog.setName(mission.set))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text(mission.title)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Haptics.success()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { store.toggle(mission) }
                    } label: {
                        HStack(spacing: 10) {
                            PokeBall(filled: done, size: 26, background: .white)
                            Text(done ? "달성함 · 누르면 취소" : "달성으로 표시")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(done ? Color.pokeGreen : Color.pokeRed)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.borderless)
                    .disabled(!store.canEdit)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topTrailing) {
                    PokeBallWatermark(size: 150).offset(x: 45, y: -45)
                }
                .background(done ? LinearGradient(colors: [Color.pokeGreen, Color.pokeGreen.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                 : Color.pokeHeroGradient)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach(Array(mission.rewards.enumerated()), id: \.offset) { item in
                    HStack(spacing: 12) {
                        RewardIcon(reward: item.element, size: 40)
                            .frame(width: 44)
                        Text(item.element.label).font(.subheadline)
                        Spacer()
                        if let num = item.element.num {
                            Text("×\(num.formatted())").font(.headline.monospacedDigit())
                        }
                    }
                }
                .listRowBackground(Color.pokeSurface)
            } header: {
                DetailHeader(title: "보상", icon: "gift.fill")
            }

            if mission.groups.isEmpty {
                Section("조건") {
                    Text(mission.title).font(.subheadline)
                }
            }

            ForEach(Array(mission.groups.enumerated()), id: \.offset) { item in
                RequirementSection(mission: mission, group: item.element, index: item.offset, total: mission.groups.count) { card in
                    zoomed = CardSelection(id: card)
                }
            }

            if !done, !mission.units.isEmpty {
                let p = store.progress.unitProgress(mission)
                Section {
                    Label("이미 가진 묶음은 왼쪽 볼을 눌러 체크하세요. 모은 묶음 \(p.have)/\(p.need) · 다 모으면 미션이 달성으로 바뀝니다.",
                          systemImage: "checklist")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                Text("같은 줄에 여러 장이 있으면 그중 아무 카드나 인정됩니다. 희귀도만 다른 같은 카드도 함께 보여 줍니다. 카드를 누르면 크게 볼 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pokeBackground)
        .navigationTitle(mission.set)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { SnackbarHost() }
        .sheet(item: $zoomed) { selection in
            CardZoom(id: selection.id)
        }
    }
}

struct DetailHeader: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.heavy))
            .foregroundStyle(.primary)
            .textCase(nil)
    }
}

/// 조건 묶음 하나: "모두 필요" 또는 "아래 중 N장".
struct RequirementSection: View {
    @EnvironmentObject private var store: MissionStore
    let mission: Mission
    let group: RequirementGroup
    let index: Int
    let total: Int
    let zoom: (String) -> Void

    var body: some View {
        Section {
            if group.mix {
                let unit = mission.unit(group: index, slot: nil)
                OwnedButton(owned: store.has(unit), label: "이 묶음 \(group.need ?? 0)장을 모두 모았어요") {
                    store.toggle(unit, in: mission)
                }
                .listRowBackground(Color.pokeSurface)
            }
            ForEach(Array(group.slots.enumerated()), id: \.offset) { item in
                if group.mix {
                    SlotRow(slot: item.element, bulleted: group.need != nil, zoom: zoom)
                        .listRowBackground(Color.pokeSurface)
                } else {
                    let unit = mission.unit(group: index, slot: item.offset)
                    let owned = store.has(unit)
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            Haptics.tap()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { store.toggle(unit, in: mission) }
                        } label: {
                            PokeBall(filled: owned, size: 24)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!store.canEdit)
                        .accessibilityLabel(owned ? "보유함, 누르면 취소" : "보유로 표시")
                        .padding(.top, 4)
                        SlotRow(slot: item.element, bulleted: group.need != nil, zoom: zoom)
                            .opacity(owned ? 0.55 : 1)
                    }
                    .listRowBackground(owned ? Color.pokeGreen.opacity(0.08) : Color.pokeSurface)
                }
            }
        } header: {
            DetailHeader(title: title, icon: group.need == nil ? "rectangle.portrait.on.rectangle.portrait.fill" : "number.circle.fill")
        } footer: {
            if let note = group.note {
                Text(note)
            }
        }
    }

    private var title: String {
        guard let need = group.need else {
            return total > 1 ? "모두 필요" : "필요한 카드 · 모두 필요"
        }
        if group.mix { return "아래 카드를 섞어서 \(need)장" }
        return need == 1 ? "아래 중 1장" : "아래 중 \(need)장"
    }
}

/// "섞어서 N장" 묶음 전체를 보유로 표시하는 줄.
struct OwnedButton: View {
    @EnvironmentObject private var store: MissionStore
    let owned: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { action() }
        } label: {
            HStack(spacing: 10) {
                PokeBall(filled: owned, size: 24)
                Text(owned ? "모음 · 누르면 취소" : label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(owned ? Color.pokeGreen : .primary)
            }
        }
        .buttonStyle(.borderless)
        .disabled(!store.canEdit)
    }
}

/// 조건 한 줄. 인정되는 카드를 모두 이미지로 보여 줍니다.
struct SlotRow: View {
    @EnvironmentObject private var store: MissionStore
    let slot: MissionSlot
    let bulleted: Bool
    let zoom: (String) -> Void

    var body: some View {
        if let text = slot.text {
            Label {
                Text(text).font(.subheadline)
            } icon: {
                Image(systemName: "text.badge.checkmark").foregroundStyle(Color.pokeRed)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(slot.options.map(\.name).joined(separator: " 또는 "))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if slot.count > 1 {
                        Text("×\(slot.count)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.pokeRed)
                    }
                }
                if let hint {
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(cards, id: \.self) { id in
                            Button {
                                zoom(id)
                            } label: {
                                CardTile(id: id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var cards: [String] { slot.options.flatMap(\.cards) }

    private var hint: String? {
        let count = cards.count
        guard count > 1 else { return slot.count > 1 ? "같은 카드 \(slot.count)장" : nil }
        if slot.count > 1 { return "아래 \(count)장 중 아무거나 섞어서 \(slot.count)장" }
        return slot.options.count > 1 ? "아래 \(count)장 중 아무거나 1장" : "희귀도만 다른 \(count)장 중 아무거나 1장"
    }
}

/// 카드 이미지와 번호·희귀도.
struct CardTile: View {
    @EnvironmentObject private var store: MissionStore
    let id: String

    var body: some View {
        let card = store.catalog.card(id)
        VStack(spacing: 3) {
            CardImage(id: id, card: card)
                .frame(width: 92)
            Text(number)
                .font(.caption2.weight(.semibold).monospacedDigit())
            if let rarity = card?.rarity, !rarity.isEmpty {
                Text(rarity)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(width: 92)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card?.name ?? id) \(number) \(card?.rarity ?? "")")
    }

    private var number: String { CardTile.label(id) }

    static func label(_ id: String) -> String {
        guard let dash = id.lastIndex(of: "-") else { return id }
        return "\(id[..<dash]) #\(id[id.index(after: dash)...])"
    }
}

struct CardZoom: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var failure: String?

    var body: some View {
        let card = store.catalog.card(id)
        NavigationStack {
            VStack(spacing: 14) {
                CardImage(id: id, card: card, large: true) { failure = $0 }
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 24)
                if let failure {
                    Text("이미지를 받지 못했습니다.\n\(failure)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 24)
                }
                VStack(spacing: 4) {
                    Text(card?.name ?? id).font(.title3.weight(.bold))
                    Text([CardTile.label(id), card?.rarity ?? "", card?.type ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .navigationTitle(store.catalog.setName(String(id.split(separator: "-").first ?? "")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}
