import Foundation

/// 달성한 미션 기록. `missions-1` JSON 형식으로 저장합니다.
///
/// ```json
/// {"format":"missions-1","time":1765790000000,"done":{"A1:secret:the-immersive-4":true}}
/// ```
/// 앱의 미션 목록에 없는 id도 그대로 보존해서, 목록이 바뀌어도 기록이 사라지지 않게 합니다.
public struct MissionProgress: Equatable, Sendable {
    public static let format = "missions-1"
    public static let empty = MissionProgress(time: 0, done: [])

    /// 마지막 수정 시각(밀리초, Unix epoch).
    public var time: Int64
    public var done: Set<String>

    public init(time: Int64, done: Set<String>) {
        self.time = time
        self.done = done
    }

    public enum ParseError: Error, Equatable {
        case invalid
    }

    public func isDone(_ mission: Mission) -> Bool { done.contains(mission.id) }

    public static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 200 && !id.contains(where: { $0.isNewline })
    }

    public static func parse(_ raw: String) throws -> MissionProgress {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              root["format"] as? String == format,
              let time = (root["time"] as? NSNumber).flatMap(safeInteger),
              let doneObject = root["done"] as? [String: Any]
        else { throw ParseError.invalid }

        var done = Set<String>()
        for (key, value) in doneObject {
            guard isValidID(key), let flag = value as? NSNumber, isBoolean(flag), flag.boolValue else { throw ParseError.invalid }
            done.insert(key)
        }
        return MissionProgress(time: time, done: done)
    }

    /// 키를 정렬해 항상 같은 결과가 나오게 합니다.
    public func serialized() -> String {
        let doneObject = Dictionary(uniqueKeysWithValues: done.map { ($0, true) })
        let doneData = (try? JSONSerialization.data(withJSONObject: doneObject, options: [.sortedKeys])) ?? Data("{}".utf8)
        let doneText = String(decoding: doneData, as: UTF8.self)
        return #"{"format":"missions-1","time":\#(time),"done":\#(doneText)}"#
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
