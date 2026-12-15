import BinderCore
import Foundation
import SwiftUI

/// 보유 데이터와 저장 위치를 관리합니다.
///
/// 1.x와 같은 UserDefaults 키를 사용하므로 기존 앱 위에 업데이트해도 데이터가 이어집니다.
/// - `collection`: 기기 보관함 모드의 `pocket-1` JSON 문자열
/// - `document`: 연결한 iCloud Drive 파일의 북마크
@MainActor
final class BinderStore: ObservableObject {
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

    @Published private(set) var data = CollectionData.empty
    @Published private(set) var catalog: CardCatalog
    @Published private(set) var location: Location?
    @Published private(set) var phase = Phase.connecting
    @Published var notice: String?
    /// 되돌릴 수 있는 마지막 일괄 작업의 이름 (가져오기, 일괄 추가·삭제).
    @Published private(set) var undoTitle: String?

    private let defaults = UserDefaults.standard
    private static let collectionKey = "collection"
    private static let documentKey = "document"

    private var fileURL: URL?
    private var accessing = false
    /// 마지막으로 읽거나 쓴 파일 내용. 저장 직전에 디스크와 비교해 다른 기기의 변경을 감지합니다.
    private var current = ""
    private var pending = false
    private var writing = false
    private var reading = false
    private var undoBackup: CollectionData?

    init() {
        let url = Bundle.main.url(forResource: "cards", withExtension: "json")
        let catalog = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? CardCatalog.decode($0) }
        self.catalog = catalog ?? CardCatalog(cards: [])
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
        case .file(let name): return "\(name)에 자동 저장 중 · 다른 기기에서 편집하기 전에 저장 완료를 확인하세요."
        case nil:
            if case .disconnected(let message) = phase { return message }
            return "보관함 확인 중…"
        }
    }

    func quantity(_ card: Card) -> Int { data.quantity(card.id) }
    func isWished(_ card: Card) -> Bool { data.wishes.contains(card.id) }

    // MARK: - 시작과 저장 위치

    func start() async {
        guard location == nil, phase == .connecting else { return }
        if let bookmark = defaults.data(forKey: Self.documentKey) {
            do {
                let resolved = try FileAccess.resolve(bookmark)
                if let refreshed = resolved.refreshed { defaults.set(refreshed, forKey: Self.documentKey) }
                try await link(resolved.url)
            } catch {
                phase = .disconnected("연결했던 파일을 열지 못했습니다. 메뉴에서 파일을 다시 선택하거나 기기 보관함을 사용하세요.")
            }
        } else {
            useDevice()
        }
    }

    /// 기기 보관함으로 전환합니다. 기기에 저장된 데이터를 불러옵니다.
    func useDevice() {
        guard !writing else { return }
        let raw = defaults.string(forKey: Self.collectionKey) ?? CollectionData.empty.serialized()
        do {
            let parsed = try CollectionData.parse(raw)
            releaseFile()
            defaults.removeObject(forKey: Self.documentKey)
            apply(parsed, raw: raw)
            location = .device
            phase = .idle("저장 준비 완료")
        } catch {
            phase = .failed("형식 오류")
            notice = "기기에 저장된 데이터를 읽지 못했습니다. 백업 파일을 열어 복구하세요."
        }
    }

    /// 파일 선택기에서 고른 파일을 연결합니다.
    func open(_ url: URL) async {
        guard !writing, !reading else { return }
        let previous = phase
        phase = .connecting
        do {
            try await link(url)
            notice = nil
        } catch {
            phase = location == nil ? .disconnected("파일을 열지 못했습니다. 다른 파일을 고르거나 기기 보관함을 사용하세요.") : previous
            notice = (error as? LocalizedError)?.errorDescription ?? "파일을 열지 못했습니다."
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
        if isLinkedToFile { notice = "새 파일에 연결했습니다. 다른 기기에서도 이 파일을 열면 같이 사용할 수 있습니다." }
    }

    private func link(_ url: URL) async throws {
        let started = url.startAccessingSecurityScopedResource()
        reading = true
        defer { reading = false }
        do {
            let raw = try await Task.detached { try FileAccess.read(url) }.value
            guard let parsed = try? CollectionData.parse(raw) else {
                throw FileAccess.Failure(message: "포켓 바인더 JSON 파일이 아니거나 내용이 손상되었습니다.")
            }
            let bookmark = try FileAccess.bookmark(for: url)
            releaseFile()
            fileURL = url
            accessing = started
            defaults.set(bookmark, forKey: Self.documentKey)
            apply(parsed, raw: raw)
            location = .file(name: url.lastPathComponent)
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

    private func apply(_ parsed: CollectionData, raw: String) {
        data = parsed
        var catalog = self.catalog
        catalog.include(parsed)
        self.catalog = catalog
        current = raw
        pending = false
        undoBackup = nil
        undoTitle = nil
    }

    // MARK: - 편집

    func change(_ card: Card, by delta: Int) {
        let next = min(CollectionData.maxQuantity, max(0, quantity(card) + delta))
        setQuantity(next, for: card)
    }

    func setQuantity(_ quantity: Int, for card: Card) {
        edit { $0.bag[card.id] = quantity }
    }

    func toggleWish(_ card: Card) {
        edit { data in
            if data.wishes.contains(card.id) { data.wishes.remove(card.id) } else { data.wishes.insert(card.id) }
        }
    }

    func applyImport(_ review: ImportReview) {
        guard canEdit, !review.changes.isEmpty else { return }
        bulk("가져오기") { $0 = review.applied(to: $0) }
    }

    /// 선택한 카드마다 1장씩 추가합니다. 실제로 바뀐 카드 수를 돌려줍니다.
    @discardableResult
    func addOne(to ids: Set<String>) -> Int {
        let targets = ids.filter { data.quantity($0) < CollectionData.maxQuantity }
        guard !targets.isEmpty else { return 0 }
        bulk("일괄 추가") { data in
            for id in targets { data.bag[id] = data.quantity(id) + 1 }
        }
        notice = "\(targets.count)종에 1장씩 추가했습니다."
        return targets.count
    }

    /// 선택한 카드의 보유 수량을 0장으로 만듭니다. 위시리스트는 그대로 둡니다.
    @discardableResult
    func removeAll(_ ids: Set<String>) -> Int {
        let targets = ids.filter { data.quantity($0) > 0 }
        guard !targets.isEmpty else { return 0 }
        let total = targets.reduce(0) { $0 + data.quantity($1) }
        bulk("일괄 삭제") { data in
            for id in targets { data.bag[id] = 0 }
        }
        notice = "\(targets.count)종 \(total)장을 보유 목록에서 삭제했습니다."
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

    /// 한 번에 저장되는 여러 카드 변경. 직전 상태를 남겨 되돌릴 수 있게 합니다.
    private func bulk(_ title: String, _ body: (inout CollectionData) -> Void) {
        guard canEdit else {
            notice = "먼저 상단의 저장 상태를 확인하세요."
            return
        }
        let before = data
        edit(body)
        undoBackup = before
        undoTitle = title
    }

    private func edit(_ body: (inout CollectionData) -> Void) {
        guard canEdit else {
            notice = "먼저 상단의 저장 상태를 확인하세요."
            return
        }
        var next = data
        body(&next)
        next.time = Int64(Date().timeIntervalSince1970 * 1000)
        data = next
        if !next.bag.keys.allSatisfy({ catalog.card($0) != nil }) || !next.wishes.allSatisfy({ catalog.card($0) != nil }) {
            var catalog = self.catalog
            catalog.include(next)
            self.catalog = catalog
        }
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
            // 기기 보관함
            let raw = data.serialized()
            defaults.set(raw, forKey: Self.collectionKey)
            current = raw
            pending = false
            phase = .idle("저장 완료")
            Backups.save(raw)
            return
        }

        do {
            while pending {
                let raw = data.serialized()
                pending = false
                let disk = try await Task.detached { try FileAccess.read(url) }.value
                if disk != current {
                    pending = true
                    phase = .conflict
                    notice = "다른 기기에서 파일을 수정했습니다. 이 기기의 변경은 아직 저장하지 않았습니다. 사본을 저장하거나 파일을 다시 읽으세요."
                    return
                }
                try await Task.detached { try FileAccess.write(raw, to: url) }.value
                current = raw
                Backups.save(raw)
            }
            phase = .idle("저장 완료")
        } catch {
            pending = true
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
                guard let parsed = try? CollectionData.parse(raw) else {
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

    /// 충돌이나 저장 실패 시 현재 화면의 데이터를 파일로 남기기 위한 내용.
    func snapshot() -> String { data.serialized() }
    func csv() -> String { catalog.csv(for: data) }
}
