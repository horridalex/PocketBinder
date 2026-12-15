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

// MARK: - 보유 묶음

/// 미션 조건 중 이미 모은 묶음. 대체 가능한 카드를 묶은 한 줄(또는 "섞어서 N장" 묶음 전체)을 한 단위로 체크합니다.
/// 기록은 미션 기록과 같은 `marks`에 `미션ID#묶음.줄` 키로 들어가서 함께 동기화됩니다.
public struct RequirementUnit: Hashable, Sendable {
    public let key: String
    public let group: Int
    /// nil이면 "섞어서 N장" 묶음 전체.
    public let slot: Int?
}

extension Mission {
    /// 체크할 수 있는 묶음들. "섞어서 N장" 묶음은 통째로 하나입니다.
    public var units: [RequirementUnit] {
        var units: [RequirementUnit] = []
        for (g, group) in groups.enumerated() {
            if group.mix {
                units.append(RequirementUnit(key: "\(id)#\(g)", group: g, slot: nil))
            } else {
                for s in group.slots.indices {
                    units.append(RequirementUnit(key: "\(id)#\(g).\(s)", group: g, slot: s))
                }
            }
        }
        return units
    }

    public func unit(group: Int, slot: Int?) -> RequirementUnit {
        RequirementUnit(key: slot.map { "\(id)#\(group).\($0)" } ?? "\(id)#\(group)", group: group, slot: slot)
    }
}

extension MissionProgress {
    public func has(_ unit: RequirementUnit) -> Bool { marks[unit.key]?.done ?? false }

    /// 모은 묶음 수와 필요한 묶음 수. "아래 중 N장" 묶음은 N줄만 있으면 됩니다.
    public func unitProgress(_ mission: Mission) -> (have: Int, need: Int) {
        var have = 0, need = 0
        for (g, group) in mission.groups.enumerated() {
            if group.mix {
                need += 1
                if has(mission.unit(group: g, slot: nil)) { have += 1 }
            } else {
                let required = min(group.need ?? group.slots.count, group.slots.count)
                let owned = group.slots.indices.filter { has(mission.unit(group: g, slot: $0)) }.count
                need += required
                have += min(owned, required)
            }
        }
        return (have, need)
    }

    /// 모든 묶음을 모았는지.
    public func hasAllUnits(_ mission: Mission) -> Bool {
        let p = unitProgress(mission)
        return p.need > 0 && p.have >= p.need
    }

    /// 미션 기록만 (보유 묶음 키 제외).
    public var doneMissions: Set<String> { done.filter { !$0.contains("#") } }
}
