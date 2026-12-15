import Foundation

/// 도감에 실린 카드 한 장. 도감에 없는 번호로 추가된 카드는 `isCustom`이 참입니다.
public struct Card: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let englishName: String
    /// TCGdex 이미지 주소의 기본 경로. 실제 이미지는 `/low.webp`, `/high.webp`를 붙여 받습니다.
    public let imageBase: String
    public let isCustom: Bool

    public init(id: String, name: String, englishName: String = "", imageBase: String = "", isCustom: Bool = false) {
        self.id = id
        self.name = name
        self.englishName = englishName
        self.imageBase = imageBase
        self.isCustom = isCustom
    }

    /// 확장팩 코드. 마지막 `-` 앞부분입니다. (예: `P-A-001` → `P-A`)
    public var setCode: String {
        guard let dash = id.lastIndex(of: "-") else { return id }
        return String(id[..<dash])
    }

    public var thumbnailURL: URL? { imageBase.isEmpty ? nil : URL(string: imageBase + "/low.webp") }
    public var largeImageURL: URL? { imageBase.isEmpty ? nil : URL(string: imageBase + "/high.webp") }

    /// 도감에 없는 번호를 위한 자리표시 카드.
    public static func custom(_ id: String) -> Card {
        Card(id: id, name: id, isCustom: true)
    }
}

enum Pattern {
    static func matches(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            guard let r = Range(match.range(at: index), in: text) else { return "" }
            return String(text[r])
        }
    }

    static func test(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> Bool {
        matches(pattern, text, options: options) != nil
    }
}
