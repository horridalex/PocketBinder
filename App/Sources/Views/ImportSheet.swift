import BinderCore
import SwiftUI
import UniformTypeIdentifiers

/// 보유 목록 가져오기: 붙여 넣거나 CSV 파일을 읽은 뒤, 변경 내용을 비교하고 반영합니다.
struct ImportSheet: View {
    @EnvironmentObject private var store: BinderStore
    @Environment(\.dismiss) private var dismiss
    let applied: () -> Void

    @State private var text = ""
    @State private var gameTotal = ""
    @State private var message: String?
    @State private var review: ImportReview?
    @State private var pickingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.body.monospaced())
                        .frame(minHeight: 180)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("A1-001,3\nA1-002,1")
                                    .font(.body.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                    Button {
                        pickingFile = true
                    } label: {
                        Label("CSV·텍스트 파일 불러오기", systemImage: "doc.text")
                    }
                } header: {
                    Text("한 줄에 카드 번호와 수량")
                } footer: {
                    Text("CSV 파일이나 엑셀에서 복사한 두 열도 쓸 수 있습니다. 입력한 카드의 수량만 바꾸고, 도감에 없는 번호는 별도 카드로 추가합니다.")
                }

                Section {
                    TextField("게임 내 총 장수 (선택)", text: $gameTotal)
                        .keyboardType(.numberPad)
                } footer: {
                    Text("입력하면 반영 후 총 장수와 비교해 보여 줍니다.")
                }

                if let message {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .navigationTitle("보유 목록 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("비교하기", action: compare) }
            }
            .navigationDestination(isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } })) {
                if let review {
                    ImportReviewView(review: review, gameTotal: Int(gameTotal)) {
                        store.applyImport(review)
                        applied()
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $pickingFile,
                          allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text]) { result in
                guard case .success(let url) = result else { return }
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                do {
                    text = try FileAccess.read(url)
                    message = nil
                } catch {
                    message = "파일을 읽지 못했습니다."
                }
            }
        }
    }

    private func compare() {
        switch ImportParser.parse(text, catalog: store.catalog) {
        case .success(let patch):
            message = nil
            review = ImportReview(patch: patch, data: store.data)
        case .failure(let failure):
            message = failure.message
        }
    }
}

struct ImportReviewView: View {
    let review: ImportReview
    let gameTotal: Int?
    let accept: () -> Void

    var body: some View {
        List {
            Section {
                Text(review.summary(gameTotal: gameTotal))
            }
            if !review.changes.isEmpty {
                Section("바뀌는 카드 \(review.changes.count)종") {
                    ForEach(review.changes) { change in
                        row(change.id, "\(change.before) → \(change.after)")
                    }
                }
            }
            if !review.kept.isEmpty {
                Section("목록에 없어 유지하는 카드 \(review.kept.count)종") {
                    ForEach(review.kept) { change in
                        row(change.id, "\(change.before)장 유지").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("수량 비교")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: accept) {
                Text(review.changes.isEmpty ? "바뀌는 카드가 없습니다" : "변경 반영")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled(review.changes.isEmpty)
            .padding()
            .background(.bar)
        }
    }

    private func row(_ id: String, _ value: String) -> some View {
        HStack {
            Text(id).font(.body.monospaced())
            Spacer()
            Text(value).monospacedDigit()
        }
    }
}

struct SetProgressSheet: View {
    @EnvironmentObject private var store: BinderStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String?

    var body: some View {
        NavigationStack {
            List {
                row(title: "전체 확장팩", set: nil)
                ForEach(store.catalog.sets, id: \.self) { set in
                    row(title: set, set: set)
                }
            }
            .navigationTitle("확장팩별 수집률")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(title: String, set: String?) -> some View {
        let stats = CollectionStats(cards: store.catalog.cards(in: set), data: store.data)
        return Button {
            selection = set
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    if selection == set { Image(systemName: "checkmark").foregroundStyle(Color.binderAccent) }
                    Spacer()
                    Text("\(stats.owned) / \(stats.kinds) · \(stats.percentText)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: stats.ratio)
            }
            .padding(.vertical, 4)
        }
    }
}
