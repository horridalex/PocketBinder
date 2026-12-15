import Foundation

/// 도감. 앱에 포함된 카드 목록에 보유·위시 목록에만 있는 번호를 덧붙인 결과입니다.
public struct CardCatalog: Sendable {
    public let base: [Card]
    public private(set) var cards: [Card]
    public private(set) var sets: [String]
    private var index: [String: Int]
    private var upperIndex: [String: String]

    public init(cards: [Card]) {
        base = cards
        self.cards = []
        sets = []
        index = [:]
        upperIndex = [:]
        rebuild(extra: [])
    }

    /// 앱 번들의 `cards.json`(`[[번호, 이름, 영문명, 이미지 경로], ...]`)을 읽습니다.
    public static func decode(_ data: Data) throws -> CardCatalog {
        let rows = try JSONDecoder().decode([[String]].self, from: data)
        let cards = rows.compactMap { row -> Card? in
            guard row.count == 4 else { return nil }
            return Card(id: row[0], name: row[1], englishName: row[2], imageBase: row[3])
        }
        return CardCatalog(cards: cards)
    }

    /// 보유·위시 목록에 있지만 도감에 없는 번호를 카드로 추가합니다.
    public mutating func include(_ data: CollectionData) {
        let known = Set(base.map(\.id))
        let extra = Set(data.bag.keys).union(data.wishes).subtracting(known).sorted()
        rebuild(extra: extra)
    }

    public func card(_ id: String) -> Card? {
        index[id].map { cards[$0] }
    }

    /// 대소문자를 무시하고 번호로 찾은 도감의 정식 번호.
    public func canonicalID(_ id: String) -> String? {
        upperIndex[id.uppercased()]
    }

    public func cards(in set: String?) -> [Card] {
        guard let set, !set.isEmpty else { return cards }
        return cards.filter { $0.setCode == set }
    }

    /// 앱 내보내기용 CSV. 엑셀에서 한글이 깨지지 않도록 BOM을 붙입니다.
    public func csv(for data: CollectionData) -> String {
        "\u{FEFF}id,quantity\r\n" + cards.map { "\($0.id),\(data.quantity($0.id))" }.joined(separator: "\r\n")
    }

    private mutating func rebuild(extra: [String]) {
        cards = base + extra.map(Card.custom)
        index = [:]
        upperIndex = [:]
        var seen = Set<String>()
        sets = []
        for (offset, card) in cards.enumerated() {
            index[card.id] = offset
            upperIndex[card.id.uppercased()] = card.id
            if seen.insert(card.setCode).inserted { sets.append(card.setCode) }
        }
    }
}

/// 확장팩 하나(또는 전체)의 수집 현황.
public struct CollectionStats: Equatable, Sendable {
    public let kinds: Int
    public let owned: Int
    public let total: Int

    public init(cards: [Card], data: CollectionData) {
        kinds = cards.count
        owned = cards.filter { data.quantity($0.id) > 0 }.count
        total = cards.reduce(0) { $0 + data.quantity($1.id) }
    }

    public var spare: Int { total - owned }
    public var ratio: Double { kinds == 0 ? 0 : Double(owned) / Double(kinds) }
    public var percentText: String { String(format: "%.1f%%", ratio * 100) }
}
