import Foundation

public enum OwnedStatus: Int, CaseIterable, Identifiable, Sendable {
    case all, missing, owned

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all: return "전체"
        case .missing: return "미보유"
        case .owned: return "보유"
        }
    }
}

/// 도감 화면의 검색·필터.
public struct CardQuery: Equatable, Sendable {
    public var text: String
    public var set: String?
    /// `MissionSet.packs`의 순번.
    public var pack: Int?
    public var type: String?
    public var rarity: String?
    public var status: OwnedStatus

    public init(text: String = "", set: String? = nil, pack: Int? = nil, type: String? = nil,
                rarity: String? = nil, status: OwnedStatus = .all) {
        self.text = text
        self.set = set
        self.pack = pack
        self.type = type
        self.rarity = rarity
        self.status = status
    }

    /// 카드 이름이나 번호로 찾습니다.
    public func apply(to catalog: MissionCatalog, progress: MissionProgress) -> [String] {
        let needle = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#")))
        let number = Int(needle)
        return catalog.cardIDs(in: set).filter { id in
            guard let card = catalog.card(id) else { return false }
            if let pack, card.packs?.contains(pack) != true { return false }
            if let type, !card.types.contains(type) { return false }
            if let rarity, card.rarity != rarity { return false }
            switch status {
            case .all: break
            case .missing: if progress.owns(id) { return false }
            case .owned: if !progress.owns(id) { return false }
            }
            if needle.isEmpty { return true }
            if let number { return MissionCatalog.split(id).number == number }
            return card.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
