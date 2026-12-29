import BinderCore
import Foundation
import SwiftUI

/// 미션 달성 기록을 관리합니다.
///
/// 기록은 기기(UserDefaults `missions`)에 바로 저장하고, 저장할 때마다 Documents/Backups에 날짜별 백업을 남깁니다.
/// GitHub 토큰을 넣으면 비공개 Gist 하나로 기기끼리 동기화합니다.
/// - 바꿀 때마다 곧바로 올립니다.
/// - 앱을 열거나 앞으로 가져올 때, 그리고 쓰는 동안 10초마다 최신 기록을 받아 옵니다.
/// - 미션마다 더 최근에 바꾼 쪽을 따라 합칩니다.
///
/// 1.x·2.x의 카드 수량 데이터(`collection`, `document` 키)는 건드리지 않습니다.
@MainActor
final class MissionStore: ObservableObject {
    enum SyncState: Equatable {
        case off
        case syncing
        case synced(Date)
        case offline
        case failed(String)
    }

    /// 불러온 백업 파일. 합칠지 바꿀지 고르기 전까지 들고 있습니다.
    struct ImportCandidate: Identifiable {
        let id = UUID()
        let name: String
        let progress: MissionProgress
        let newCount: Int
    }

    @Published private(set) var progress = MissionProgress.empty
    let catalog: MissionCatalog
    @Published private(set) var loaded = false
    @Published private(set) var sync = SyncState.off
    @Published var notice: String? { didSet { noticeCanUndo = false } }
    /// 지금 떠 있는 안내가 방금 한 작업이라 되돌리기 버튼을 붙일지.
    @Published private(set) var noticeCanUndo = false
    @Published var alert: String?
    @Published var pendingImport: ImportCandidate?
    /// 되돌릴 수 있는 마지막 일괄 작업의 이름.
    @Published private(set) var undoTitle: String?

    private let defaults = UserDefaults.standard
    private static let progressKey = "missions"
    private static let gistKey = "syncGistID"
    /// 3.2~3.5에서 쓰던 iCloud 파일 북마크. 남아 있으면 정리합니다.
    private static let documentKey = "missionsDocument"
    private static let deviceChosenKey = "missionsDeviceChosen"

    /// 마지막 작업이 바꾼 항목과 그 전 상태. 그 뒤에 따로 바꾼 항목은 되돌리지 않습니다.
    private var undoStates: [String: Bool] = [:]
    private var token: String?
    private var gistID: String?
    /// 마지막으로 받은(또는 올린) Gist 내용과 ETag. 바뀌지 않았으면 다시 받지 않습니다.
    private var remote: MissionProgress?
    private var etag: String?
    private var running = false
    private var again = false
    private var scheduled: Task<Void, Never>?

    init() {
        let url = Bundle.main.url(forResource: "missions", withExtension: "json")
        let catalog = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? MissionCatalog.decode($0) }
        self.catalog = catalog ?? MissionCatalog(sets: [], missions: [])
    }

    // MARK: - 상태

    var canEdit: Bool { loaded }
    var isSyncEnabled: Bool { token != nil && gistID != nil }

    var syncText: String {
        switch sync {
        case .off: return "이 기기에만 저장"
        case .syncing: return "동기화 중…"
        case .synced(let date): return "동기화됨 · " + Self.relative(date)
        case .offline: return "오프라인 · 기기에 저장됨"
        case .failed: return "동기화 오류"
        }
    }

    var issue: String? {
        if case .failed(let message) = sync { return message }
        return nil
    }

    func isDone(_ mission: Mission) -> Bool { progress.isDone(mission) }

    private static func relative(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "방금" }
        if seconds < 3600 { return "\(seconds / 60)분 전" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - 시작

    func start() async {
        guard !loaded else { return }
        let raw = defaults.string(forKey: Self.progressKey) ?? MissionProgress.empty.serialized()
        var local = (try? MissionProgress.parse(raw)) ?? .empty
        if (try? MissionProgress.parse(raw)) == nil {
            notice = "기기에 저장된 기록을 읽지 못했습니다. 메뉴의 ‘백업 불러오기’로 Backups 폴더의 파일을 불러오세요."
        }
        // iCloud 파일에 연결해 쓰던 기록은 기기 백업(Backups)에 남아 있으니 가장 최근 백업과 합칩니다.
        if defaults.data(forKey: Self.documentKey) != nil {
            defaults.removeObject(forKey: Self.documentKey)
            defaults.removeObject(forKey: Self.deviceChosenKey)
            if let latest = Backups.latest() { local = local.merged(with: latest) }
        }
        progress = local
        saveLocal()
        token = Keychain.load()
        gistID = defaults.string(forKey: Self.gistKey)
        loaded = true
        if isSyncEnabled { await syncNow() }
    }

    // MARK: - 편집

    func toggle(_ mission: Mission) {
        guard canEdit else { return }
        let before = progress
        let done = !before.isDone(mission)
        edit { $0.set([mission.id], done: done, at: Self.now()) }
        rememberUndo(since: before, title: done ? "달성 표시" : "달성 해제")
        notifyUndoable("\(mission.set) ‘\(mission.title)’ 미션을 \(done ? "달성으로 표시했습니다" : "미달성으로 바꿨습니다").")
    }

    func has(_ unit: RequirementUnit, in mission: Mission) -> Bool { progress.has(unit, in: mission) }

    func owns(_ card: String) -> Bool { progress.owns(card) }

    func cardStats(in set: String?) -> MissionStats { progress.cardStats(catalog.cardIDs(in: set)) }

    /// 도감에서 보유한 카드를 바꿉니다. 조건이 모두 채워진 미션은 함께 달성됩니다.
    func setOwned(_ cards: Set<String>, _ owned: Bool) {
        guard canEdit else { return }
        let before = progress
        let count = cards.filter { before.owns($0) != owned }.count
        guard count > 0 else { return }
        var completed = Set<String>()
        edit { completed = $0.setCards(cards, owned: owned, in: catalog, at: Self.now()) }
        rememberUndo(since: before, title: owned ? "보유 표시" : "보유 해제")
        var name = "카드 \(count)장"
        if count == 1, let id = cards.first(where: { before.owns($0) != owned }) {
            name = "\(CardTile.label(id)) \(catalog.card(id)?.name ?? "")"
        }
        var text = "‘\(name)’ \(owned ? "보유로 표시했습니다" : "미보유로 바꿨습니다")."
        if let id = completed.first {
            let title = catalog.missions.first { $0.id == id }?.title ?? ""
            text += " " + (completed.count == 1 ? "‘\(title)’ 미션을 달성했습니다." : "미션 \(completed.count)개를 달성했습니다.")
        }
        notifyUndoable(text)
    }

    /// 이미 가진 묶음을 체크합니다. 모든 묶음을 모으면 미션도 달성으로 표시합니다.
    func toggle(_ unit: RequirementUnit, in mission: Mission) {
        if progress.isFilledByCards(unit, in: mission) {
            notice = "도감에서 보유한 카드로 채워진 묶음입니다. 빼려면 카드를 눌러 보유를 해제하세요."
            return
        }
        let before = progress
        let owned = !progress.has(unit, in: mission)
        var completed = false
        edit { progress in
            let now = Self.now()
            progress.set([unit.key], done: owned, at: now)
            if owned, !progress.isDone(mission), progress.hasAllUnits(mission) {
                progress.set([mission.id], done: true, at: now)
                completed = true
            }
        }
        guard completed else { return }
        rememberUndo(since: before, title: "묶음 체크")
        notifyUndoable("모든 묶음을 모아서 미션을 달성으로 표시했습니다.")
    }

    /// 선택한 미션을 한꺼번에 달성(또는 미달성)으로 바꿉니다. 실제로 바뀐 개수를 돌려줍니다.
    @discardableResult
    func mark(_ ids: Set<String>, done: Bool) -> Int {
        guard canEdit else { return 0 }
        let before = progress
        var changed = Set<String>()
        edit { changed = $0.set(ids, done: done, at: Self.now()) }
        guard !changed.isEmpty else { return 0 }
        rememberUndo(since: before, title: done ? "일괄 달성" : "일괄 해제")
        notifyUndoable(done ? "미션 \(changed.count)개를 달성으로 표시했습니다." : "미션 \(changed.count)개의 달성 표시를 지웠습니다.")
        return changed.count
    }

    private func notifyUndoable(_ text: String) {
        notice = text
        noticeCanUndo = undoTitle != nil
    }

    private func rememberUndo(since before: MissionProgress, title: String) {
        undoStates = [:]
        for key in Set(progress.marks.keys).union(before.marks.keys) {
            let old = before.marks[key]?.done ?? false
            if old != (progress.marks[key]?.done ?? false) { undoStates[key] = old }
        }
        undoTitle = undoStates.isEmpty ? nil : title
    }

    func undoLast() {
        guard let title = undoTitle, canEdit else { return }
        // 되돌리는 것도 새 변경으로 기록해야 다른 기기에도 전해집니다.
        let now = Self.now()
        let states = undoStates
        edit { progress in
            progress.set(states.filter { $0.value }.map(\.key), done: true, at: now)
            progress.set(states.filter { !$0.value }.map(\.key), done: false, at: now)
        }
        undoStates = [:]
        undoTitle = nil
        notice = "\(title) 작업을 되돌렸습니다."
    }

    private func edit(_ body: (inout MissionProgress) -> Void) {
        guard canEdit else { return }
        var next = progress
        body(&next)
        guard next != progress else { return }
        progress = next
        saveLocal()
        scheduleSync(after: 0.4)
    }

    private func saveLocal() {
        let raw = progress.serialized()
        defaults.set(raw, forKey: Self.progressKey)
        Backups.save(raw)
    }

    private static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: - 동기화

    /// 잠깐 기다렸다가 동기화합니다. 연달아 바꾸면 한 번에 올립니다.
    func scheduleSync(after delay: Double = 0) {
        guard isSyncEnabled else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// 최신 기록을 받아 합치고, 이 기기에만 있는 변경이 있으면 올립니다.
    func syncNow() async {
        guard loaded, let token, let gistID else { return }
        if running { again = true; return }
        running = true
        defer { running = false }
        if case .synced = sync {} else { sync = .syncing }
        let client = GistClient(token: token)
        do {
            repeat {
                again = false
                var latest = remote
                switch try await client.fetch(gistID, etag: etag) {
                case .notModified:
                    break
                case .content(let text, let tag):
                    etag = tag
                    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        guard let parsed = try? MissionProgress.parse(text) else {
                            throw GistClient.Failure.invalid("Gist의 기록 파일 내용이 올바르지 않습니다. Gist에서 \(GistClient.fileName)을 확인해 주세요.")
                        }
                        latest = parsed
                    } else {
                        latest = .empty
                    }
                    remote = latest
                }
                let base = latest ?? .empty
                let merged = progress.merged(with: base)
                if merged != progress {
                    progress = merged
                    saveLocal()
                }
                if merged != base {
                    try await client.write(gistID, content: merged.serialized())
                    remote = merged
                    etag = nil  // 올린 뒤에는 다음에 새로 받아 확인합니다.
                }
            } while again
            sync = .synced(Date())
        } catch let failure as GistClient.Failure {
            sync = failure.isOffline ? .offline : .failed(failure.errorDescription ?? "동기화 오류")
            if case .notFound = failure { self.gistID = nil; defaults.removeObject(forKey: Self.gistKey); remote = nil; etag = nil }
        } catch {
            sync = .failed(Self.describe(error))
        }
    }

    /// 토큰으로 동기화를 켭니다. 이미 동기화용 Gist가 있으면 그것을 쓰고, 없으면 새로 만듭니다.
    func connect(token raw: String) async -> Bool {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { alert = "토큰을 붙여 넣어 주세요."; return false }
        sync = .syncing
        do {
            let id = try await GistClient(token: token).findOrCreate(initial: progress.serialized())
            guard Keychain.save(token) else { throw GistClient.Failure.invalid("토큰을 키체인에 저장하지 못했습니다.") }
            self.token = token
            gistID = id
            defaults.set(id, forKey: Self.gistKey)
            remote = nil
            etag = nil
            await syncNow()
            if case .synced = sync {
                notice = "동기화를 켰습니다. 다른 기기에서도 같은 토큰을 넣으면 같은 기록을 씁니다."
                return true
            }
            return false
        } catch {
            sync = isSyncEnabled ? .failed(Self.describe(error)) : .off
            alert = Self.describe(error)
            return false
        }
    }

    func disconnect() {
        scheduled?.cancel()
        Keychain.delete()
        token = nil
        gistID = nil
        remote = nil
        etag = nil
        defaults.removeObject(forKey: Self.gistKey)
        sync = .off
        notice = "동기화를 껐습니다. 기록은 이 기기에 그대로 있습니다."
    }

    // MARK: - 백업 파일

    func snapshot() -> String { progress.serialized() }

    /// 백업 사본을 읽어 합칠지 바꿀지 묻습니다.
    func readBackup(_ url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let raw: String
        do {
            raw = try FileAccess.decode(Data(contentsOf: url))
        } catch {
            alert = "파일을 읽지 못했습니다. \(Self.describe(error))"
            return
        }
        guard let parsed = try? MissionProgress.parse(raw) else {
            alert = raw.contains("\"pocket-1\"")
                ? "고른 파일은 예전 카드 수량 저장 파일이라 미션 기록으로 쓸 수 없습니다."
                : "\(url.lastPathComponent)은(는) 미션 기록 파일이 아니거나 내용이 손상되었습니다."
            return
        }
        pendingImport = ImportCandidate(name: url.lastPathComponent, progress: parsed,
                                        newCount: parsed.doneMissions.subtracting(progress.doneMissions).count)
    }

    /// 불러온 백업을 합치거나(`merge`), 이 기기 기록을 백업 내용으로 바꿉니다. 되돌릴 수 있습니다.
    func applyImport(merge: Bool) {
        guard let candidate = pendingImport else { return }
        pendingImport = nil
        let before = progress
        let now = Self.now()
        edit { progress in
            progress.set(candidate.progress.done, done: true, at: now)
            if !merge { progress.set(progress.done.subtracting(candidate.progress.done), done: false, at: now) }
        }
        rememberUndo(since: before, title: "불러오기")
        notifyUndoable(merge ? "백업을 합쳤습니다. 새로 달성 표시한 미션 \(candidate.newCount)개." : "백업 내용으로 바꿨습니다.")
    }

    /// 오류를 사용자에게 보여 줄 문장으로 바꿉니다.
    static func describe(_ error: Error) -> String {
        if let failure = error as? LocalizedError, let text = failure.errorDescription { return text }
        let ns = error as NSError
        return "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
    }
}
