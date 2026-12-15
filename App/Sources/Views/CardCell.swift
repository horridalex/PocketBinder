import BinderCore
import SwiftUI
import UIKit

struct CardCell: View {
    @EnvironmentObject private var store: BinderStore
    let card: Card
    let edit: () -> Void

    var body: some View {
        let quantity = store.quantity(card)
        let wished = store.isWished(card)

        VStack(alignment: .leading, spacing: 8) {
            Button(action: edit) {
                CardImage(card: card)
                    .opacity(quantity == 0 ? 0.55 : 1)
                    .overlay(alignment: .bottomLeading) {
                        if quantity >= 2 {
                            Text("+\(quantity - 1)")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.green, in: Capsule())
                                .foregroundStyle(.white)
                                .padding(6)
                                .accessibilityLabel("여분 \(quantity - 1)장")
                        }
                    }
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                Button {
                    Haptics.tap()
                    store.toggleWish(card)
                } label: {
                    Image(systemName: wished ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(wished ? Color.yellow : Color.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .padding(6)
                .accessibilityLabel(wished ? "\(card.id) 위시리스트에서 빼기" : "\(card.id) 위시리스트에 추가")
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(card.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(card.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }

            HStack(spacing: 0) {
                stepButton("minus", enabled: quantity > 0, label: "\(card.id) 감소") {
                    store.change(card, by: -1)
                }
                Button(action: edit) {
                    Text("\(quantity)장")
                        .font(.headline.monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(card.id) 수량 \(quantity)장, 수정")
                stepButton("plus", enabled: quantity < CollectionData.maxQuantity, label: "\(card.id) 추가") {
                    store.change(card, by: 1)
                }
            }
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            Button { edit() } label: { Label("수량 입력", systemImage: "number") }
            Button { store.toggleWish(card) } label: {
                Label(wished ? "위시리스트에서 빼기" : "위시리스트에 추가", systemImage: wished ? "star.slash" : "star")
            }
            Button { UIPasteboard.general.string = card.id } label: { Label("번호 복사", systemImage: "doc.on.doc") }
        }
        .disabled(!store.canEdit)
    }

    private func stepButton(_ symbol: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
