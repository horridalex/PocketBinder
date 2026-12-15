import BinderCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 앱의 탭: 미션 목록과 달성률.
struct RootView: View {
    @EnvironmentObject private var store: MissionStore
    @State private var tab = Tab.missions
    @State private var query = MissionQuery()

    enum Tab: Hashable { case missions, stats }

    var body: some View {
        TabView(selection: $tab) {
            MissionsView(query: $query)
                .tabItem { Label("미션", systemImage: "checklist") }
                .tag(Tab.missions)
            StatsView { set in
                query.set = set
                tab = .missions
            }
            .tabItem { Label("달성률", systemImage: "chart.bar.fill") }
            .tag(Tab.stats)
        }
    }
}

struct MissionsView: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.scenePhase) private var scenePhase
    @Binding var query: MissionQuery

    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var showingSetPicker = false
    @State private var showingFilePicker = false
    @State private var exporting = false
    @State private var confirmDevice = false
    @State private var confirmReload = false
    @State private var confirmAll: Bool?
    @State private var showingCloudSetup = false
    @State private var afterCloudSetup: CloudSetupSheet.Choice?

    private let ticker = Timer.publish(every: 12, on: .main, in: .common).autoconnect()

    private var selecting: Bool { editMode.isEditing }

    var body: some View {
        let missions = query.apply(to: store.catalog, progress: store.progress)
        let visible = Set(missions.map(\.id))
        let chosen = selection.intersection(visible)

        NavigationStack {
            MissionList(missions: missions, query: $query, selection: $selection,
                        showingSetPicker: $showingSetPicker, confirmAll: $confirmAll,
                        fixIssue: { action in
                            switch action {
                            case .open: openPicker()
                            case .create: startExport(.linkCopy)
                            case .device: store.preferDevice()
                            }
                        })
                .environment(\.editMode, $editMode)
                .navigationTitle(selecting ? (chosen.isEmpty ? "미션 선택" : "\(chosen.count)개 선택됨") : "미션 체크")
                .navigationBarTitleDisplayMode(selecting ? .inline : .large)
                .searchable(text: $query.text, prompt: "미션·카드·보상 검색 (영어)")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if selecting {
                            Button(chosen.count == visible.count && !visible.isEmpty ? "전체 해제" : "전체 선택") {
                                selection = chosen.count == visible.count ? [] : visible
                            }
                            .disabled(visible.isEmpty)
                        } else {
                            SyncStatusButton(showingFilePicker: $showingFilePicker, confirmReload: $confirmReload)
                        }
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        if selecting {
                            Button("완료") { endSelection() }.fontWeight(.semibold)
                        } else {
                            Button("선택") { withAnimation { editMode = .active } }
                                .disabled(!store.canEdit)
                            menu
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if selecting { selectionBar(chosen) }
                }
                .overlay { SnackbarHost(bottomPadding: selecting ? 84 : 12) }
        }
        .sheet(isPresented: $showingSetPicker) {
            SetPickerSheet(selection: $query.set)
        }
        .sheet(isPresented: $showingCloudSetup, onDismiss: runCloudSetupChoice) {
            CloudSetupSheet(hasRecords: !store.progress.done.isEmpty) { choice in
                afterCloudSetup = choice
                showingCloudSetup = false
            }
        }
        .onChange(of: showingFilePicker) { show in
            // 여러 곳에서 showingFilePicker = true로 요청하면 UIKit 선택 창을 띄웁니다.
            guard show else { return }
            showingFilePicker = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openPicker() }
        }
        .alert("파일을 열지 못했습니다", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("다른 파일 고르기") { store.alert = nil; showingFilePicker = true }
            Button("새 기록 파일 만들기") { store.alert = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { startExport(.linkCopy) } }
            Button("닫기", role: .cancel) { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
        .confirmationDialog(confirmAllTitle(missions), isPresented: Binding(get: { confirmAll != nil }, set: { if !$0 { confirmAll = nil } }),
                            titleVisibility: .visible) {
            if let done = confirmAll {
                Button(done ? "모두 달성" : "모두 해제", role: done ? nil : .destructive) {
                    Haptics.success()
                    store.mark(visible, done: done)
                }
            }
        } message: {
            Text("지금 필터·검색에 보이는 미션에만 적용됩니다. 바로 뒤에 되돌릴 수 있습니다.")
        }
        .confirmationDialog("이 기기에만 저장할까요?", isPresented: $confirmDevice, titleVisibility: .visible) {
            Button("기기 보관함 사용") { store.preferDevice() }
        } message: {
            Text("연결한 파일과의 동기화를 끝내고, 이 기기에 따로 저장된 기록을 불러옵니다. 연결했던 파일은 그대로 남습니다.")
        }
        .confirmationDialog("파일을 다시 읽을까요?", isPresented: $confirmReload, titleVisibility: .visible) {
            Button("이 기기 변경 버리고 다시 읽기", role: .destructive) { Task { await store.discardAndReload() } }
            Button("사본 먼저 저장") { startExport(.copy) }
        } message: {
            Text("저장되지 않은 이 기기의 변경은 사라집니다.")
        }
        .onAppear { checkCloudSetup() }
        .onChange(of: store.location) { _ in checkCloudSetup() }
        .onChange(of: query) { _ in
            // 필터·검색이 바뀌면 화면에서 사라진 미션은 선택에서 뺍니다.
            let ids = Set(query.apply(to: store.catalog, progress: store.progress).map(\.id))
            selection.formIntersection(ids)
        }
        .onChange(of: store.canEdit) { canEdit in
            if !canEdit { endSelection() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.refresh() } }
        }
        .onReceive(ticker) { _ in
            if scenePhase == .active { Task { await store.refresh() } }
        }
    }

    // MARK: - 툴바

    private var menu: some View {
        Menu {
            Section("저장 위치") {
                Button { showingFilePicker = true } label: { Label("iCloud 파일 열기…", systemImage: "folder") }
                Button { startExport(.linkCopy) } label: { Label("iCloud에 새 파일로 저장하고 연결…", systemImage: "icloud.and.arrow.up") }
                    .disabled(store.location == nil)
                if store.location != .device {
                    Button { if store.location == nil { store.preferDevice() } else { confirmDevice = true } } label: {
                        Label("이 기기에만 저장", systemImage: "iphone")
                    }
                }
            }
            Section("기록") {
                Button { startExport(.copy) } label: { Label("JSON 사본 저장…", systemImage: "doc.on.doc") }
                    .disabled(store.location == nil)
                if let title = store.undoTitle {
                    Button(role: .destructive) { store.undoLast() } label: {
                        Label("마지막 \(title) 되돌리기", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel("메뉴")
        }
    }

    private func selectionBar(_ chosen: Set<String>) -> some View {
        let remaining = chosen.subtracting(store.progress.done).count
        let done = chosen.intersection(store.progress.done).count
        return HStack(spacing: 12) {
            Button {
                Haptics.success()
                store.mark(chosen, done: true)
            } label: {
                Label(remaining > 0 ? "달성 \(remaining)" : "달성", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .disabled(remaining == 0 || !store.canEdit)

            Button(role: .destructive) {
                Haptics.tap()
                store.mark(chosen, done: false)
            } label: {
                Label(done > 0 ? "해제 \(done)" : "해제", systemImage: "arrow.uturn.backward.circle")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered)
            .disabled(done == 0 || !store.canEdit)
        }
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func confirmAllTitle(_ missions: [Mission]) -> String {
        guard let done = confirmAll else { return "" }
        let count = missions.filter { store.isDone($0) != done }.count
        return done ? "보이는 미션 \(count)개를 모두 달성으로 표시할까요?" : "보이는 미션 \(count)개의 달성 표시를 모두 지울까요?"
    }

    private func endSelection() {
        withAnimation { editMode = .inactive }
        selection = []
    }

    private func checkCloudSetup() {
        guard store.needsCloudSetup, !showingCloudSetup, !exporting else { return }
        showingCloudSetup = true
    }

    private func runCloudSetupChoice() {
        guard let choice = afterCloudSetup else { return }
        afterCloudSetup = nil
        switch choice {
        case .create: DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startExport(.linkCopy) }
        case .open: DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openPicker() }
        case .device: store.preferDevice()
        }
    }

    private func openPicker() {
        DocumentPicker.open { url in
            guard let url else { return }
            Task { await store.open(url) }
        }
    }

    private func startExport(_ kind: ExportJob.Kind) {
        let job = ExportJob(kind: kind, file: TextFile(text: store.snapshot()))
        exporting = true
        DocumentPicker.export(job.file.text, filename: job.filename) { url in
            exporting = false
            guard let url else {
                store.notice = "파일을 저장하지 않았습니다."
                return
            }
            switch job.kind {
            case .linkCopy: Task { await store.linkExported(url, expected: job.file.text) }
            case .copy: store.notice = "사본을 저장했습니다."
            }
        }
    }
}

/// 왼쪽 위 저장 상태. iCloud 파일이면 구름, 기기 보관함이면 아이폰 모양입니다.
/// 누르면 파일을 다시 읽고, 충돌·연결 끊김이면 해결 방법을 엽니다.
struct SyncStatusButton: View {
    @EnvironmentObject private var store: MissionStore
    @Binding var showingFilePicker: Bool
    @Binding var confirmReload: Bool

    var body: some View {
        Button {
            switch store.phase {
            case .conflict: confirmReload = true
            case .disconnected: showingFilePicker = true
            default: Task { await store.refresh(manual: true) }
            }
        } label: {
            Label(store.statusText, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color)
        }
        .disabled(store.phase == .connecting)
        .accessibilityLabel("저장 상태: \(store.statusText)")
    }

    private var icon: String {
        switch store.phase {
        case .connecting, .saving: return "arrow.triangle.2.circlepath"
        case .conflict: return "exclamationmark.triangle.fill"
        case .failed: return "exclamationmark.icloud"
        case .disconnected: return "folder.badge.questionmark"
        case .idle: return store.isLinkedToFile ? "checkmark.icloud" : "iphone"
        }
    }

    private var color: Color {
        switch store.phase {
        case .conflict, .failed, .disconnected: return .orange
        default: return store.isLinkedToFile ? .pokeGreen : .secondary
        }
    }
}

// MARK: - 목록

struct MissionGroup: Identifiable {
    let set: MissionSet
    let missions: [Mission]
    var id: String { self.set.code }
}

struct MissionList: View {
    @EnvironmentObject private var store: MissionStore
    let missions: [Mission]
    @Binding var query: MissionQuery
    @Binding var selection: Set<String>
    @Binding var showingSetPicker: Bool
    @Binding var confirmAll: Bool?
    let fixIssue: (CloudSetupSheet.Choice) -> Void

    var body: some View {
        let groups = store.catalog.sets.compactMap { set -> MissionGroup? in
            let items = missions.filter { $0.set == set.code }
            return items.isEmpty ? nil : MissionGroup(set: set, missions: items)
        }

        List(selection: $selection) {
            if let issue = store.issue {
                Section {
                    StorageIssueCard(message: issue, isConflict: store.phase == .conflict, fix: fixIssue)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            }
            Section {
                FilterPanel(query: $query, missions: missions, showingSetPicker: $showingSetPicker, confirmAll: $confirmAll)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if groups.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        PokeBall(filled: false, size: 44, background: .pokeBackground)
                        Text("해당하는 미션이 없습니다.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .listRowBackground(Color.clear)
                }
            }

            ForEach(groups) { group in
                Section {
                    ForEach(group.missions) { mission in
                        MissionRow(mission: mission)
                            .tag(mission.id)
                            .listRowBackground(Color.pokeSurface)
                    }
                } header: {
                    SetHeader(set: group.set, stats: MissionStats(missions: group.missions, progress: store.progress))
                }
            }

            Section {
                FooterNote(source: store.catalog.source)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pokeBackground)
        .navigationDestination(for: Mission.self) { mission in
            MissionDetail(mission: mission)
        }
    }
}

/// 저장에 문제가 있을 때 목록 맨 위에 뜨는 안내. 이유와 해결 버튼을 함께 보여 줍니다.
struct StorageIssueCard: View {
    let message: String
    let isConflict: Bool
    let fix: (CloudSetupSheet.Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("저장 위치 확인 필요", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Color.orange)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !isConflict {
                HStack(spacing: 8) {
                    Button { fix(.open) } label: {
                        Label("파일 다시 고르기", systemImage: "folder").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { fix(.create) } label: {
                        Label("새 파일", systemImage: "icloud.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .font(.subheadline.weight(.semibold))
                Button("이 기기에만 저장하기") { fix(.device) }
                    .font(.footnote)
                    .buttonStyle(.borderless)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
    }
}

struct SetHeader: View {
    let set: MissionSet
    let stats: MissionStats

    var body: some View {
        HStack(spacing: 8) {
            Text(set.code)
                .font(.caption.weight(.heavy))
                .foregroundStyle(Color.pokeSurface)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.pokeInk, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(set.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .textCase(nil)
                .lineLimit(1)
            Spacer()
            Text("\(stats.done)/\(stats.total)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(stats.remaining == 0 ? Color.pokeGreen : .secondary)
        }
        .padding(.top, 6)
    }
}

/// 검색 아래의 필터: 달성 여부, 확장팩, 종류, 모두 완료.
struct FilterPanel: View {
    @EnvironmentObject private var store: MissionStore
    @Binding var query: MissionQuery
    let missions: [Mission]
    @Binding var showingSetPicker: Bool
    @Binding var confirmAll: Bool?

    var body: some View {
        let done = missions.filter { store.isDone($0) }.count
        let remaining = missions.count - done

        VStack(alignment: .leading, spacing: 12) {
            Picker("달성 여부", selection: $query.status) {
                ForEach(MissionStatus.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Button { showingSetPicker = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up.fill")
                        Text(query.set.map { "\($0) · \(store.catalog.setName($0))" } ?? "전체 확장팩")
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .foregroundStyle(query.set == nil ? Color.primary : Color.white)
                    .background(query.set == nil ? Color.pokeSurface : Color.pokeRed, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(query.set == nil ? 0.2 : 0)))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("확장팩 선택: \(query.set ?? "전체")")

                chip("테마", selected: query.kind == .themed) { query.kind = query.kind == .themed ? nil : .themed }
                chip("히든", selected: query.kind == .secret) { query.kind = query.kind == .secret ? nil : .secret }
            }

            HStack {
                Text("\(missions.count)개 · 달성 \(done)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button { confirmAll = true } label: {
                        Label("보이는 미션 모두 달성 (\(remaining))", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(remaining == 0)
                    Button(role: .destructive) { confirmAll = false } label: {
                        Label("보이는 미션 모두 해제 (\(done))", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(done == 0)
                } label: {
                    Label("모두 완료", systemImage: "checklist")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.pokeRed)
                }
                .disabled(!store.canEdit || missions.isEmpty)
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.pokeRed : Color.pokeSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.secondary.opacity(selected ? 0 : 0.2)))
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MissionRow: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.editMode) private var editMode
    let mission: Mission

    var body: some View {
        let done = store.isDone(mission)
        let editing = editMode?.wrappedValue.isEditing == true

        HStack(spacing: 12) {
            if !editing {
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { store.toggle(mission) }
                } label: {
                    PokeBall(filled: done, size: 30)
                        .scaleEffect(done ? 1 : 0.92)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!store.canEdit)
                .accessibilityLabel(done ? "\(mission.title) 달성 취소" : "\(mission.title) 달성")
            }

            NavigationLink(value: mission) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(mission.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(done ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        KindBadge(kind: mission.kind)
                        if let needed = mission.cardsNeeded {
                            Label("\(needed)", systemImage: "rectangle.portrait.on.rectangle.portrait.fill")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("카드 \(needed)장")
                        }
                        if done {
                            Text("달성")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(Color.pokeGreen)
                        }
                    }
                    RewardStrip(rewards: mission.rewards)
                        .opacity(done ? 0.45 : 1)
                }
                .padding(.vertical, 4)
            }
        }
        .swipeActions(edge: .leading) {
            if !editing && store.canEdit {
                Button {
                    store.toggle(mission)
                } label: {
                    Label(done ? "취소" : "달성", systemImage: done ? "xmark" : "checkmark")
                }
                .tint(done ? .gray : .pokeRed)
            }
        }
    }
}

struct FooterNote: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("미션 이름·조건·보상은 게임의 영어 표기입니다. 기간 한정 이벤트 미션, 데일리 미션, 2026년 4월에 없어진 도감 미션, C1부터 없어진 덱 미션은 넣지 않았습니다.")
            Text("미션 목록 출처: \(source.isEmpty ? "Bulbapedia" : source). 카드 이미지는 TCGdex와 Bulbapedia에서 처음 볼 때 내려받아 기기에 저장합니다. 비공식 앱이며 Nintendo, The Pokémon Company와 관계가 없습니다.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
