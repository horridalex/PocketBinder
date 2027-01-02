import BinderCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 앱의 탭: 미션 목록, 도감, 달성률, 원더픽.
struct RootView: View {
    @EnvironmentObject private var store: MissionStore
    @State private var tab = Tab.missions
    @State private var query = MissionQuery()

    enum Tab: Hashable { case missions, dex, stats, wonderPick }

    var body: some View {
        TabView(selection: $tab) {
            MissionsView(query: $query)
                .tabItem { Label("미션", systemImage: "checklist") }
                .tag(Tab.missions)
            DexView()
                .tabItem { Label("도감", systemImage: "square.grid.3x3.fill") }
                .tag(Tab.dex)
            StatsView { set in
                query.set = set
                tab = .missions
            }
            .tabItem { Label("달성률", systemImage: "chart.bar.fill") }
            .tag(Tab.stats)
            WonderPickView()
                .tabItem { Label("원더픽", systemImage: "calculator") }
                .tag(Tab.wonderPick)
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
    @State private var showingSync = false
    @State private var confirmAll: Bool?
    @AppStorage("syncPromptDismissed") private var syncPromptDismissed = false

    private let ticker = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    private var selecting: Bool { editMode.isEditing }

    var body: some View {
        let missions = query.apply(to: store.catalog, progress: store.progress)
        let visible = Set(missions.map(\.id))
        let chosen = selection.intersection(visible)

        NavigationStack {
            MissionList(missions: missions, query: $query, selection: $selection,
                        showingSetPicker: $showingSetPicker, confirmAll: $confirmAll,
                        showSyncPrompt: !store.isSyncEnabled && !syncPromptDismissed,
                        openSync: { showingSync = true },
                        dismissSyncPrompt: { syncPromptDismissed = true })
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
                            SyncStatusButton { showingSync = true }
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
                .refreshable { await store.syncNow() }
                .overlay { SnackbarHost(bottomPadding: selecting ? 84 : 12) }
        }
        .sheet(isPresented: $showingSetPicker) {
            SetPickerSheet(selection: $query.set)
        }
        .sheet(isPresented: $showingSync) {
            SyncSheet()
        }
        .alert("알림", isPresented: Binding(get: { store.alert != nil && !showingSync }, set: { if !$0 { store.alert = nil } })) {
            Button("확인", role: .cancel) { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
        .confirmationDialog(importTitle, isPresented: Binding(get: { store.pendingImport != nil }, set: { if !$0 { store.pendingImport = nil } }),
                            titleVisibility: .visible) {
            Button("이 기기 기록과 합치기") { store.applyImport(merge: true) }
            Button("백업 내용으로 바꾸기", role: .destructive) { store.applyImport(merge: false) }
        } message: {
            Text("합치면 백업에서 달성한 미션이 더해집니다. 바꾸면 이 기기 기록이 백업과 똑같아집니다. 어느 쪽이든 바로 뒤에 되돌릴 수 있습니다.")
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
        .onChange(of: query) { _ in
            // 필터·검색이 바뀌면 화면에서 사라진 미션은 선택에서 뺍니다.
            let ids = Set(query.apply(to: store.catalog, progress: store.progress).map(\.id))
            selection.formIntersection(ids)
        }
        .onChange(of: store.canEdit) { canEdit in
            if !canEdit { endSelection() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.syncNow() } }
        }
        .onReceive(ticker) { _ in
            if scenePhase == .active { Task { await store.syncNow() } }
        }
    }

    // MARK: - 툴바

    private var importTitle: String {
        guard let candidate = store.pendingImport else { return "" }
        return "\(candidate.name)을(를) 불러올까요? 이 기기에 없는 달성 기록 \(candidate.newCount)개"
    }

    private var menu: some View {
        Menu {
            Button { showingSync = true } label: {
                Label("기기 간 동기화…", systemImage: "arrow.triangle.2.circlepath")
            }
            Section("백업 파일") {
                Button { exportBackup() } label: { Label("백업 저장…", systemImage: "square.and.arrow.up") }
                Button { importBackup() } label: { Label("백업 불러오기…", systemImage: "square.and.arrow.down") }
            }
            if let title = store.undoTitle {
                Button(role: .destructive) { store.undoLast() } label: {
                    Label("마지막 \(title) 되돌리기", systemImage: "arrow.uturn.backward")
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

    private func exportBackup() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        DocumentPicker.export(store.snapshot(), filename: "PocketBinderMissions-\(formatter.string(from: Date())).json") { url in
            if url != nil { store.notice = "백업을 저장했습니다." }
        }
    }

    private func importBackup() {
        DocumentPicker.open { url in
            guard let url else { return }
            store.readBackup(url)
        }
    }
}

/// 왼쪽 위 동기화 상태. 누르면 동기화 설정을 엽니다.
struct SyncStatusButton: View {
    @EnvironmentObject private var store: MissionStore
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label(store.syncText, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color)
        }
        .accessibilityLabel("동기화 상태: \(store.syncText)")
    }

    private var icon: String {
        switch store.sync {
        case .off: return "iphone"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .synced: return "checkmark.circle.fill"
        case .offline: return "wifi.slash"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch store.sync {
        case .synced: return .pokeGreen
        case .failed, .offline: return .orange
        default: return .secondary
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
    let showSyncPrompt: Bool
    let openSync: () -> Void
    let dismissSyncPrompt: () -> Void

    var body: some View {
        let groups = store.catalog.sets.compactMap { set -> MissionGroup? in
            let items = missions.filter { $0.set == set.code }
            return items.isEmpty ? nil : MissionGroup(set: set, missions: items)
        }

        List(selection: $selection) {
            if let issue = store.issue {
                Section {
                    NoticeCard(icon: "exclamationmark.triangle.fill", tint: .orange, title: "동기화 확인 필요", message: issue,
                               action: "동기화 설정 열기", perform: openSync)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            } else if showSyncPrompt {
                Section {
                    NoticeCard(icon: "arrow.triangle.2.circlepath", tint: .pokeRed, title: "다른 기기와 실시간 동기화",
                               message: "GitHub 토큰을 한 번 넣으면 아이폰·아이패드의 기록이 자동으로 맞춰집니다.",
                               action: "설정하기", perform: openSync, dismiss: dismissSyncPrompt)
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

/// 목록 맨 위에 뜨는 안내 카드.
struct NoticeCard: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    let action: String
    let perform: () -> Void
    var dismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(tint)
                Spacer()
                if let dismiss {
                    Button(action: dismiss) { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("닫기")
                }
            }
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: perform) {
                Text(action).font(.subheadline.weight(.bold)).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.3)))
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
                        } else {
                            let owned = store.progress.unitProgress(mission)
                            if owned.have > 0 {
                                Text("모음 \(owned.have)/\(owned.need)")
                                    .font(.caption2.weight(.heavy).monospacedDigit())
                                    .foregroundStyle(Color.pokeGold)
                            }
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
