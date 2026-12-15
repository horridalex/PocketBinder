import XCTest
@testable import BinderCore

final class MissionProgressTests: XCTestCase {
    func testRoundTrip() throws {
        let progress = MissionProgress(time: 42, done: ["B1:secret:mega-rising-museum-1", "A1:themed:first-choice"])
        let raw = progress.serialized()
        XCTAssertEqual(raw, #"{"format":"missions-1","time":42,"done":{"A1:themed:first-choice":true,"B1:secret:mega-rising-museum-1":true}}"#)
        XCTAssertEqual(try MissionProgress.parse(raw), progress)
        XCTAssertEqual(try MissionProgress.parse(MissionProgress.empty.serialized()), .empty)
    }

    func testRejectsInvalidDocuments() {
        let bad = [
            "",
            "[]",
            #"{"format":"pocket-1","time":0,"bag":{},"wishes":{}}"#,
            #"{"format":"missions-1","time":1.5,"done":{}}"#,
            #"{"format":"missions-1","time":true,"done":{}}"#,
            #"{"format":"missions-1","time":0,"done":[]}"#,
            #"{"format":"missions-1","time":0,"done":{"A1:themed:x":1}}"#,
            #"{"format":"missions-1","time":0,"done":{"A1:themed:x":false}}"#,
            #"{"format":"missions-1","time":0,"done":{"":true}}"#,
            #"{"format":"missions-1","time":0}"#,
        ]
        for raw in bad {
            XCTAssertThrowsError(try MissionProgress.parse(raw), raw)
        }
    }

    func testKeepsUnknownIDs() throws {
        let progress = try MissionProgress.parse(#"{"format":"missions-1","time":1,"done":{"Z9:themed:removed":true}}"#)
        XCTAssertEqual(progress.done, ["Z9:themed:removed"])
    }
}

final class MissionQueryTests: XCTestCase {
    let catalog = MissionCatalog(
        sets: [MissionSet(code: "A1", name: "Genetic Apex"), MissionSet(code: "B1", name: "Mega Rising")],
        missions: [
            Mission(id: "A1:themed:first-choice", set: "A1", kind: .themed, title: "First Choice",
                    cards: "Bulbasaur (#001)\nCharmander (#033)", reward: "Shinedust ×100"),
            Mission(id: "A1:secret:the-immersive-4", set: "A1", kind: .secret, title: "The Immersive 4",
                    cards: "Charizard ex (#280)", reward: "Pack Hourglass ×12"),
            Mission(id: "B1:deck:collect-cards-for-x", set: "B1", kind: .deck, title: "Collect cards for Mega Altaria ex Deck",
                    reward: "Mega Altaria ex Deck theme deck list"),
        ])
    let progress = MissionProgress(time: 0, done: ["A1:secret:the-immersive-4"])

    func ids(_ query: MissionQuery) -> [String] { query.apply(to: catalog, progress: progress).map(\.id) }

    func testFilters() {
        XCTAssertEqual(ids(MissionQuery()).count, 3)
        XCTAssertEqual(ids(MissionQuery(set: "A1")), ["A1:themed:first-choice", "A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(kind: .secret)), ["A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(status: .done)), ["A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(status: .remaining)), ["A1:themed:first-choice", "B1:deck:collect-cards-for-x"])
        XCTAssertEqual(ids(MissionQuery(set: "A1", status: .remaining)), ["A1:themed:first-choice"])
    }

    func testSearch() {
        XCTAssertEqual(ids(MissionQuery(text: "charmander")), ["A1:themed:first-choice"])
        XCTAssertEqual(ids(MissionQuery(text: "  hourglass ")), ["A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(text: "altaria")), ["B1:deck:collect-cards-for-x"])
        XCTAssertEqual(ids(MissionQuery(text: "b1")), ["B1:deck:collect-cards-for-x"])
    }

    func testStats() {
        let stats = MissionStats(missions: catalog.missions(in: "A1"), progress: progress)
        XCTAssertEqual(stats.total, 2)
        XCTAssertEqual(stats.done, 1)
        XCTAssertEqual(stats.remaining, 1)
        XCTAssertEqual(stats.percentText, "50.0%")
        XCTAssertEqual(catalog.setName("B1"), "Mega Rising")
    }
}

/// 앱에 들어가는 실제 missions.json을 검사합니다.
final class BundledMissionsTests: XCTestCase {
    func testBundledFile() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/missions.json")
        let catalog = try MissionCatalog.decode(Data(contentsOf: url))
        XCTAssertGreaterThan(catalog.missions.count, 800)
        XCTAssertEqual(Set(catalog.missions.map(\.id)).count, catalog.missions.count, "mission ids must be unique")
        let codes = Set(catalog.sets.map(\.code))
        XCTAssertTrue(catalog.missions.allSatisfy { codes.contains($0.set) })
        XCTAssertTrue(catalog.missions.allSatisfy { MissionProgress.isValidID($0.id) && !$0.title.isEmpty })
        XCTAssertTrue(catalog.missions.filter { $0.kind != .deck }.allSatisfy { !$0.cards.isEmpty })
        XCTAssertTrue(codes.contains("C1"))
        XCTAssertFalse(catalog.missions(in: "C1").filter { $0.kind == .secret }.isEmpty)
    }
}
