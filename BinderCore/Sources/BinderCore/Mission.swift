import Foundation

public enum MissionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case themed, secret, deck

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .themed: return "테마 컬렉션"
        case .secret: return "히든 미션"
        case .deck: return "덱 미션"
        }
    }
}

/// 미션 한 개. 이름·조건·보상은 게임의 영어 표기를 그대로 씁니다.
public struct Mission: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let set: String
    public let kind: MissionKind
    public let title: String
    /// 필요한 카드. 한 줄에 하나씩.
    public let cards: String
    public let reward: String

    public init(id: String, set: String, kind: MissionKind, title: String, cards: String = "", reward: String = "") {
        self.id = id
        self.set = set
        self.kind = kind
        self.title = title
        self.cards = cards
        self.reward = reward
    }

    public var cardLines: [String] { cards.split(separator: "\n").map(String.init) }
    public var rewardLines: [String] { reward.split(separator: "\n").map(String.init) }
}

public struct MissionSet: Identifiable, Hashable, Codable, Sendable {
    public let code: String
    public let name: String
    public var id: String { code }

    public init(code: String, name: String) {
        self.code = code
        self.name = name
    }
}

/// 앱에 포함된 미션 목록 (`missions.json`).
public struct MissionCatalog: Sendable {
    public let sets: [MissionSet]
    public let missions: [Mission]
    public let source: String
    private let setNames: [String: String]

    public init(sets: [MissionSet], missions: [Mission], source: String = "") {
        self.sets = sets
        self.missions = missions
        self.source = source
        setNames = Dictionary(sets.map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private struct File: Decodable {
        let source: String?
        let sets: [MissionSet]
        let missions: [Mission]
    }

    public static func decode(_ data: Data) throws -> MissionCatalog {
        let file = try JSONDecoder().decode(File.self, from: data)
        return MissionCatalog(sets: file.sets, missions: file.missions, source: file.source ?? "")
    }

    public func setName(_ code: String) -> String { setNames[code] ?? code }

    public func missions(in set: String?) -> [Mission] {
        guard let set else { return missions }
        return missions.filter { $0.set == set }
    }
}
