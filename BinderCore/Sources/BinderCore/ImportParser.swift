import Foundation

/// "보유 목록 가져오기"에 붙여 넣은 텍스트나 CSV 파일을 해석합니다.
///
/// 지원하는 형식
/// - 한 줄에 `번호,수량` (쉼표·탭·세미콜론·공백 구분, 첫 줄 `id,quantity` 머리글 허용)
/// - `Id,CardName,...` 머리글로 시작하는 8열 CSV (4번째 열이 수량, `PROMO-` 번호는 `P-`로 바꿈)
public enum ImportParser {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    public static func parse(_ text: String, catalog: CardCatalog) -> Result<[String: Int], Failure> {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var lines = body.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }

        if let first = lines.first, Pattern.test(#"^"?Id"?,"?CardName"#, first, options: .caseInsensitive) {
            lines = lines.dropFirst()
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map(convertWideRow)
        }

        var patch: [String: Int] = [:]
        for (offset, original) in lines.enumerated() {
            let line = original.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "")
            if line.isEmpty { continue }
            if offset == 0, Pattern.test(#"^(id|카드번호)[,\t](quantity|수량)$"#, line, options: .caseInsensitive) { continue }
            guard let m = Pattern.matches(#"^([a-zA-Z][a-zA-Z0-9-]{0,14})-([0-9]{1,4})[\s,;]+([0-9]{1,5})$"#, line),
                  let quantity = Int(m[3])
            else { return .failure(Failure(message: "\(offset + 1)번째 줄의 번호와 수량을 확인하세요.")) }
            let padded = String(repeating: "0", count: max(0, 3 - m[2].count)) + m[2]
            let key = m[1].uppercased() + "-" + padded
            let id = catalog.canonicalID(key) ?? key
            if patch[id] != nil { return .failure(Failure(message: "\(id) 번호가 중복됩니다.")) }
            patch[id] = quantity
        }
        if patch.isEmpty { return .failure(Failure(message: "목록을 입력하세요.")) }
        return .success(patch)
    }

    /// 8열 CSV 한 줄을 `번호,수량`으로 바꿉니다. 형식이 맞지 않으면 그 줄은 오류로 남깁니다.
    private static func convertWideRow(_ line: String) -> String {
        let cells = splitCSV(line).map { cell -> String in
            var value = cell.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") { value.removeFirst() }
            if value.hasSuffix("\"") { value.removeLast() }
            return value
        }
        guard cells.count == 8, Pattern.test(#"^[0-9]{1,5}$"#, cells[3]) else { return "INVALID" }
        var id = cells[0]
        if id.uppercased().hasPrefix("PROMO-") { id = "P-" + id.dropFirst(6) }
        return id + "," + cells[3]
    }

    /// 따옴표 안의 쉼표는 나누지 않습니다.
    static func splitCSV(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var quoted = false
        for character in line {
            if character == "\"" { quoted.toggle() }
            if character == ",", !quoted {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current)
        return cells
    }
}

/// 가져오기 전에 보여 주는 비교 결과.
public struct ImportReview: Equatable, Sendable {
    public struct Change: Equatable, Sendable, Identifiable {
        public let id: String
        public let before: Int
        public let after: Int
    }

    public let patch: [String: Int]
    public let before: Int
    public let after: Int
    /// 실제로 수량이 바뀌는 카드.
    public let changes: [Change]
    /// 목록에 없어 기존 수량을 유지하는 보유 카드.
    public let kept: [Change]

    public init(patch: [String: Int], data: CollectionData) {
        self.patch = patch
        before = data.totalCards
        var merged = data.bag
        for (id, quantity) in patch { merged[id] = quantity }
        after = merged.values.reduce(0, +)
        changes = patch.keys.sorted()
            .filter { patch[$0] != data.quantity($0) }
            .map { Change(id: $0, before: data.quantity($0), after: patch[$0]!) }
        kept = data.bag.keys.sorted()
            .filter { data.quantity($0) > 0 && patch[$0] == nil }
            .map { Change(id: $0, before: data.quantity($0), after: data.quantity($0)) }
    }

    /// 게임에 표시된 총 장수와의 차이를 포함한 요약.
    public func summary(gameTotal: Int?) -> String {
        var first = "현재 \(before)장 → 반영 후 \(after)장"
        if let gameTotal {
            let delta = after - gameTotal
            first += " / 게임 대비 \(delta > 0 ? "+" : "")\(delta)장"
        }
        return first + "\n변경 \(changes.count)종 · 목록에 없어 기존 수량을 유지하는 카드 \(kept.count)종"
    }

    public func applied(to data: CollectionData) -> CollectionData {
        var next = data
        for (id, quantity) in patch { next.bag[id] = quantity }
        return next
    }
}
