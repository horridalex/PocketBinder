import Foundation

public enum CardFilter: Int, CaseIterable, Identifiable, Sendable {
    case all, owned, missing, tradable, wished

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all: return "전체"
        case .owned: return "보유"
        case .missing: return "미보유"
        case .tradable: return "교환 후보"
        case .wished: return "★ 위시"
        }
    }

    public func accepts(_ card: Card, _ data: CollectionData) -> Bool {
        let quantity = data.quantity(card.id)
        switch self {
        case .all: return true
        case .owned: return quantity > 0
        case .missing: return quantity == 0
        case .tradable: return quantity >= 2
        case .wished: return data.wishes.contains(card.id)
        }
    }
}

public enum CardSort: Int, CaseIterable, Identifiable, Sendable {
    case number, quantity, name

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .number: return "번호순"
        case .quantity: return "보유량순"
        case .name: return "이름순"
        }
    }
}

public struct CardQuery: Equatable, Sendable {
    public var text = ""
    public var set: String?
    public var filter = CardFilter.all
    public var sort = CardSort.number

    public init(text: String = "", set: String? = nil, filter: CardFilter = .all, sort: CardSort = .number) {
        self.text = text
        self.set = set
        self.filter = filter
        self.sort = sort
    }

    /// 도감 화면의 목록. 정렬은 같은 값일 때 번호순을 유지합니다.
    public func apply(to catalog: CardCatalog, data: CollectionData) -> [Card] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = catalog.cards(in: set).filter { card in
            (needle.isEmpty || "\(card.id) \(card.name) \(card.englishName)".lowercased().contains(needle))
                && filter.accepts(card, data)
        }
        switch sort {
        case .number:
            return list
        case .quantity:
            return list.enumerated().sorted { a, b in
                let qa = data.quantity(a.element.id), qb = data.quantity(b.element.id)
                return qa != qb ? qa > qb : a.offset < b.offset
            }.map(\.element)
        case .name:
            let locale = Locale(identifier: "ko_KR")
            return list.enumerated().sorted { a, b in
                let order = a.element.name.compare(b.element.name, locale: locale)
                return order != .orderedSame ? order == .orderedAscending : a.offset < b.offset
            }.map(\.element)
        }
    }
}

/// 카드 직접 추가 화면의 검색.
public enum CardSearch {
    public struct Result: Equatable, Sendable {
        public let cards: [Card]
        /// 검색어가 도감에 없는 카드 번호일 때, 새로 추가할 카드.
        public let newCard: Card?
        public let hasMore: Bool
    }

    public static let limit = 40

    private static func compact(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// `a1-1`, `A1#001` 같은 입력을 `A1-001` 형식으로 바꿉니다. 번호가 아니면 nil입니다.
    public static func normalizedID(_ text: String) -> String? {
        guard let m = Pattern.matches(#"^([a-z][a-z0-9-]{0,14})[-#]([0-9]{1,4})$"#, compact(text)),
              let number = Int(m[2]), number > 0 else { return nil }
        return m[1].uppercased() + "-" + String(repeating: "0", count: max(0, 3 - m[2].count)) + m[2]
    }

    public static func run(_ text: String, catalog: CardCatalog) -> Result {
        let term = compact(text)
        let code = normalizedID(text)
        var matches = catalog.cards.filter { card in
            term.isEmpty
                || [card.id, card.name, card.englishName].contains { compact($0).contains(term) }
                || card.id.uppercased() == code
        }
        var newCard: Card?
        if let code {
            if let exact = matches.firstIndex(where: { $0.id.uppercased() == code }) {
                let card = matches.remove(at: exact)
                matches.insert(card, at: 0)
            } else {
                newCard = Card.custom(code)
            }
        }
        let room = newCard == nil ? limit : limit - 1
        return Result(cards: Array(matches.prefix(room)), newCard: newCard, hasMore: matches.count > room)
    }
}
