import BinderCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = MissionQuery()
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var showingSets = false
    @State private var showingFilePicker = false
    @State private var export: ExportJob?
    @State private var showingExporter = false
    @State private var confirmDevice = false
    @State private var confirmReload = false
    @State private var showingCloudSetup = false
    @State private var afterCloudSetup: CloudSetupSheet.Choice?

    private let ticker = Timer.publish(every: 12, on: .main, in: .common).autoconnect()

    private var selecting: Bool { editMode.isEditing }

    var body: some View {
        let missions = query.apply(to: store.catalog, progress: store.progress)
        let visible = Set(missions.map(\.id))
        let chosen = selection.intersection(visible)

        NavigationStack {
            MissionList(missions: missions, query: $query, selection: $selection, showingSets: $showingSets)
                .environment(\.editMode, $editMode)
                .navigationTitle(selecting ? (chosen.isEmpty ? "미션 선택" : "\(chosen.count)개 선택됨") : "미션 체크")
                .navigationBarTitleDisplayMode(selecting ? .inline : .automatic)
                .searchable(text: $query.text, prompt: "미션·카드·보상 검색 (영어)")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if selecting {
                            Button(chosen.count == visible.count && !visible.isEmpty ? "전체 해제" : "전체 선택") {
                                selection = chosen.count == visible.count ? [] : visible
                            }
                            .disabled(visible.isEmpty)
                        } else {
                            statusButton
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
        }
        .sheet(isPresented: $showingSets) {
            SetProgressSheet(selection: $query.set)
        }
        .sheet(isPresented: $showingCloudSetup, onDismiss: runCloudSetupChoice) {
            CloudSetupSheet(hasRecords: !store.progress.done.isEmpty) { choice in
                afterCloudSetup = choice
                showingCloudSetup = false
            }
        }
        .onAppear { checkCloudSetup() }
        .onChange(of: store.location) { _ in checkCloudSetup() }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task { await store.open(url) }
        }
        .fileExporter(isPresented: $showingExporter, document: export?.file, contentType: .json,
                      defaultFilename: export?.filename) { result in
            guard let job = export else { return }
            export = nil
            switch result {
            case .success(let url):
                switch job.kind {
                case .linkCopy: Task { await store.linkExported(url, expected: job.file.text) }
                case .copy: store.notice = "사본을 저장했습니다."
                }
            case .failure:
                store.notice = "파일을 저장하지 않았습니다."
            }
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

    private func endSelection() {
        withAnimation { editMode = .inactive }
        selection = []
    }

    private func checkCloudSetup() {
        guard store.needsCloudSetup, !showingCloudSetup, !showingExporter, !showingFilePicker, export == nil else { return }
        showingCloudSetup = true
    }

    private func runCloudSetupChoice() {
        guard let choice = afterCloudSetup else { return }
        afterCloudSetup = nil
        switch choice {
        case .create: startExport(.linkCopy)
        case .open: showingFilePicker = true
        case .device: store.preferDevice()
        }
    }

    private func startExport(_ kind: ExportJob.Kind) {
        export = ExportJob(kind: kind, file: TextFile(text: store.snapshot()))
        showingExporter = true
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
    @Binding var showingSets: Bool
    @State private var confirmAll: Bool?

    var body: some View {
        let groups = store.catalog.sets.compactMap { set -> MissionGroup? in
            let items = missions.filter { $0.set == set.code }
            return items.isEmpty ? nil : MissionGroup(set: set, missions: items)
        }
        let scope = store.catalog.missions(in: query.set).filter { query.kind == nil || $0.kind == query.kind }
        let stats = MissionStats(missions: scope, progress: store.progress)

        List(selection: $selection) {
            Section {
                if let notice = store.notice {
                    NoticeBanner(text: notice, undoTitle: store.undoTitle) {
                        store.undoLast()
                    } close: {
                        store.notice = nil
                    }
                }
                StatsCard(stats: stats, title: scopeTitle, locationText: store.locationText) { showingSets = true }
                FilterBar(query: $query, count: missions.count, sets: store.catalog.sets,
                          remaining: missions.filter { !store.isDone($0) }.count,
                          done: missions.filter { store.isDone($0) }.count,
                          canEdit: store.canEdit) { done in confirmAll = done }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if groups.isEmpty {
                Section {
                    Text("해당하는 미션이 없습니다.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .listRowBackground(Color.clear)
                }
            }

            ForEach(groups) { group in
                let setStats = MissionStats(missions: group.missions, progress: store.progress)
                Section {
                    ForEach(group.missions) { mission in
                        MissionRow(mission: mission)
                            .tag(mission.id)
                    }
                } header: {
                    HStack {
                        Text("\(group.set.code) · \(group.set.name)")
                        Spacer()
                        Text("\(setStats.done)/\(setStats.total)").monospacedDigit()
                    }
                }
            }

            Section {
                FooterNote(source: store.catalog.source)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmAll != nil }, set: { if !$0 { confirmAll = nil } }),
                            titleVisibility: .visible) {
            if let done = confirmAll {
                Button(done ? "모두 달성" : "모두 해제", role: done ? nil : .destructive) {
                    Haptics.success()
                    store.mark(Set(missions.map(\.id)), done: done)
                }
            }
        } message: {
            Text("지금 필터·검색에 보이는 미션에만 적용됩니다. 바로 뒤에 되돌릴 수 있습니다.")
        }
        .navigationDestination(for: Mission.self) { mission in
            MissionDetail(mission: mission)
        }
    }

    private var confirmTitle: String {
        guard let done = confirmAll else { return "" }
        let count = missions.filter { store.isDone($0) != done }.count
        return done ? "보이는 미션 \(count)개를 모두 달성으로 표시할까요?" : "보이는 미션 \(count)개의 달성 표시를 모두 지울까요?"
    }

    private var scopeTitle: String {
        var parts = [query.set.map { "\($0) · \(store.catalog.setName($0))" } ?? "전체 확장팩"]
        if let kind = query.kind { parts.append(kind.title) }
        return parts.joined(separator: " · ")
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
                    store.toggle(mission)
                } label: {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(done ? Color.green : Color.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!store.canEdit)
                .accessibilityLabel(done ? "\(mission.title) 달성 취소" : "\(mission.title) 달성")
            }

            NavigationLink(value: mission) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(mission.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(done ? .secondary : .primary)
                        .strikethrough(done, color: .secondary)
                    HStack(spacing: 6) {
                        KindBadge(kind: mission.kind)
                        if let needed = mission.cardsNeeded {
                            Label("\(needed)", systemImage: "rectangle.portrait.on.rectangle.portrait")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("카드 \(needed)장")
                        }
                        Spacer(minLength: 4)
                    }
                    RewardStrip(rewards: mission.rewards)
                        .opacity(done ? 0.5 : 1)
                }
                .padding(.vertical, 3)
            }
        }
        .swipeActions(edge: .leading) {
            if !editing && store.canEdit {
                Button {
                    store.toggle(mission)
                } label: {
                    Label(done ? "취소" : "달성", systemImage: done ? "xmark" : "checkmark")
                }
                .tint(done ? .gray : .green)
            }
        }
    }
}

struct KindBadge: View {
    let kind: MissionKind

    var body: some View {
        Text(kind.title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var color: Color {
        switch kind {
        case .themed: return .binderAccent
        case .secret: return .orange
        }
    }
}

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
                VStack(alignment: .leading, spacing: 8) {
                    KindBadge(kind: mission.kind)
                    Text(mission.title).font(.title3.weight(.bold))
                    Text("\(mission.set) · \(store.catalog.setName(mission.set))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                Button {
                    Haptics.success()
                    store.toggle(mission)
                } label: {
                    Label(done ? "달성함 · 누르면 취소" : "달성으로 표시", systemImage: done ? "checkmark.circle.fill" : "circle")
                        .font(.headline)
                        .foregroundStyle(done ? Color.green : Color.binderAccent)
                }
                .disabled(!store.canEdit)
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
            } header: {
                Text("보상")
            }

            if mission.groups.isEmpty {
                Section("조건") {
                    Text(mission.title).font(.subheadline)
                }
            }

            ForEach(Array(mission.groups.enumerated()), id: \.offset) { item in
                RequirementSection(group: item.element, index: item.offset, total: mission.groups.count) { card in
                    zoomed = CardSelection(id: card)
                }
            }

            Section {
                Text("같은 줄에 여러 장이 있으면 그중 아무 카드나 인정됩니다. 희귀도만 다른 같은 카드도 함께 보여 줍니다. 카드를 누르면 크게 볼 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(mission.set)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $zoomed) { selection in
            CardZoom(id: selection.id)
        }
    }
}

/// 조건 묶음 하나: "모두 필요" 또는 "아래 중 N장".
struct RequirementSection: View {
    @EnvironmentObject private var store: MissionStore
    let group: RequirementGroup
    let index: Int
    let total: Int
    let zoom: (String) -> Void

    var body: some View {
        Section {
            ForEach(Array(group.slots.enumerated()), id: \.offset) { item in
                SlotRow(slot: item.element, bulleted: group.need != nil, zoom: zoom)
            }
        } header: {
            Text(title)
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
                Image(systemName: "text.badge.checkmark").foregroundStyle(Color.binderAccent)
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
                            .foregroundStyle(Color.binderAccent)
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

    var body: some View {
        let card = store.catalog.card(id)
        NavigationStack {
            VStack(spacing: 14) {
                CardImage(id: id, card: card, large: true)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 24)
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

struct NoticeBanner: View {
    let text: String
    let undoTitle: String?
    let undo: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Color.binderAccent)
            Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if undoTitle != nil {
                Button("되돌리기", action: undo)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("알림 닫기")
        }
        .padding(12)
        .background(Color.binderAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct StatsCard: View {
    let stats: MissionStats
    let title: String
    let locationText: String
    let showSets: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                Spacer()
                Button(action: showSets) {
                    Label("확장팩별", systemImage: "chart.bar.fill").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                stat("달성률", stats.percentText)
                stat("달성", "\(stats.done)")
                stat("남은 미션", "\(stats.remaining)")
                stat("전체", "\(stats.total)")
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
    @Binding var query: MissionQuery
    let count: Int
    let sets: [MissionSet]
    let remaining: Int
    let done: Int
    let canEdit: Bool
    let markAll: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("달성 여부", selection: $query.status) {
                ForEach(MissionStatus.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("전체 종류", selected: query.kind == nil) { query.kind = nil }
                    ForEach(MissionKind.allCases) { kind in
                        chip(kind.title, selected: query.kind == kind) { query.kind = kind }
                    }
                }
            }

            HStack {
                Menu {
                    Picker("확장팩", selection: $query.set) {
                        Text("전체 확장팩").tag(String?.none)
                        ForEach(sets) { Text("\($0.code) · \($0.name)").tag(String?.some($0.code)) }
                    }
                } label: {
                    Label(query.set ?? "전체 확장팩", systemImage: "square.stack.3d.up")
                }
                Spacer()
                Text("\(count)개").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Menu {
                    Button { markAll(true) } label: {
                        Label("보이는 미션 모두 달성 (\(remaining))", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(remaining == 0)
                    Button(role: .destructive) { markAll(false) } label: {
                        Label("보이는 미션 모두 해제 (\(done))", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(done == 0)
                } label: {
                    Label("모두 완료", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(!canEdit || count == 0)
            }
            .font(.subheadline)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.binderAccent : Color(.secondarySystemGroupedBackground), in: Capsule())
        }
        .buttonStyle(.borderless)
    }
}

struct SetProgressSheet: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String?

    var body: some View {
        NavigationStack {
            List {
                row(title: "전체 확장팩", set: nil)
                ForEach(store.catalog.sets) { set in
                    row(title: "\(set.code) · \(set.name)", set: set.code)
                }
            }
            .navigationTitle("확장팩별 달성률")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(title: String, set: String?) -> some View {
        let stats = MissionStats(missions: store.catalog.missions(in: set), progress: store.progress)
        return Button {
            selection = set
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    if selection == set { Image(systemName: "checkmark").foregroundStyle(Color.binderAccent) }
                    Spacer()
                    Text("\(stats.done) / \(stats.total) · \(stats.percentText)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: stats.ratio)
            }
            .padding(.vertical, 4)
        }
    }
}

/// 처음 열 때(또는 iCloud 파일에 연결되지 않았을 때) 보여 주는 저장 위치 안내.
struct CloudSetupSheet: View {
    enum Choice { case create, open, device }

    let hasRecords: Bool
    let choose: (Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "icloud.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.binderAccent)
            Text("iCloud Drive에 기록 저장")
                .font(.title2.weight(.bold))
            Text(hasRecords
                 ? "지금까지 체크한 기록은 이 기기에만 있습니다. iCloud Drive에 기록 파일을 만들면 그 뒤로는 자동으로 iCloud에 저장되고, 앱을 지워도 남습니다."
                 : "iCloud Drive에 기록 파일을 하나 만들면 그 뒤로는 자동으로 iCloud에 저장되고, 앱을 지워도 남습니다.")
                .foregroundStyle(.secondary)
            Text("다음 화면에서 위치를 iCloud Drive로 고르고 ‘저장’을 누르세요. 다른 기기에서는 ‘이미 있는 파일 열기’로 같은 파일을 고르면 됩니다.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Button { choose(.create) } label: {
                    Label("iCloud에 기록 파일 만들기", systemImage: "icloud.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                Button { choose(.open) } label: {
                    Label("이미 있는 파일 열기", systemImage: "folder")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered)
                Button("이 기기에만 저장") { choose(.device) }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .buttonBorderShape(.roundedRectangle(radius: 14))
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }
}

struct FooterNote: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("미션 이름·조건·보상은 게임의 영어 표기입니다. 기간 한정 이벤트 미션, 데일리 미션, 2026년 4월에 없어진 도감 미션, C1부터 없어진 덱 미션은 넣지 않았습니다.")
            Text("기록을 저장할 때마다 파일 앱 › 나의 iPhone › 포켓 바인더 › Backups 폴더에 날짜별 백업이 남습니다.")
            Text("미션 목록과 카드·보상 이미지 출처: \(source.isEmpty ? "Bulbapedia" : source). 카드 이미지는 처음 볼 때 내려받아 기기에 저장합니다. 비공식 앱이며 Nintendo, The Pokémon Company와 관계가 없습니다.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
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
