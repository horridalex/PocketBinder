import Foundation

public enum MissionStatus: Int, CaseIterable, Identifiable, Sendable {
    case all, remaining, done

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all: return "전체"
        case .remaining: return "미달성"
        case .done: return "달성"
        }
    }
}

/// 미션 목록 화면의 검색·필터.
public struct MissionQuery: Equatable, Sendable {
    public var text: String
    public var set: String?
    public var kind: MissionKind?
    public var status: MissionStatus

    public init(text: String = "", set: String? = nil, kind: MissionKind? = nil, status: MissionStatus = .all) {
        self.text = text
        self.set = set
        self.kind = kind
        self.status = status
    }

    /// 이름, 필요한 카드, 보상, 확장팩 코드에서 검색합니다.
    public func apply(to catalog: MissionCatalog, progress: MissionProgress) -> [Mission] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.missions.filter { mission in
            if let set, mission.set != set { return false }
            if let kind, mission.kind != kind { return false }
            switch status {
            case .all: break
            case .remaining: if progress.isDone(mission) { return false }
            case .done: if !progress.isDone(mission) { return false }
            }
            guard !needle.isEmpty else { return true }
            return mission.title.lowercased().contains(needle)
                || mission.cards.lowercased().contains(needle)
                || mission.reward.lowercased().contains(needle)
                || mission.set.lowercased() == needle
        }
    }
}
