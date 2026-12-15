import BinderCore
import SwiftUI
import UniformTypeIdentifiers

/// 카드 편집 시트를 여는 방법.
struct EntryRequest: Identifiable {
    let id = UUID()
    /// nil이면 카드 검색부터 시작합니다.
    let card: Card?
    let searchText: String
}

struct ContentView: View {
    @EnvironmentObject private var store: BinderStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = CardQuery()
    @State private var entry: EntryRequest?
    @State private var showingImport = false
    @State private var showingSets = false
    @State private var showingFilePicker = false
    @State private var export: ExportJob?
    @State private var showingExporter = false
    @State private var confirmDevice = false
    @State private var confirmReload = false

    private let ticker = Timer.publish(every: 12, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            BinderGrid(query: $query, entry: $entry, showingSets: $showingSets)
                .navigationTitle("포켓 바인더")
                .searchable(text: $query.text, prompt: "카드명 또는 번호 검색")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) { statusButton }
                    ToolbarItem(placement: .navigationBarTrailing) { menu }
                }
                .safeAreaInset(edge: .bottom) { addButton }
        }
        .sheet(item: $entry) { request in
            CardEntrySheet(request: request)
        }
        .sheet(isPresented: $showingImport) {
            ImportSheet { query.filter = .owned; query.set = nil; query.text = "" }
        }
        .sheet(isPresented: $showingSets) {
            SetProgressSheet(selection: $query.set)
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task { await store.open(url) }
        }
        .fileExporter(isPresented: $showingExporter, document: export?.file, contentType: export?.contentType ?? .json,
                      defaultFilename: export?.filename) { result in
            guard let job = export else { return }
            export = nil
            switch result {
            case .success(let url):
                switch job.kind {
                case .linkCopy: Task { await store.linkExported(url, expected: job.file.text) }
                case .copy: store.notice = "사본을 저장했습니다."
                case .csv: store.notice = "CSV를 저장했습니다."
                }
            case .failure:
                store.notice = "파일을 저장하지 않았습니다."
            }
        }
        .confirmationDialog("이 기기에만 저장할까요?", isPresented: $confirmDevice, titleVisibility: .visible) {
            Button("기기 보관함 사용") { store.useDevice() }
        } message: {
            Text("연결한 파일과의 동기화를 끝내고, 이 기기에 따로 저장된 데이터를 불러옵니다. 연결했던 파일은 그대로 남습니다.")
        }
        .confirmationDialog("파일을 다시 읽을까요?", isPresented: $confirmReload, titleVisibility: .visible) {
            Button("이 기기 변경 버리고 다시 읽기", role: .destructive) { Task { await store.discardAndReload() } }
            Button("사본 먼저 저장") { startExport(.copy) }
        } message: {
            Text("저장되지 않은 이 기기의 변경은 사라집니다.")
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.refresh() } }
        }
        .onReceive(ticker) { _ in
            if scenePhase == .active { Task { await store.refresh() } }
        }
    }

    // MARK: - 툴바

    private var statusButton: some View {
        Button {
            switch store.phase {
            case .conflict: confirmReload = true
            case .disconnected: showingFilePicker = true
            default: Task { await store.refresh(manual: true) }
            }
        } label: {
            Label(store.statusText, systemImage: statusIcon)
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(statusColor)
        }
        .disabled(store.phase == .connecting)
        .accessibilityLabel("저장 상태: \(store.statusText)")
    }

    private var statusIcon: String {
        switch store.phase {
        case .connecting, .saving: return "arrow.triangle.2.circlepath"
        case .conflict: return "exclamationmark.triangle.fill"
        case .failed: return "exclamationmark.icloud"
        case .disconnected: return "folder.badge.questionmark"
        case .idle: return store.isLinkedToFile ? "checkmark.icloud" : "iphone"
        }
    }

    private var statusColor: Color {
        switch store.phase {
        case .conflict, .failed, .disconnected: return .orange
        default: return .green
        }
    }

    private var menu: some View {
        Menu {
            Section("저장 위치") {
                Button { showingFilePicker = true } label: { Label("iCloud 파일 열기…", systemImage: "folder") }
                Button { startExport(.linkCopy) } label: { Label("iCloud에 새 파일로 저장하고 연결…", systemImage: "icloud.and.arrow.up") }
                    .disabled(store.location == nil)
                if store.location != .device {
                    Button { if store.location == nil { store.useDevice() } else { confirmDevice = true } } label: {
                        Label("이 기기에만 저장", systemImage: "iphone")
                    }
                }
            }
            Section("데이터") {
                Button { showingImport = true } label: { Label("보유 목록 가져오기…", systemImage: "square.and.arrow.down") }
                    .disabled(!store.canEdit)
                Button { startExport(.csv) } label: { Label("CSV로 내보내기…", systemImage: "tablecells") }
                    .disabled(store.location == nil)
                Button { startExport(.copy) } label: { Label("JSON 사본 저장…", systemImage: "doc.on.doc") }
                    .disabled(store.location == nil)
                if store.canUndoImport {
                    Button(role: .destructive) { store.undoImport() } label: {
                        Label("마지막 가져오기 되돌리기", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel("메뉴")
        }
    }

    private var addButton: some View {
        Button {
            entry = EntryRequest(card: nil, searchText: query.text)
        } label: {
            Label("카드 직접 추가", systemImage: "plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .disabled(!store.canEdit)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func startExport(_ kind: ExportJob.Kind) {
        let text = kind == .csv ? store.csv() : store.snapshot()
        export = ExportJob(kind: kind, file: TextFile(text: text))
        showingExporter = true
    }
}

// MARK: - 도감

struct BinderGrid: View {
    @EnvironmentObject private var store: BinderStore
    @Binding var query: CardQuery
    @Binding var entry: EntryRequest?
    @Binding var showingSets: Bool

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 12)]

    var body: some View {
        let cards = query.apply(to: store.catalog, data: store.data)
        let stats = CollectionStats(cards: store.catalog.cards(in: query.set), data: store.data)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                if let notice = store.notice {
                    NoticeBanner(text: notice) { store.notice = nil }
                }
                StatsCard(stats: stats, setName: query.set, locationText: store.locationText) { showingSets = true }

                Section {
                    if cards.isEmpty {
                        Text("해당 카드가 없습니다.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(cards) { card in
                                CardCell(card: card) { entry = EntryRequest(card: card, searchText: "") }
                            }
                        }
                    }
                    FooterNote()
                } header: {
                    FilterBar(query: $query, count: cards.count, sets: store.catalog.sets)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.immediately)
    }
}

struct NoticeBanner: View {
    let text: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Color.binderAccent)
            Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                .foregroundStyle(.secondary)
                .accessibilityLabel("알림 닫기")
        }
        .padding(12)
        .background(Color.binderAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct StatsCard: View {
    let stats: CollectionStats
    let setName: String?
    let locationText: String
    let showSets: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(setName.map { "\($0) 확장팩" } ?? "전체 확장팩")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button(action: showSets) {
                    Label("확장팩별 수집률", systemImage: "chart.bar.fill").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                stat("수집률", stats.percentText)
                stat("보유 종류", "\(stats.owned) / \(stats.kinds)")
                stat("총 보유", "\(stats.total)장")
                stat("여분", "\(stats.spare)장")
            }
            ProgressView(value: stats.ratio)
                .tint(Color(red: 1, green: 0.85, blue: 0.35))
            Text(locationText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.27), Color.binderAccent],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.7))
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FilterBar: View {
    @Binding var query: CardQuery
    let count: Int
    let sets: [String]

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CardFilter.allCases) { filter in
                        Button {
                            query.filter = filter
                        } label: {
                            Text(filter.title)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(query.filter == filter ? Color.white : Color.primary)
                                .background(query.filter == filter ? Color.binderAccent : Color(.secondarySystemGroupedBackground),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Menu {
                    Picker("확장팩", selection: $query.set) {
                        Text("전체 확장팩").tag(String?.none)
                        ForEach(sets, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                } label: {
                    Label(query.set ?? "전체 확장팩", systemImage: "square.stack.3d.up")
                }
                Menu {
                    Picker("정렬", selection: $query.sort) {
                        ForEach(CardSort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label(query.sort.title, systemImage: "arrow.up.arrow.down")
                }
                Spacer()
                Text("\(count)종").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }
}

struct FooterNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("교환 후보는 2장 이상 보유한 카드입니다. 실제 교환 가능 여부는 게임에서 확인하세요.")
            Text("저장할 때마다 파일 앱 › 나의 iPhone › 포켓 바인더 › Backups 폴더에 날짜별 백업이 남습니다.")
            Text("비공식 도감 · TCGdex / PokéAPI · 일부 카드는 영문으로 표시됩니다. 카드 이미지는 처음 볼 때 인터넷 연결이 필요합니다. Nintendo, The Pokémon Company와 관계가 없습니다.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 12)
    }
}
