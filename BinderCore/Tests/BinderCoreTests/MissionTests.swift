import XCTest
@testable import BinderCore

final class MissionProgressTests: XCTestCase {
    func testRoundTrip() throws {
        var progress = MissionProgress()
        progress.set(["B1:secret:mega-rising-museum-1", "A1:themed:first-choice"], done: true, at: 42)
        progress.set(["A1:themed:x"], done: true, at: 40)
        progress.set(["A1:themed:x"], done: false, at: 50)
        let raw = progress.serialized()
        XCTAssertEqual(raw, #"{"format":"missions-2","marks":{"A1:themed:first-choice":{"d":true,"t":42},"A1:themed:x":{"d":false,"t":50},"B1:secret:mega-rising-museum-1":{"d":true,"t":42}}}"#)
        XCTAssertEqual(try MissionProgress.parse(raw), progress)
        XCTAssertEqual(progress.done, ["A1:themed:first-choice", "B1:secret:mega-rising-museum-1"])
        XCTAssertEqual(try MissionProgress.parse(MissionProgress.empty.serialized()), .empty)
    }

    func testReadsOldFormat() throws {
        let old = try MissionProgress.parse(#"{"format":"missions-1","time":42,"done":{"A1:themed:first-choice":true}}"#)
        XCTAssertEqual(old.done, ["A1:themed:first-choice"])
        XCTAssertEqual(old.marks["A1:themed:first-choice"]?.time, 42)
    }

    func testEscapesIDs() throws {
        var progress = MissionProgress()
        progress.set(["B4a:themed:team-rocket's \"plan\""], done: true, at: 1)
        XCTAssertEqual(try MissionProgress.parse(progress.serialized()), progress)
    }

    func testMergeFollowsLatestChange() {
        var a = MissionProgress(), b = MissionProgress()
        a.set(["m1", "m2"], done: true, at: 10)
        b.set(["m1"], done: true, at: 5)
        b.set(["m1"], done: false, at: 20)   // b에서 나중에 해제
        b.set(["m3"], done: true, at: 15)
        let merged = a.merged(with: b)
        XCTAssertEqual(merged.done, ["m2", "m3"])
        XCTAssertEqual(merged, b.merged(with: a), "merge order must not matter")
        XCTAssertEqual(merged.merged(with: merged), merged)
    }

    func testSetOnlyChangesDifferentState() {
        var progress = MissionProgress(time: 10, done: ["m1"])
        XCTAssertEqual(progress.set(["m1", "m2"], done: true, at: 5), ["m2"])
        XCTAssertEqual(progress.marks["m1"]?.time, 10)
        XCTAssertEqual(progress.set(["m1"], done: false, at: 5), ["m1"])
        XCTAssertGreaterThan(progress.marks["m1"]!.time, 10, "a change always moves time forward")
    }

    func testRejectsInvalidDocuments() {
        let bad = [
            "",
            "[]",
            #"{"format":"pocket-1","time":0,"bag":{},"wishes":{}}"#,
            #"{"format":"missions-1","time":1.5,"done":{}}"#,
            #"{"format":"missions-1","time":0,"done":{"A1:themed:x":false}}"#,
            #"{"format":"missions-2","marks":[]}"#,
            #"{"format":"missions-2","marks":{"x":{"d":1,"t":0}}}"#,
            #"{"format":"missions-2","marks":{"x":{"d":true}}}"#,
            #"{"format":"missions-2","marks":{"":{"d":true,"t":0}}}"#,
        ]
        for raw in bad {
            XCTAssertThrowsError(try MissionProgress.parse(raw), raw)
        }
    }

    func testKeepsUnknownIDs() throws {
        let progress = try MissionProgress.parse(#"{"format":"missions-2","marks":{"Z9:themed:removed":{"d":true,"t":1}}}"#)
        XCTAssertEqual(progress.done, ["Z9:themed:removed"])
    }
}

final class MissionQueryTests: XCTestCase {
    static func slot(_ name: String, _ cards: String...) -> MissionSlot {
        MissionSlot(options: [MissionOption(name: name, cards: cards)])
    }

    let catalog = MissionCatalog(
        sets: [MissionSet(code: "A1", name: "Genetic Apex"), MissionSet(code: "B1", name: "Mega Rising")],
        missions: [
            Mission(id: "A1:themed:first-choice", set: "A1", kind: .themed, title: "First Choice",
                    groups: [RequirementGroup(slots: [slot("Bulbasaur", "A1-001", "A1-227"), slot("Charmander", "A1-033")])],
                    rewards: [Reward(label: "Shinedust", num: 100, icon: "reward-icon-shinedust")]),
            Mission(id: "A1:secret:the-immersive-4", set: "A1", kind: .secret, title: "The Immersive 4",
                    groups: [RequirementGroup(slots: [slot("Charizard ex", "A1-280")])],
                    rewards: [Reward(label: "Pack Hourglass", num: 12)]),
            Mission(id: "B1:themed:altaria", set: "B1", kind: .themed, title: "Soaring Skies",
                    groups: [RequirementGroup(need: 2, slots: [slot("Mega Altaria ex", "B1-102"), slot("Swablu", "B1-196")]),
                             RequirementGroup(note: "excluding Mega Altaria ex",
                                              slots: [MissionSlot(text: "3 of any Colorless Pokémon cards available in the expansion")])],
                    rewards: [Reward(label: "Wonder Hourglass", num: 12)]),
        ])
    let progress = MissionProgress(time: 0, done: ["A1:secret:the-immersive-4"])

    func ids(_ query: MissionQuery) -> [String] { query.apply(to: catalog, progress: progress).map(\.id) }

    func testFilters() {
        XCTAssertEqual(ids(MissionQuery()).count, 3)
        XCTAssertEqual(ids(MissionQuery(set: "A1")), ["A1:themed:first-choice", "A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(kind: .secret)), ["A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(status: .done)), ["A1:secret:the-immersive-4"])
        XCTAssertEqual(ids(MissionQuery(status: .remaining)), ["A1:themed:first-choice", "B1:themed:altaria"])
        XCTAssertEqual(ids(MissionQuery(set: "A1", status: .remaining)), ["A1:themed:first-choice"])
    }

    func testSearch() {
        XCTAssertEqual(ids(MissionQuery(text: "charmander")), ["A1:themed:first-choice"])
        XCTAssertEqual(ids(MissionQuery(text: "  hourglass ")), ["A1:secret:the-immersive-4", "B1:themed:altaria"])
        XCTAssertEqual(ids(MissionQuery(text: "colorless")), ["B1:themed:altaria"])
        XCTAssertEqual(ids(MissionQuery(text: "b1")), ["B1:themed:altaria"])
    }

    func testCardsNeeded() {
        XCTAssertEqual(catalog.missions[0].cardsNeeded, 2)
        XCTAssertEqual(catalog.missions[2].cardsNeeded, 5)
        XCTAssertEqual(MissionSlot(options: [], count: 3).cardsNeeded, 3)
        XCTAssertNil(MissionSlot(text: "Collect 1 card of every Generation I Pokémon").cardsNeeded)
        XCTAssertEqual(MissionSlot(text: "One of each 75 Pokémon ex cards available in the expansion.").cardsNeeded, 75)
    }

    func testCardImageURL() {
        let card = CardInfo(name: "Pikachu", image: "e/e0/PikachuGeneticApex94.png", tcgdex: true)
        XCTAssertEqual(card.imageURLs(id: "A1-094").map(\.absoluteString), [
            "https://assets.tcgdex.net/en/tcgp/A1/094/low.webp",
            "https://archives.bulbagarden.net/media/upload/thumb/e/e0/PikachuGeneticApex94.png/240px-PikachuGeneticApex94.png",
            "https://archives.bulbagarden.net/media/upload/e/e0/PikachuGeneticApex94.png",
        ])
        XCTAssertEqual(card.imageURLs(id: "A1-094", large: true).first?.absoluteString,
                       "https://assets.tcgdex.net/en/tcgp/A1/094/high.webp")
        XCTAssertTrue(CardInfo(name: "x").imageURLs(id: "A1-001").isEmpty)
    }

    func testSeries() {
        let catalog = MissionCatalog(sets: [MissionSet(code: "A1", name: "a"), MissionSet(code: "SP1", name: "s"),
                                            MissionSet(code: "A1a", name: "b"), MissionSet(code: "B1", name: "c")],
                                     missions: [])
        XCTAssertEqual(catalog.series.map(\.title), ["A 시리즈", "B 시리즈", "특별 팩"])
        XCTAssertEqual(catalog.series.first?.sets.map(\.code), ["A1", "A1a"])
    }

    func testOwnedCardsFillMissions() {
        let first = catalog.missions[0]
        var progress = MissionProgress.empty
        XCTAssertEqual(progress.setCards(["A1-227"], owned: true, in: catalog, at: 1), [])
        XCTAssertTrue(progress.owns("A1-227"))
        XCTAssertTrue(progress.isFilledByCards(first.unit(group: 0, slot: 0), in: first))
        XCTAssertEqual(progress.unitProgress(first).have, 1)
        XCTAssertEqual(progress.setCards(["A1-033"], owned: true, in: catalog, at: 2), [first.id])
        XCTAssertTrue(progress.isDone(first))
        XCTAssertEqual(progress.doneMissions, [first.id])
        // 문장 조건이 남은 미션은 저절로 달성되지 않습니다.
        XCTAssertEqual(progress.setCards(["B1-102", "B1-196"], owned: true, in: catalog, at: 3), [])
        XCTAssertEqual(progress.setCards(["A1-033"], owned: false, in: catalog, at: 4), [])
        XCTAssertFalse(progress.owns("A1-033"))
        XCTAssertEqual(progress.unitProgress(first).have, 1)
        XCTAssertEqual(progress.cardStats(["A1-227", "A1-033"]), MissionStats(total: 2, done: 1))
        XCTAssertEqual(CardQuery(status: .owned).apply(to: catalog, progress: progress), [])
        XCTAssertEqual(try MissionProgress.parse(progress.serialized()), progress)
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
    private func bundled() throws -> MissionCatalog {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources")
        return try MissionCatalog.decode(Data(contentsOf: resources.appendingPathComponent("missions.json")))
    }

    func testBundledFile() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources")
        let catalog = try MissionCatalog.decode(Data(contentsOf: resources.appendingPathComponent("missions.json")))
        XCTAssertGreaterThan(catalog.missions.count, 500)
        XCTAssertEqual(Set(catalog.missions.map(\.id)).count, catalog.missions.count, "mission ids must be unique")
        let codes = Set(catalog.sets.map(\.code))
        XCTAssertTrue(catalog.missions.allSatisfy { codes.contains($0.set) })
        XCTAssertTrue(catalog.missions.allSatisfy { MissionProgress.isValidID($0.id) && !$0.title.isEmpty })
        XCTAssertTrue(catalog.missions.allSatisfy { !$0.rewards.isEmpty }, "every mission has a reward")
        XCTAssertTrue(codes.contains("C1"))
        XCTAssertFalse(catalog.missions(in: "C1").filter { $0.kind == .secret }.isEmpty)

        // 조건의 카드는 모두 카드 표에 있고 이미지가 있어야 합니다.
        for mission in catalog.missions {
            for group in mission.groups {
                if let need = group.need { XCTAssertLessThanOrEqual(need, max(group.slots.count, need), mission.id) }
                for slot in group.slots {
                    XCTAssertTrue(slot.text != nil || !slot.options.isEmpty, mission.id)
                    for card in slot.options.flatMap(\.cards) {
                        XCTAssertFalse(catalog.card(card)?.imageURLs(id: card).isEmpty ?? true, "\(mission.id) \(card)")
                    }
                }
            }
            for reward in mission.rewards {
                if let icon = reward.icon {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: resources.appendingPathComponent("Rewards/\(icon).png").path), icon)
                }
                if let card = reward.card { XCTAssertNotNil(catalog.card(card), card) }
            }
        }

        // 같은 카드의 다른 희귀도가 한 선택지로 묶여 있어야 합니다.
        let forest = try XCTUnwrap(catalog.missions.first { $0.id == "A1:themed:viridian-forest" })
        let pikachu = try XCTUnwrap(forest.groups.first?.slots.last)
        XCTAssertEqual(pikachu.options.map(\.name), ["Pikachu", "Pikachu ex"])
        XCTAssertEqual(pikachu.options.last?.cards, ["A1-096", "A1-259", "A1-281", "A1-285"])
        let ruins = try XCTUnwrap(catalog.missions.first { $0.id == "A1a:themed:forgotten-ruins" })
        XCTAssertEqual(ruins.groups.map(\.need), [nil, 9])
        XCTAssertNotNil(catalog.missions.first { $0.set == "B3b" && $0.title == "Collect 1 ★ card!" })
    }

    func testDex() throws {
        let catalog = try bundled()
        XCTAssertEqual(catalog.cardIDs(in: "A1").count, 286)
        XCTAssertEqual(catalog.cardIDs(in: "A1").first, "A1-001")
        XCTAssertEqual(catalog.cardIDs(in: "A1").last, "A1-286")
        XCTAssertFalse(catalog.cardSets.contains { ["B", "MS"].contains($0.code) })
        XCTAssertGreaterThan(catalog.cardIDs(in: nil).count, 4400)
        XCTAssertEqual(catalog.cardSeries.map(\.title), ["A 시리즈", "B 시리즈", "C 시리즈", "특별 팩"])
        XCTAssertTrue(catalog.cardSets.allSatisfy { ($0.size ?? 0) > 0 })
        for id in catalog.cardIDs(in: nil) {
            let card = try XCTUnwrap(catalog.card(id))
            XCTAssertFalse(card.name.isEmpty, id)
            XCTAssertFalse(card.type.isEmpty, id)
            XCTAssertNotNil(card.image, id)
        }
        XCTAssertEqual(catalog.packText("A1-001"), "Mewtwo 팩")
        XCTAssertEqual(catalog.packText("A1-286"), "모든 팩 (Charizard, Mewtwo, Pikachu)")
        XCTAssertEqual(catalog.packText("A1-283"), "나오는 팩 정보 없음")
        XCTAssertEqual(catalog.packText("C2-001"), "Legend of the Silver Ocean 팩")
        XCTAssertEqual(catalog.packText("P-B-094"), "프로모 카드")
        XCTAssertEqual(CardQuery(text: "#94", set: "A1").apply(to: catalog, progress: .empty), ["A1-094"])
        XCTAssertEqual(CardQuery(text: "pokedex", set: "A1").apply(to: catalog, progress: .empty),
                       CardQuery(text: "Pokédex", set: "A1").apply(to: catalog, progress: .empty))
        XCTAssertEqual(CardQuery(set: "A1", pack: 1).apply(to: catalog, progress: .empty).count, 79 + 46)
        XCTAssertTrue(CardQuery(set: "C1", type: "Fighting").apply(to: catalog, progress: .empty).contains("C1-056"))
        XCTAssertEqual(CardQuery(set: "A1", rarity: "♛").apply(to: catalog, progress: .empty).count, 3)
    }

    func testSeriesWideMissions() throws {
        let catalog = try bundled()
        XCTAssertEqual(catalog.missions(in: "B").count, 7)
        XCTAssertEqual(catalog.missions(in: "MS").count, 1)
        XCTAssertEqual(catalog.sets.first { $0.code == "MS" }?.series, "여러 시리즈")
        XCTAssertTrue(catalog.series.first { $0.title == "B 시리즈" }?.sets.contains { $0.code == "B" } ?? false)
        let meowstic = try XCTUnwrap(catalog.missions.first { $0.id == "B:secret:male-and-female-meowstic" })
        XCTAssertEqual(meowstic.groups[0].slots.map { $0.options.flatMap(\.cards) }, [["B3-066", "B3-165"], ["B4a-032", "P-B-094"]])
        XCTAssertNotNil(catalog.card("P-B-094")?.image)
    }

    func testUnits() {
        let slot = MissionSlot(options: [MissionOption(name: "A", cards: ["A1-001"])])
        let mission = Mission(id: "X:themed:m", set: "X", kind: .themed, title: "m", groups: [
            RequirementGroup(slots: [slot, slot]),
            RequirementGroup(need: 1, slots: [slot, slot, slot]),
            RequirementGroup(need: 5, mix: true, slots: [slot, slot]),
        ])
        XCTAssertEqual(mission.units.map(\.key), ["X:themed:m#0.0", "X:themed:m#0.1", "X:themed:m#1.0", "X:themed:m#1.1", "X:themed:m#1.2", "X:themed:m#2"])
        var progress = MissionProgress.empty
        XCTAssertEqual(progress.unitProgress(mission).need, 4)
        progress.set(["X:themed:m#0.0", "X:themed:m#1.0", "X:themed:m#1.2"], done: true, at: 1)
        XCTAssertEqual(progress.unitProgress(mission).have, 2)
        XCTAssertFalse(progress.hasAllUnits(mission))
        progress.set(["X:themed:m#0.1", "X:themed:m#2"], done: true, at: 2)
        XCTAssertTrue(progress.hasAllUnits(mission))
        XCTAssertFalse(progress.isDone(mission))
        XCTAssertEqual(progress.doneMissions, [])
        XCTAssertEqual(try MissionProgress.parse(progress.serialized()), progress)
    }
}
