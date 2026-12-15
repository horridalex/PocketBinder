import Foundation

/// 보유 수량과 위시리스트. 1.x 웹앱과 같은 `pocket-1` JSON 형식으로 저장합니다.
///
/// ```json
/// {"format":"pocket-1","time":1765790000000,"bag":{"A1-001":2},"wishes":{"A1-004":true}}
/// ```
public struct CollectionData: Equatable, Sendable {
    public static let format = "pocket-1"
    public static let maxQuantity = 99_999
    public static let empty = CollectionData(time: 0, bag: [:], wishes: [])

    /// 마지막 수정 시각(밀리초, Unix epoch).
    public var time: Int64
    public var bag: [String: Int]
    public var wishes: Set<String>

    public init(time: Int64, bag: [String: Int], wishes: Set<String>) {
        self.time = time
        self.bag = bag
        self.wishes = wishes
    }

    public enum ParseError: Error, Equatable {
        case invalid
    }

    /// 카드 번호 형식: 영문으로 시작하는 확장팩 코드, `-`, 3~4자리 숫자.
    public static func isValidID(_ id: String) -> Bool {
        Pattern.test(#"^[A-Za-z][A-Za-z0-9-]{0,14}-[0-9]{3,4}$"#, id)
    }

    public func quantity(_ id: String) -> Int { bag[id] ?? 0 }

    public var totalCards: Int { bag.values.reduce(0, +) }

    /// 웹앱의 `parse()`와 같은 기준으로 검사합니다. 형식이 하나라도 어긋나면 거부합니다.
    public static func parse(_ raw: String) throws -> CollectionData {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let root = object as? [String: Any],
              root["format"] as? String == format,
              let time = safeInteger(root["time"]),
              let bagObject = root["bag"] as? [String: Any],
              let wishObject = root["wishes"] as? [String: Any]
        else { throw ParseError.invalid }

        var bag: [String: Int] = [:]
        for (key, value) in bagObject {
            guard isValidID(key), let n = safeInteger(value), n >= 0, n <= Int64(maxQuantity) else { throw ParseError.invalid }
            bag[key] = Int(n)
        }
        var wishes = Set<String>()
        for (key, value) in wishObject {
            guard isValidID(key), isTrue(value) else { throw ParseError.invalid }
            wishes.insert(key)
        }
        return CollectionData(time: time, bag: bag, wishes: wishes)
    }

    /// `pocket-1` JSON 문자열. 키는 정렬해서 항상 같은 결과가 나오게 합니다.
    public func serialized() -> String {
        let bagText = bag.keys.sorted().map { "\(quote($0)):\(bag[$0]!)" }.joined(separator: ",")
        let wishText = wishes.sorted().map { "\(quote($0)):true" }.joined(separator: ",")
        return #"{"format":"pocket-1","time":\#(time),"bag":{\#(bagText)},"wishes":{\#(wishText)}}"#
    }

    private func quote(_ key: String) -> String {
        // 키는 isValidID를 통과한 영문·숫자·하이픈뿐이지만 만일을 위해 이스케이프합니다.
        let escaped = key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func safeInteger(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double.rounded() == double, abs(double) <= 9_007_199_254_740_991 else { return nil }
        return number.int64Value
    }

    private static func isTrue(_ value: Any) -> Bool {
        guard let number = value as? NSNumber, isBoolean(number) else { return false }
        return number.boolValue
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return String(cString: number.objCType) == "c" && (number == true as NSNumber || number == false as NSNumber)
        #endif
    }
}
