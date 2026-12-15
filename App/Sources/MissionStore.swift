import BinderCore
import Foundation
import SwiftUI

/// 미션 달성 기록을 관리합니다.
///
/// 기록은 기기(UserDefaults `missions`)에 자동 저장하고, 저장할 때마다 Documents/Backups에 날짜별 백업을 남깁니다.
/// 직접 서명한 앱은 iCloud Drive 파일을 원래 위치에서 계속 열어 둘 권한을 받지 못하므로, iCloud에는
/// 백업 사본을 저장하고 다른 기기에서 그 사본을 불러와 합치는 방식으로 씁니다.
///
/// 1.x·2.x의 카드 수량 데이터(`collection`, `document` 키)는 건드리지 않습니다.
@MainActor
final class MissionStore: ObservableObject {
    enum Phase: Equatable {
        case loading
        case idle(String)
        case failed(String)
    }

    /// 불러온 백업. 합칠지 바꿀지 고르기 전까지 들고 있습니다.
    struct ImportCandidate: Identifiable {
        let id = UUID()
        let name: String
        let progress: MissionProgress
        /// 이 기기에 없는 달성 기록 수.
        let newCount: Int
        /// 백업에는 없고 이 기기에만 있는 달성 기록 수.
        let localOnlyCount: Int
    }

    @Published private(set) var progress = MissionProgress.empty
    let catalog: MissionCatalog
    @Published private(set) var phase = Phase.loading
    @Published var notice: String?
    @Published var alert: String?
    @Published var pendingImport: ImportCandidate?
    /// 되돌릴 수 있는 마지막 일괄 작업의 이름.
    @Published private(set) var undoTitle: String?

    private let defaults = UserDefaults.standard
    private static let progressKey = "missions"
    /// 3.2~3.5에서 쓰던 iCloud 파일 북마크. 남아 있으면 정리합니다.
    private static let documentKey = "missionsDocument"
    private static let deviceChosenKey = "missionsDeviceChosen"
    private var undoBackup: MissionProgress?

    init() {
        let url = Bundle.main.url(forResource: "missions", withExtension: "json")
        let catalog = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? MissionCatalog.decode($0) }
        self.catalog = catalog ?? MissionCatalog(sets: [], missions: [])
    }

    // MARK: - 상태

    var canEdit: Bool {
        if case .loading = phase { return false }
        return true
    }

    var statusText: String {
        switch phase {
        case .loading: return "불러오는 중…"
        case .idle(let text): return text
        case .failed(let text): return text
        }
    }

    var locationText: String {
        "이 기기에 자동 저장 · 날짜별 백업은 파일 앱 › 나의 iPhone › 포켓 바인더 › Backups. 다른 기기와 맞추려면 메뉴에서 iCloud에 백업을 저장하고 다른 기기에서 불러오세요."
    }

    var issue: String? {
        if case .failed(let text) = phase { return text }
        return nil
    }

    func isDone(_ mission: Mission) -> Bool { progress.isDone(mission) }

    // MARK: - 시작

    func start() async {
        guard phase == .loading else { return }
        let raw = defaults.string(forKey: Self.progressKey) ?? MissionProgress.empty.serialized()
        var loaded = (try? MissionProgress.parse(raw)) ?? .empty
        if (try? MissionProgress.parse(raw)) == nil {
            notice = "기기에 저장된 기록을 읽지 못했습니다. 메뉴의 ‘백업 불러오기’로 Backups 폴더의 파일을 불러오세요."
        }

        // iCloud 파일에 연결해 쓰던 기록은 기기 백업(Backups)에 남아 있으니, 가장 최근 백업과 합칩니다.
        if defaults.data(forKey: Self.documentKey) != nil {
            defaults.removeObject(forKey: Self.documentKey)
            defaults.removeObject(forKey: Self.deviceChosenKey)
            if let latest = Backups.latest(), latest.time >= loaded.time || !latest.done.isSubset(of: loaded.done) {
                loaded.done.formUnion(latest.done)
                loaded.time = max(loaded.time, latest.time)
            }
            notice = "iCloud 파일 연결 대신 기기 저장으로 바꿨습니다. 다른 기기와는 메뉴의 iCloud 백업으로 맞춰 주세요."
        }

        progress = loaded
        save()
        phase = .idle("기기에 저장됨")
    }

    // MARK: - 편집

    func toggle(_ mission: Mission) {
        edit { progress in
            if progress.done.contains(mission.id) { progress.done.remove(mission.id) } else { progress.done.insert(mission.id) }
        }
    }

    /// 선택한 미션을 한꺼번에 달성(또는 미달성)으로 바꿉니다. 실제로 바뀐 개수를 돌려줍니다.
    @discardableResult
    func mark(_ ids: Set<String>, done: Bool) -> Int {
        let targets = done ? ids.subtracting(progress.done) : ids.intersection(progress.done)
        guard !targets.isEmpty, canEdit else { return 0 }
        let before = progress
        edit { progress in
            if done { progress.done.formUnion(targets) } else { progress.done.subtract(targets) }
        }
        undoBackup = before
        undoTitle = done ? "일괄 달성" : "일괄 해제"
        notice = done ? "미션 \(targets.count)개를 달성으로 표시했습니다." : "미션 \(targets.count)개의 달성 표시를 지웠습니다."
        return targets.count
    }

    func undoLast() {
        guard let backup = undoBackup, canEdit else { return }
        let title = undoTitle ?? "작업"
        edit { $0 = backup }
        undoBackup = nil
        undoTitle = nil
        notice = "\(title)를 되돌렸습니다."
    }

    private func edit(_ body: (inout MissionProgress) -> Void) {
        guard canEdit else { return }
        var next = progress
        body(&next)
        next.time = Int64(Date().timeIntervalSince1970 * 1000)
        progress = next
        save()
    }

    private func save() {
        let raw = progress.serialized()
        defaults.set(raw, forKey: Self.progressKey)
        Backups.save(raw)
        phase = .idle("기기에 저장됨")
    }

    // MARK: - 백업

    func snapshot() -> String { progress.serialized() }

    /// 백업 사본을 읽어 합칠지 바꿀지 묻습니다. `url`은 앱으로 복사된 파일입니다.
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
            if raw.contains("\"pocket-1\"") {
                alert = "고른 파일은 예전 카드 수량 저장 파일이라 미션 기록으로 쓸 수 없습니다."
            } else {
                alert = "\(url.lastPathComponent)은(는) 미션 기록 파일이 아니거나 내용이 손상되었습니다."
            }
            return
        }
        pendingImport = ImportCandidate(name: url.lastPathComponent, progress: parsed,
                                        newCount: parsed.done.subtracting(progress.done).count,
                                        localOnlyCount: progress.done.subtracting(parsed.done).count)
    }

    /// 불러온 백업을 합치거나(`merge`), 이 기기 기록을 백업 내용으로 바꿉니다. 되돌릴 수 있습니다.
    func applyImport(merge: Bool) {
        guard let candidate = pendingImport else { return }
        pendingImport = nil
        let before = progress
        edit { progress in
            if merge { progress.done.formUnion(candidate.progress.done) } else { progress.done = candidate.progress.done }
        }
        undoBackup = before
        undoTitle = "불러오기"
        notice = merge ? "백업을 합쳤습니다. 새로 달성 표시한 미션 \(candidate.newCount)개." : "백업 내용으로 바꿨습니다."
    }

    /// 오류를 사용자에게 보여 줄 문장으로 바꿉니다. 원인을 찾을 수 있게 오류 코드도 붙입니다.
    static func describe(_ error: Error) -> String {
        if let failure = error as? FileAccess.Failure { return failure.message }
        let ns = error as NSError
        return "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
    }
}
