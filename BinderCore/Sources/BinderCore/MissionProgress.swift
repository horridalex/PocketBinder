import Foundation

/// 달성한 미션 기록. 미션마다 달성 여부와 마지막으로 바꾼 시각을 저장해서, 두 기기의 기록을 합칠 때
/// 미션별로 더 최근에 바꾼 쪽을 따릅니다 (`missions-2`).
///
/// ```json
/// {"format":"missions-2","marks":{"A1:secret:genetic-apex-museum-1-mewtwo":{"d":true,"t":1765790000000}}}
/// ```
/// 예전 `missions-1` 형식(`done` 목록)도 읽습니다. 목록에 없는 id도 그대로 보존합니다.
public struct MissionProgress: Equatable, Sendable {
    public static let format = "missions-2"
    public static let empty = MissionProgress()

    public struct Mark: Equatable, Sendable {
        public var done: Bool
        /// 마지막으로 바꾼 시각 (밀리초, Unix epoch).
        public var time: Int64

        public init(done: Bool, time: Int64) {
            self.done = done
            self.time = time
        }
    }

    public var marks: [String: Mark]

    public init(marks: [String: Mark] = [:]) {
        self.marks = marks
    }

    /// 모든 미션을 같은 시각에 달성한 기록으로 만듭니다 (예전 형식과 테스트용).
    public init(time: Int64, done: Set<String>) {
        marks = Dictionary(uniqueKeysWithValues: done.map { ($0, Mark(done: true, time: time)) })
    }

    public enum ParseError: Error, Equatable {
        case invalid
    }

    /// 달성한 미션 id.
    public var done: Set<String> { Set(marks.compactMap { $0.value.done ? $0.key : nil }) }

    /// 가장 최근에 바뀐 시각.
    public var time: Int64 { marks.values.map(\.time).max() ?? 0 }

    public func isDone(_ mission: Mission) -> Bool { marks[mission.id]?.done == true }

    /// 미션들의 달성 여부를 바꿉니다. 이미 같은 상태인 미션은 건드리지 않고, 바뀐 id를 돌려줍니다.
    @discardableResult
    public mutating func set<C: Collection>(_ ids: C, done: Bool, at time: Int64) -> Set<String> where C.Element == String {
        var changed = Set<String>()
        for id in ids where MissionProgress.isValidID(id) && (marks[id]?.done ?? false) != done {
            marks[id] = Mark(done: done, time: max(time, (marks[id]?.time ?? 0) + 1))
            changed.insert(id)
        }
        return changed
    }

    /// 두 기록을 합칩니다. 미션마다 더 최근에 바꾼 쪽을 따르고, 시각이 같으면 달성 쪽을 따릅니다.
    public func merged(with other: MissionProgress) -> MissionProgress {
        var result = marks
        for (id, mark) in other.marks {
            guard let mine = result[id] else { result[id] = mark; continue }
            if mark.time > mine.time || (mark.time == mine.time && mark.done && !mine.done) {
                result[id] = mark
            }
        }
        return MissionProgress(marks: result)
    }

    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 200 && !id.contains(where: { $0.isNewline })
    }

    public static func parse(_ raw: String) throws -> MissionProgress {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let format = root["format"] as? String
        else { throw ParseError.invalid }

        switch format {
        case "missions-1":
            guard let time = (root["time"] as? NSNumber).flatMap(safeInteger),
                  let doneObject = root["done"] as? [String: Any]
            else { throw ParseError.invalid }
            var done = Set<String>()
            for (key, value) in doneObject {
                guard isValidID(key), let flag = value as? NSNumber, isBoolean(flag), flag.boolValue else { throw ParseError.invalid }
                done.insert(key)
            }
            return MissionProgress(time: time, done: done)
        case format:
            guard let markObject = root["marks"] as? [String: Any] else { throw ParseError.invalid }
            var marks: [String: Mark] = [:]
            for (key, value) in markObject {
                guard isValidID(key),
                      let entry = value as? [String: Any],
                      let flag = entry["d"] as? NSNumber, isBoolean(flag),
                      let time = (entry["t"] as? NSNumber).flatMap(safeInteger)
                else { throw ParseError.invalid }
                marks[key] = Mark(done: flag.boolValue, time: time)
            }
            return MissionProgress(marks: marks)
        default:
            throw ParseError.invalid
        }
    }

    /// 키를 정렬해 항상 같은 결과가 나오게 합니다.
    public func serialized() -> String {
        let body = marks.keys.sorted().map { id -> String in
            let mark = marks[id]!
            let key = (try? JSONSerialization.data(withJSONObject: [id], options: [])).map { String(decoding: $0, as: UTF8.self) } ?? "[\"\"]"
            return "\(key.dropFirst().dropLast()):{\"d\":\(mark.done),\"t\":\(mark.time)}"
        }
        return #"{"format":"missions-2","marks":{"# + body.joined(separator: ",") + "}}"
    }

    private static func safeInteger(_ number: NSNumber) -> Int64? {
        guard !isBoolean(number) else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double.rounded() == double, abs(double) <= 9_007_199_254_740_991 else { return nil }
        return number.int64Value
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

/// 미션 묶음의 달성 현황.
public struct MissionStats: Equatable, Sendable {
    public let total: Int
    public let done: Int

    public init(missions: [Mission], progress: MissionProgress) {
        total = missions.count
        done = missions.filter(progress.isDone).count
    }

    public var remaining: Int { total - done }
    public var ratio: Double { total == 0 ? 0 : Double(done) / Double(total) }
    public var percentText: String { String(format: "%.1f%%", ratio * 100) }
}
