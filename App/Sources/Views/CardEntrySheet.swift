import BinderCore
import SwiftUI

/// 카드 직접 추가: 이름이나 번호로 카드를 찾아 수량을 연속으로 입력합니다.
/// 도감에서 카드를 누르면 바로 수량 수정 화면으로 열립니다.
struct CardEntrySheet: View {
    @EnvironmentObject private var store: BinderStore
    @Environment(\.dismiss) private var dismiss

    let request: EntryRequest
    @State private var search: String
    @State private var selected: Card?
    @State private var lastMessage = "카드를 선택하면 수량을 입력할 수 있습니다."
    @FocusState private var searchFocused: Bool

    init(request: EntryRequest) {
        self.request = request
        _search = State(initialValue: request.searchText)
        _selected = State(initialValue: request.card)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let selected {
                    QuantityEditor(card: selected, quick: request.card != nil) { quantity in
                        store.setQuantity(quantity, for: selected)
                        Haptics.success()
                        if request.card != nil {
                            dismiss()
                        } else {
                            lastMessage = "\(selected.id) · \(quantity)장으로 변경했습니다. 다음 카드를 선택하세요."
                            search = ""
                            self.selected = nil
                            searchFocused = true
                        }
                    } other: {
                        self.selected = nil
                        searchFocused = true
                    }
                    .navigationTitle("수량 입력")
                } else {
                    searchList.navigationTitle("카드 직접 추가")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
        }
        .onAppear {
            if request.card == nil { searchFocused = true }
        }
        .presentationDetents([.large])
    }

    private var searchList: some View {
        let result = CardSearch.run(search, catalog: store.catalog)
        return List {
            Section {
                TextField("이름 또는 번호 입력 · 예: A1-001", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { if let first = result.newCard ?? result.cards.first { selected = first } }
            } footer: {
                Text(lastMessage).foregroundStyle(lastMessage.contains("변경했습니다") ? Color.green : Color.secondary)
            }

            Section {
                if let newCard = result.newCard {
                    row(newCard, subtitle: "도감에 없는 번호로 추가")
                }
                ForEach(result.cards) { card in
                    row(card, subtitle: card.englishName.isEmpty || card.englishName == card.name ? nil : card.englishName)
                }
            } footer: {
                if result.cards.isEmpty && result.newCard == nil {
                    Text("결과가 없습니다. 확장팩과 카드 번호를 A1-001 형식으로 입력하세요.")
                } else if result.hasMore {
                    Text("검색 결과가 많습니다. 이름이나 번호를 더 입력하세요.")
                }
            }
        }
    }

    private func row(_ card: Card, subtitle: String?) -> some View {
        Button {
            selected = card
        } label: {
            HStack(spacing: 12) {
                CardImage(card: card).frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.isCustom ? card.id : card.name).foregroundStyle(.primary)
                    Text([card.id, subtitle].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(store.quantity(card))장")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct QuantityEditor: View {
    enum Mode: String, CaseIterable, Identifiable {
        case add = "새로 얻은 수량 추가"
        case set = "총 보유 수량 수정"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: BinderStore
    let card: Card
    let quick: Bool
    let save: (Int) -> Void
    let other: () -> Void

    @State private var mode = Mode.add
    @State private var amount = "1"
    @FocusState private var amountFocused: Bool

    private var current: Int { store.quantity(card) }

    /// 저장할 총 수량. 입력이 올바르지 않으면 nil.
    private var target: Int? {
        guard amount.count <= 5, amount.allSatisfy(\.isASCII), let n = Int(amount), amount.allSatisfy(\.isNumber) else { return nil }
        let value = mode == .add ? current + n : n
        guard n >= (mode == .add ? 1 : 0), value <= CollectionData.maxQuantity else { return nil }
        return value
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    CardImage(card: card).frame(width: 90)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.name).font(.title3.weight(.bold))
                        Text("\(card.id) · 현재 \(current)장").foregroundStyle(.secondary)
                        if !card.englishName.isEmpty && card.englishName != card.name {
                            Text(card.englishName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Picker("입력 방식", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0 == .add ? "추가" : "총 수량").tag($0) }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 12) {
                    stepper("minus") { (Int(amount) ?? 0) - 1 }
                    TextField("수량", text: $amount)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .focused($amountFocused)
                        .accessibilityLabel("카드 수량")
                    stepper("plus") { (Int(amount) ?? 0) + 1 }
                }
                .padding(.vertical, 4)
            } header: {
                Text(mode.rawValue)
            } footer: {
                if let target {
                    Text("보유 \(current)장 → \(target)장")
                } else {
                    Text("총 수량이 0~99,999장이 되도록 입력하세요.").foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    if let target { save(target) }
                } label: {
                    Text(mode == .add ? "수량 추가" : "보유 수량 저장")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .disabled(target == nil || !store.canEdit)

                if !quick {
                    Button("다른 카드 찾기", action: other)
                }
            }
        }
        .onAppear {
            mode = quick ? .set : .add
            amount = quick ? String(current) : "1"
            amountFocused = true
        }
        .onChange(of: mode) { mode in
            amount = mode == .add ? "1" : String(current)
        }
    }

    private func stepper(_ symbol: String, next: @escaping () -> Int) -> some View {
        Button {
            Haptics.tap()
            amount = String(min(CollectionData.maxQuantity, max(mode == .add ? 1 : 0, next())))
        } label: {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .frame(width: 52, height: 52)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.borderless)
    }
}
