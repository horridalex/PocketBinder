import Foundation

public enum MissionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case themed, secret

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .themed: return "테마 컬렉션"
        case .secret: return "히든 미션"
        }
    }
}

/// 조건에 쓰이는 카드 한 장. 카드 표의 키(`id`)는 "A1-094" 꼴입니다.
public struct CardInfo: Hashable, Codable, Sendable {
    public let name: String
    /// ◆, ★, ♛, ✦ 기호로 적은 희귀도.
    public let rarity: String
    public let type: String
    /// Bulbapedia 이미지 파일 경로 ("e/e0/PikachuGeneticApex94.png").
    public let image: String?
    /// TCGdex에 이미지가 있는 카드.
    public let tcgdex: Bool
    /// 이 카드가 나오는 팩 (`MissionSet.packs`의 순번). 팩이 한 종류인 확장팩은 nil.
    public let packs: [Int]?

    public init(name: String, rarity: String = "", type: String = "", image: String? = nil, tcgdex: Bool = false, packs: [Int]? = nil) {
        self.name = name
        self.rarity = rarity
        self.type = type
        self.image = image
        self.tcgdex = tcgdex
        self.packs = packs
    }

    private enum CodingKeys: String, CodingKey { case name, rarity, type, image, tcgdex, packs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        rarity = try c.decodeIfPresent(String.self, forKey: .rarity) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image)
        tcgdex = try c.decodeIfPresent(Bool.self, forKey: .tcgdex) ?? false
        packs = try c.decodeIfPresent([Int].self, forKey: .packs)
    }

    /// 두 타입 카드("Psychic/Fighting")는 타입이 둘입니다.
    public var types: [String] { type.split(separator: "/").map(String.init) }

    private static let bulbapedia = "https://archives.bulbagarden.net/media/upload/"

    /// 이미지를 받을 주소. 앞에서부터 차례로 시도합니다 (TCGdex → Bulbapedia 작은 이미지 → 원본).
    public func imageURLs(id: String, large: Bool = false) -> [URL] {
        var urls: [URL?] = []
        if tcgdex, let dash = id.lastIndex(of: "-") {
            let set = id[..<dash], number = id[id.index(after: dash)...]
            urls.append(URL(string: "https://assets.tcgdex.net/en/tcgp/\(set)/\(number)/\(large ? "high" : "low").webp"))
        }
        if let image, let file = image.split(separator: "/").last {
            if !large {
                urls.append(URL(string: Self.bulbapedia + "thumb/" + Self.escape(image) + "/240px-" + Self.escape(String(file))))
            }
            urls.append(URL(string: Self.bulbapedia + Self.escape(image)))
        }
        return urls.compactMap { $0 }
    }

    private static func escape(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?#")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }
}

/// 조건 한 줄에서 인정되는 카드. 같은 카드의 다른 희귀도는 `cards`에 함께 들어 있습니다.
public struct MissionOption: Hashable, Codable, Sendable {
    public let name: String
    public let cards: [String]

    public init(name: String, cards: [String]) {
        self.name = name
        self.cards = cards
    }
}

/// 조건 한 줄. 카드 선택지 중 하나를 `count`장 모으거나, 카드로 적을 수 없는 조건(`text`)입니다.
public struct MissionSlot: Hashable, Codable, Sendable {
    public let options: [MissionOption]
    public let count: Int
    public let text: String?

    public init(options: [MissionOption] = [], count: Int = 1, text: String? = nil) {
        self.options = options
        self.count = count
        self.text = text
    }

    private enum CodingKeys: String, CodingKey { case options, count, text }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        options = try c.decodeIfPresent([MissionOption].self, forKey: .options) ?? []
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
        text = try c.decodeIfPresent(String.self, forKey: .text)
    }

    /// 조건을 채우는 데 필요한 장수. 문장으로 된 조건은 앞의 숫자("2 of any …")를 씁니다.
    public var cardsNeeded: Int? {
        guard let text else { return count }
        let words = text.split(separator: " ")
        if let first = words.first, let n = Int(first) { return n }
        if words.count > 3, words[0] == "One", words[1] == "of", words[2] == "each", let n = Int(words[3]) { return n }
        return nil
    }
}

/// 조건 묶음. `need`가 없으면 모든 줄이 필요하고, 있으면 그중 `need`장이 필요합니다.
/// `mix`는 "N in any combination of": 아래 카드를 섞어서 N장이면 됩니다.
public struct RequirementGroup: Hashable, Codable, Sendable {
    public let need: Int?
    public let mix: Bool
    public let note: String?
    public let slots: [MissionSlot]

    public init(need: Int? = nil, mix: Bool = false, note: String? = nil, slots: [MissionSlot]) {
        self.need = need
        self.mix = mix
        self.note = note
        self.slots = slots
    }

    private enum CodingKeys: String, CodingKey { case need, mix, note, slots }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        need = try c.decodeIfPresent(Int.self, forKey: .need)
        mix = try c.decodeIfPresent(Bool.self, forKey: .mix) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
        slots = try c.decode([MissionSlot].self, forKey: .slots)
    }

    public var cardsNeeded: Int? {
        if let need { return need }
        var total = 0
        for slot in slots {
            guard let n = slot.cardsNeeded else { return nil }
            total += n
        }
        return total
    }
}

/// 보상 한 가지. `icon`은 앱에 들어 있는 아이콘 이름, `card`는 보상으로 받는 카드입니다.
public struct Reward: Hashable, Codable, Sendable {
    public let label: String
    public let num: Int?
    public let icon: String?
    public let card: String?

    public init(label: String, num: Int? = nil, icon: String? = nil, card: String? = nil) {
        self.label = label
        self.num = num
        self.icon = icon
        self.card = card
    }
}

/// 미션 한 개. 이름·조건·보상은 게임의 영어 표기를 그대로 씁니다.
public struct Mission: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let set: String
    public let kind: MissionKind
    public let title: String
    public let groups: [RequirementGroup]
    public let rewards: [Reward]

    public init(id: String, set: String, kind: MissionKind, title: String,
                groups: [RequirementGroup] = [], rewards: [Reward] = []) {
        self.id = id
        self.set = set
        self.kind = kind
        self.title = title
        self.groups = groups
        self.rewards = rewards
    }

    /// 필요한 카드 장수. 셀 수 없는 조건이 있으면 nil.
    public var cardsNeeded: Int? {
        guard !groups.isEmpty else { return nil }
        var total = 0
        for group in groups {
            guard let n = group.cardsNeeded else { return nil }
            total += n
        }
        return total
    }

    /// 검색에 쓰는 글: 이름, 카드 이름, 조건 문장, 보상.
    public var searchText: String {
        var parts = [title]
        for group in groups {
            if let note = group.note { parts.append(note) }
            for slot in group.slots {
                if let text = slot.text { parts.append(text) }
                parts += slot.options.map(\.name)
            }
        }
        parts += rewards.map(\.label)
        return parts.joined(separator: "\n").lowercased()
    }
}

public struct MissionSet: Identifiable, Hashable, Codable, Sendable {
    public let code: String
    public let name: String
    /// 공식 카드 수 ("001/226"의 226). 카드가 없는 시리즈 공통 묶음은 nil.
    public let size: Int?
    /// 팩이 여러 종류인 확장팩의 팩 이름.
    public let packs: [String]?
    public var id: String { code }

    /// "A 시리즈", "B 시리즈" … 특별 팩(SP1 등)은 "특별 팩", 여러 시리즈에 걸친 미션(MS)은 "여러 시리즈".
    public var series: String {
        if code.hasPrefix("SP") { return "특별 팩" }
        if code == "MS" { return "여러 시리즈" }
        return code.first.map { "\($0) 시리즈" } ?? code
    }

    public init(code: String, name: String, size: Int? = nil, packs: [String]? = nil) {
        self.code = code
        self.name = name
        self.size = size
        self.packs = packs
    }
}

public struct SetSeries: Identifiable, Hashable, Sendable {
    public let title: String
    public let sets: [MissionSet]
    public var id: String { title }
}

/// 앱에 포함된 미션 목록 (`missions.json`).
public struct MissionCatalog: Sendable {
    public let sets: [MissionSet]
    public let missions: [Mission]
    public let cards: [String: CardInfo]
    public let source: String
    private let setNames: [String: String]
    private let search: [String: String]
    private let cardsBySet: [String: [String]]
    private let missionsByCard: [String: [Int]]

    public init(sets: [MissionSet], missions: [Mission], cards: [String: CardInfo] = [:], source: String = "") {
        self.sets = sets
        self.missions = missions
        self.cards = cards
        self.source = source
        setNames = Dictionary(sets.map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })
        search = Dictionary(missions.map { ($0.id, $0.searchText) }, uniquingKeysWith: { first, _ in first })
        cardsBySet = Dictionary(grouping: cards.keys, by: { MissionCatalog.split($0).set })
            .mapValues { ids in ids.sorted { MissionCatalog.split($0).number < MissionCatalog.split($1).number } }
        var byCard: [String: [Int]] = [:]
        for (index, mission) in missions.enumerated() {
            for card in Set(mission.groups.flatMap(\.slots).flatMap(\.options).flatMap(\.cards)) {
                byCard[card, default: []].append(index)
            }
        }
        missionsByCard = byCard
    }

    /// "A1-094" → ("A1", 94). 프로모("P-A-001")는 마지막 "-"에서 나눕니다.
    public static func split(_ card: String) -> (set: String, number: Int) {
        guard let dash = card.lastIndex(of: "-") else { return (card, 0) }
        return (String(card[..<dash]), Int(card[card.index(after: dash)...]) ?? 0)
    }

    // MARK: 도감

    /// 카드 목록이 있는 확장팩.
    public var cardSets: [MissionSet] { sets.filter { cardsBySet[$0.code] != nil } }

    /// 확장팩(nil이면 전체)의 카드 번호를 순서대로.
    public func cardIDs(in set: String?) -> [String] {
        if let set { return cardsBySet[set] ?? [] }
        return sets.flatMap { cardsBySet[$0.code] ?? [] }
    }

    /// 이 카드를 조건으로 쓰는 미션.
    public func missions(needing card: String) -> [Mission] { (missionsByCard[card] ?? []).map { missions[$0] } }

    /// 이 카드를 보상으로 주는 미션.
    public func missions(rewarding card: String) -> [Mission] {
        missions.filter { $0.rewards.contains { $0.card == card } }
    }

    /// 이 카드가 나오는 팩 설명.
    public func packText(_ card: String) -> String {
        let code = Self.split(card).set
        guard let set = sets.first(where: { $0.code == code }) else { return "프로모 카드" }
        guard let names = set.packs else { return "\(set.name) 팩" }
        let found = (cards[card]?.packs ?? []).filter(names.indices.contains)
        if found.isEmpty { return "나오는 팩 정보 없음" }
        if found.count == names.count { return "모든 팩 (\(names.joined(separator: ", ")))" }
        return found.map { "\(names[$0]) 팩" }.joined(separator: ", ")
    }

    private struct File: Decodable {
        let source: String?
        let sets: [MissionSet]
        let cards: [String: CardInfo]?
        let missions: [Mission]
    }

    public static func decode(_ data: Data) throws -> MissionCatalog {
        let file = try JSONDecoder().decode(File.self, from: data)
        return MissionCatalog(sets: file.sets, missions: file.missions, cards: file.cards ?? [:], source: file.source ?? "")
    }

    public func setName(_ code: String) -> String { setNames[code] ?? code }

    /// 확장팩을 시리즈별로 묶습니다. 시리즈 순서는 목록에 처음 나오는 순서이고 특별 팩은 맨 뒤입니다.
    public var series: [SetSeries] { Self.group(sets) }

    /// 카드 목록이 있는 확장팩만 시리즈별로 묶습니다 (도감용).
    public var cardSeries: [SetSeries] { Self.group(cardSets) }

    private static func group(_ sets: [MissionSet]) -> [SetSeries] {
        var order: [String] = []
        var grouped: [String: [MissionSet]] = [:]
        for set in sets {
            if grouped[set.series] == nil { order.append(set.series) }
            grouped[set.series, default: []].append(set)
        }
        let sorted = order.filter { $0 != "특별 팩" } + order.filter { $0 == "특별 팩" }
        return sorted.map { SetSeries(title: $0, sets: grouped[$0] ?? []) }
    }

    public func card(_ id: String) -> CardInfo? { cards[id] }

    func searchText(_ mission: Mission) -> String { search[mission.id] ?? mission.searchText }

    public func missions(in set: String?) -> [Mission] {
        guard let set else { return missions }
        return missions.filter { $0.set == set }
    }
}
