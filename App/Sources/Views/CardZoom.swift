import BinderCore
import SwiftUI

/// 카드 한 장 크게 보기: 나오는 팩, 보유 표시, 이 카드가 필요한 미션.
struct CardZoom: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var failure: String?

    var body: some View {
        let card = store.catalog.card(id)
        let owned = store.owns(id)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CardImage(id: id, card: card, large: true) { failure = $0 }
                        .frame(maxWidth: 340)
                        .padding(.horizontal, 32)
                    if let failure {
                        Text("큰 이미지를 받지 못했습니다.\n\(failure)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                    }
                    VStack(spacing: 5) {
                        Text(card?.name ?? id).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                        Text([CardTile.label(id), card?.rarity ?? "", card?.type ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Label(store.catalog.packText(id), systemImage: "shippingbox.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pokeRed)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { store.setOwned([id], !owned) }
                    } label: {
                        HStack(spacing: 10) {
                            PokeBall(filled: owned, size: 24)
                            Text(owned ? "보유함 · 누르면 취소" : "보유로 표시").font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(owned ? Color.pokeGreen : Color.primary)
                        .background(Color.pokeSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canEdit)

                    missionList("이 카드가 필요한 미션", store.catalog.missions(needing: id))
                    missionList("이 카드를 주는 미션", store.catalog.missions(rewarding: id))
                }
                .padding(16)
                .padding(.bottom, 60)
            }
            .background(Color.pokeBackground)
            .navigationTitle(store.catalog.setName(MissionCatalog.split(id).set))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
            .overlay { SnackbarHost() }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func missionList(_ title: String, _ missions: [Mission]) -> some View {
        if !missions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(title) \(missions.count)개").font(.subheadline.weight(.heavy))
                ForEach(missions) { mission in
                    NavigationLink {
                        MissionDetail(mission: mission)
                    } label: {
                        HStack(spacing: 10) {
                            PokeBall(filled: store.isDone(mission), size: 20)
                            Text(mission.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(store.isDone(mission) ? .secondary : .primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            KindBadge(kind: mission.kind)
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Color.pokeSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
