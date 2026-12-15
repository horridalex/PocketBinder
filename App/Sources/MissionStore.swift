import BinderCore
import Foundation
import SwiftUI

/// 미션 달성 기록과 저장 위치를 관리합니다.
///
/// 1.x·2.x의 카드 수량 데이터(`collection`, `document` 키)는 건드리지 않고 그대로 둡니다.
/// - `missions`: 기기 보관함 모드의 `missions-1` JSON 문자열
/// - `missionsDocument`: 연결한 iCloud Drive 파일의 북마크
@MainActor
final class MissionStore: ObservableObject {
    enum Location: Equatable {
        case device
        case file(name: String)
    }

    enum Phase: Equatable {
        case connecting
        case idle(String)
        case saving
        case conflict
        case failed(String)
        /// 저장 위치가 정해지지 않아 편집할 수 없는 상태.
        case disconnected(String)
    }

    @Published private(set) var progress = MissionProgress.empty
    let catalog: MissionCatalog
    @Published private(set) var location: Location?
    @Published private(set) var phase = Phase.connecting
    @Published var notice: String?
    /// 닫을 때까지 떠 있는 오류 안내 (파일을 열지 못했을 때 등).
    @Published var alert: String?
    /// 마지막 읽기·저장 실패 이유.
    @Published private(set) var lastError: String?
    /// 되돌릴 수 있는 마지막 일괄 작업의 이름.
    @Published private(set) var undoTitle: String?

    private let defaults = UserDefaults.standard
    private static let progressKey = "missions"
    private static let documentKey = "missionsDocument"
    /// 사용자가 iCloud 대신 기기 보관함을 직접 고른 경우 true.
    private static let deviceChosenKey = "missionsDeviceChosen"

    private var fileURL: URL?
    private var accessing = false
    /// 마지막으로 읽거나 쓴 파일 내용. 저장 직전에 디스크와 비교해 다른 기기의 변경을 감지합니다.
    private var current = ""
    private var pending = false
    private var writing = false
    private var reading = false
    private var undoBackup: MissionProgress?

    init() {
        let url = Bundle.main.url(forResource: "missions", withExtension: "json")
        let catalog = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? MissionCatalog.decode($0) }
        self.catalog = catalog ?? MissionCatalog(sets: [], missions: [])
    }

    // MARK: - 상태

    var canEdit: Bool {
        guard location != nil else { return false }
        switch phase {
        case .connecting, .conflict, .disconnected: return false
        default: return true
        }
    }

    var isLinkedToFile: Bool {
        if case .file = location { return true }
        return false
    }

    var statusText: String {
        switch phase {
        case .connecting: return "확인 중…"
        case .idle(let text): return text
        case .saving: return "저장 중…"
        case .conflict: return "충돌 · 확인"
        case .failed(let text): return text
        case .disconnected: return "파일 열기"
        }
    }

    var locationText: String {
        switch location {
        case .device: return "이 기기에 자동 저장 중 · 두 기기에서 쓰려면 메뉴에서 iCloud 파일로 저장하세요."
        case .file(let name): return "\(name)에 자동 저장 중 · 다른 기기에서 고치기 전에 저장 완료를 확인하세요."
        case nil:
            if case .disconnected(let message) = phase { return message }
            return "보관함 확인 중…"
        }
    }

    func isDone(_ mission: Mission) -> Bool { progress.isDone(mission) }

    /// 목록 맨 위에 보여 줄 저장 문제. 없으면 nil.
    var issue: String? {
        switch phase {
        case .disconnected(let message): return message
        case .failed(let title): return [title, lastError].compactMap { $0 }.joined(separator: "\n")
        case .conflict: return "다른 기기에서 파일을 고쳤습니다. 왼쪽 위 상태 버튼을 눌러 다시 읽거나 사본을 저장하세요."
        default: return nil
        }
    }

    /// 기본 저장 위치는 iCloud Drive 파일입니다. 아직 파일을 연결하지 않았고 기기 보관함을 직접 고르지도
    /// 않았다면 iCloud 파일을 만들도록 안내합니다.
    var needsCloudSetup: Bool {
        location == .device && phase != .connecting && !defaults.bool(forKey: Self.deviceChosenKey)
    }

    /// iCloud 대신 이 기기에만 저장하기로 합니다. 다시 묻지 않습니다.
    func preferDevice() {
        defaults.set(true, forKey: Self.deviceChosenKey)
        if location != .device { useDevice() } else { objectWillChange.send() }
    }

    // MARK: - 시작과 저장 위치

    func start() async {
        guard location == nil, phase == .connecting else { return }
        if let bookmark = defaults.data(forKey: Self.documentKey) {
            do {
                let resolved = try FileAccess.resolve(bookmark)
                if let refreshed = resolved.refreshed { defaults.set(refreshed, forKey: Self.documentKey) }
                try await link(resolved.url)
            } catch {
                phase = .disconnected("연결했던 파일을 열지 못했습니다. \(Self.describe(error))")
            }
        } else {
            useDevice()
        }
    }

    /// 기기 보관함으로 전환합니다. 기기에 저장된 기록을 불러옵니다.
    func useDevice() {
        guard !writing else { return }
        let raw = defaults.string(forKey: Self.progressKey) ?? MissionProgress.empty.serialized()
        do {
            let parsed = try MissionProgress.parse(raw)
            releaseFile()
            defaults.removeObject(forKey: Self.documentKey)
            apply(parsed, raw: raw)
            location = .device
            phase = .idle("저장 준비 완료")
        } catch {
            phase = .failed("형식 오류")
            notice = "기기에 저장된 기록을 읽지 못했습니다. 백업 파일을 열어 복구하세요."
        }
    }

    /// 파일 선택기에서 고른 파일을 연결합니다. 기기 보관함에만 있던 달성 기록은 파일에 합칩니다.
    func open(_ url: URL) async {
        // 읽기·저장이 끝날 때까지 잠깐 기다립니다 (최대 약 10초).
        for _ in 0..<50 where writing || reading {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard !writing, !reading else {
            alert = "다른 저장 작업이 끝나지 않았습니다. 잠시 뒤 다시 파일을 골라 주세요."
            return
        }
        let previous = phase
        let deviceDone = location == .device ? progress.done : []
        phase = .connecting
        do {
            try await link(url)
            notice = nil
            let extra = deviceDone.subtracting(progress.done)
            if !extra.isEmpty {
                edit { $0.done.formUnion(extra) }
                undoBackup = nil
                undoTitle = nil
                notice = "\(url.lastPathComponent)에 연결했습니다. 이 기기에서 체크한 미션 \(extra.count)개를 합쳤습니다."
            } else {
                notice = "\(url.lastPathComponent)에 연결했습니다."
            }
        } catch {
            phase = location == nil ? .disconnected("고른 파일을 열지 못했습니다. \(Self.describe(error))") : previous
            alert = Self.describe(error)
        }
    }

    /// 방금 내보낸 파일을 바로 연결합니다. 접근할 수 없으면 직접 열도록 안내합니다.
    func linkExported(_ url: URL, expected: String) async {
        let started = url.startAccessingSecurityScopedResource()
        let raw = try? await Task.detached { try FileAccess.read(url) }.value
        if started { url.stopAccessingSecurityScopedResource() }
        guard raw == expected else {
            notice = "사본을 저장했습니다. 동기화하려면 메뉴의 ‘iCloud 파일 열기’에서 방금 저장한 파일을 선택하세요."
            return
        }
        await open(url)
        if isLinkedToFile, alert == nil { notice = "iCloud 파일에 연결했습니다. 다른 기기에서는 ‘이미 있는 파일 열기’로 이 파일을 고르세요." }
    }

    private func link(_ url: URL) async throws {
        let started = url.startAccessingSecurityScopedResource()
        reading = true
        defer { reading = false }
        do {
            var raw = try await Task.detached { try FileAccess.read(url) }.value
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // 비어 있는 파일은 새 기록 파일로 씁니다.
                raw = MissionProgress.empty.serialized()
            }
            guard let parsed = try? MissionProgress.parse(raw) else {
                if raw.contains("\"pocket-1\"") {
                    throw FileAccess.Failure(message: "고른 파일은 예전 카드 수량 저장 파일이라 미션 기록으로 쓸 수 없습니다. 미션 기록은 ‘iCloud에 기록 파일 만들기’로 만든 PocketBinderMissions.json 파일입니다.")
                }
                throw FileAccess.Failure(message: "\(url.lastPathComponent)은(는) 미션 기록 파일이 아니거나 내용이 손상되었습니다. ‘iCloud에 기록 파일 만들기’로 만든 PocketBinderMissions.json 파일을 고르세요.")
            }
            let bookmark = try? FileAccess.bookmark(for: url)
            releaseFile()
            fileURL = url
            accessing = started
            if let bookmark {
                defaults.set(bookmark, forKey: Self.documentKey)
            } else {
                // 북마크를 못 만들면 이번 실행 동안만 연결합니다.
                defaults.removeObject(forKey: Self.documentKey)
                notice = "파일에 연결했지만 다음 실행 때 자동으로 다시 열 수 없습니다. 앱을 다시 열면 파일을 한 번 더 골라 주세요."
            }
            apply(parsed, raw: raw)
            location = .file(name: url.lastPathComponent)
            lastError = nil
            phase = .idle("저장 준비 완료")
        } catch {
            if started { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    private func releaseFile() {
        if accessing { fileURL?.stopAccessingSecurityScopedResource() }
        accessing = false
        fileURL = nil
    }

    private func apply(_ parsed: MissionProgress, raw: String) {
        progress = parsed
        current = raw
        pending = false
        undoBackup = nil
        undoTitle = nil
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
        guard !targets.isEmpty else { return 0 }
        guard canEdit else {
            notice = "먼저 상단의 저장 상태를 확인하세요."
            return 0
        }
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
        guard canEdit else {
            notice = "먼저 상단의 저장 상태를 확인하세요."
            return
        }
        var next = progress
        body(&next)
        next.time = Int64(Date().timeIntervalSince1970 * 1000)
        progress = next
        pending = true
        Task { await flush() }
    }

    // MARK: - 저장과 동기화

    private func flush() async {
        guard !writing, pending, location != nil else { return }
        switch phase {
        case .conflict, .disconnected, .connecting: return
        default: break
        }
        writing = true
        phase = .saving
        defer { writing = false }

        guard let url = fileURL else {
            let raw = progress.serialized()
            defaults.set(raw, forKey: Self.progressKey)
            current = raw
            pending = false
            phase = .idle("저장 완료")
            Backups.save(raw)
            return
        }

        do {
            while pending {
                let raw = progress.serialized()
                pending = false
                let disk = try await Task.detached { try FileAccess.read(url) }.value
                if disk != current {
                    pending = true
                    phase = .conflict
                    notice = "다른 기기에서 파일을 고쳤습니다. 이 기기의 변경은 아직 저장하지 않았습니다. 사본을 저장하거나 파일을 다시 읽으세요."
                    return
                }
                try await Task.detached { try FileAccess.write(raw, to: url) }.value
                current = raw
                Backups.save(raw)
            }
            phase = .idle("저장 완료")
        } catch {
            pending = true
            lastError = Self.describe(error)
            phase = .failed("저장 실패 · 재시도")
        }
    }

    /// 다른 기기에서 바꾼 내용이 있으면 불러옵니다. 앱이 앞으로 올 때와 주기적으로 호출합니다.
    func refresh(manual: Bool = false) async {
        if case .failed = phase, pending {
            if manual { await flush() }
            return
        }
        guard let url = fileURL, !writing, !reading, !pending, phase != .conflict else { return }
        reading = true
        defer { reading = false }
        let known = current
        do {
            let raw = try await Task.detached { try FileAccess.read(url) }.value
            guard known == current, !pending, !writing else { return }
            if raw != current {
                guard let parsed = try? MissionProgress.parse(raw) else {
                    phase = .failed("형식 오류")
                    notice = "연결한 파일의 내용이 올바르지 않습니다. 다른 기기에서 저장이 끝났는지 확인하세요."
                    return
                }
                apply(parsed, raw: raw)
                phase = .idle("다른 기기 변경 반영")
            } else if manual {
                phase = .idle("최신 상태")
            }
        } catch {
            lastError = Self.describe(error)
            phase = .failed("읽기 실패 · 재시도")
        }
    }

    /// 충돌 상태에서 이 기기의 변경을 버리고 파일 내용을 다시 읽습니다.
    func discardAndReload() async {
        guard phase == .conflict || pending else { return }
        pending = false
        phase = .idle("다시 읽는 중")
        await refresh(manual: true)
        if phase != .conflict { notice = nil }
    }

    func snapshot() -> String { progress.serialized() }

    /// 오류를 사용자에게 보여 줄 문장으로 바꿉니다. 원인을 찾을 수 있게 오류 코드도 붙입니다.
    static func describe(_ error: Error) -> String {
        if let failure = error as? FileAccess.Failure { return failure.message }
        let ns = error as NSError
        return "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
    }
}
