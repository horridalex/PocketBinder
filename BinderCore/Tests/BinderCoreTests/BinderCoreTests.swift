import XCTest
@testable import BinderCore

final class CollectionDataTests: XCTestCase {
    func testParsesWebAppFormat() throws {
        let raw = #"{"format":"pocket-1","time":1765790000000,"bag":{"A1-001":2,"P-A-007":0},"wishes":{"A1-004":true}}"#
        let data = try CollectionData.parse(raw)
        XCTAssertEqual(data.time, 1_765_790_000_000)
        XCTAssertEqual(data.bag, ["A1-001": 2, "P-A-007": 0])
        XCTAssertEqual(data.wishes, ["A1-004"])
    }

    func testRoundTrip() throws {
        let data = CollectionData(time: 42, bag: ["B2a-001": 3, "A1-010": 1], wishes: ["A2-100"])
        let raw = data.serialized()
        XCTAssertEqual(raw, #"{"format":"pocket-1","time":42,"bag":{"A1-010":1,"B2a-001":3},"wishes":{"A2-100":true}}"#)
        XCTAssertEqual(try CollectionData.parse(raw), data)
        XCTAssertEqual(try CollectionData.parse(CollectionData.empty.serialized()), .empty)
    }

    func testRejectsInvalidDocuments() {
        let bad = [
            "",
            "[]",
            #"{"format":"pocket-2","time":0,"bag":{},"wishes":{}}"#,
            #"{"format":"pocket-1","time":1.5,"bag":{},"wishes":{}}"#,
            #"{"format":"pocket-1","time":true,"bag":{},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":[],"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"A1-001":-1},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"A1-001":100000},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"A1-001":1.5},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"A1-001":true},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"1A-001":1},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{"A1-01":1},"wishes":{}}"#,
            #"{"format":"pocket-1","time":0,"bag":{},"wishes":{"A1-001":1}}"#,
            #"{"format":"pocket-1","time":0,"bag":{},"wishes":{"A1-001":false}}"#,
            #"{"format":"pocket-1","time":0,"bag":{}}"#,
        ]
        for raw in bad {
            XCTAssertThrowsError(try CollectionData.parse(raw), raw)
        }
    }
}

final class CatalogTests: XCTestCase {
    let catalog = CardCatalog(cards: [
        Card(id: "A1-001", name: "이상해씨", englishName: "Bulbasaur", imageBase: "https://assets.tcgdex.net/en/tcgp/A1/001"),
        Card(id: "A1-002", name: "이상해풀", englishName: "Ivysaur"),
        Card(id: "B2a-001", name: "피카츄", englishName: "Pikachu"),
        Card(id: "P-A-001", name: "몬스터볼", englishName: "Poké Ball"),
    ])

    func testSetsAndCustomCards() {
        var catalog = catalog
        XCTAssertEqual(catalog.sets, ["A1", "B2a", "P-A"])
        catalog.include(CollectionData(time: 0, bag: ["Z9-001": 1], wishes: ["A1-001"]))
        XCTAssertEqual(catalog.cards.count, 5)
        XCTAssertEqual(catalog.card("Z9-001")?.isCustom, true)
        XCTAssertEqual(catalog.sets.last, "Z9")
        XCTAssertEqual(catalog.canonicalID("B2A-001"), "B2a-001")
        XCTAssertEqual(catalog.card("A1-001")?.thumbnailURL?.absoluteString, "https://assets.tcgdex.net/en/tcgp/A1/001/low.webp")
    }

    func testStatsAndCSV() {
        let data = CollectionData(time: 0, bag: ["A1-001": 3, "B2a-001": 1], wishes: [])
        let stats = CollectionStats(cards: catalog.cards, data: data)
        XCTAssertEqual(stats.owned, 2)
        XCTAssertEqual(stats.total, 4)
        XCTAssertEqual(stats.spare, 2)
        XCTAssertEqual(stats.percentText, "50.0%")
        XCTAssertEqual(catalog.csv(for: data), "\u{FEFF}id,quantity\r\nA1-001,3\r\nA1-002,0\r\nB2a-001,1\r\nP-A-001,0")
    }

    func testQuery() {
        let data = CollectionData(time: 0, bag: ["A1-001": 1, "A1-002": 5, "P-A-001": 2], wishes: ["B2a-001"])
        XCTAssertEqual(CardQuery(text: "ivy").apply(to: catalog, data: data).map(\.id), ["A1-002"])
        XCTAssertEqual(CardQuery(text: "a1-00").apply(to: catalog, data: data).map(\.id), ["A1-001", "A1-002"])
        XCTAssertEqual(CardQuery(set: "A1").apply(to: catalog, data: data).count, 2)
        XCTAssertEqual(CardQuery(filter: .missing).apply(to: catalog, data: data).map(\.id), ["B2a-001"])
        XCTAssertEqual(CardQuery(filter: .tradable).apply(to: catalog, data: data).map(\.id), ["A1-002", "P-A-001"])
        XCTAssertEqual(CardQuery(filter: .wished).apply(to: catalog, data: data).map(\.id), ["B2a-001"])
        XCTAssertEqual(CardQuery(sort: .quantity).apply(to: catalog, data: data).map(\.id), ["A1-002", "P-A-001", "A1-001", "B2a-001"])
        XCTAssertEqual(CardQuery(sort: .name).apply(to: catalog, data: data).map(\.id), ["P-A-001", "A1-001", "A1-002", "B2a-001"])
    }

    func testDirectSearch() {
        XCTAssertEqual(CardSearch.normalizedID("a1-1"), "A1-001")
        XCTAssertEqual(CardSearch.normalizedID("B2a#12"), "B2A-012")
        XCTAssertEqual(CardSearch.normalizedID("p-a-0001"), "P-A-0001")
        XCTAssertNil(CardSearch.normalizedID("A1-0"))
        XCTAssertNil(CardSearch.normalizedID("피카츄"))

        let exact = CardSearch.run("b2a-1", catalog: catalog)
        XCTAssertEqual(exact.cards.first?.id, "B2a-001")
        XCTAssertNil(exact.newCard)

        let unknown = CardSearch.run("A1-999", catalog: catalog)
        XCTAssertEqual(unknown.newCard?.id, "A1-999")

        XCTAssertEqual(CardSearch.run("이상해", catalog: catalog).cards.map(\.id), ["A1-001", "A1-002"])
        XCTAssertEqual(CardSearch.run("poké ball", catalog: catalog).cards.map(\.id), ["P-A-001"])
        XCTAssertEqual(CardSearch.run("", catalog: catalog).cards.count, 4)
    }
}

final class ImportTests: XCTestCase {
    let catalog = CardCatalog(cards: [
        Card(id: "A1-001", name: "이상해씨"),
        Card(id: "B2a-001", name: "피카츄"),
        Card(id: "P-A-001", name: "몬스터볼"),
    ])

    func testSimpleLines() {
        let text = "id,quantity\r\nA1-001,3\nb2a-1\t2\n\n\"P-A-001\";1\nZ9-7 4"
        XCTAssertEqual(try ImportParser.parse(text, catalog: catalog).get(),
                       ["A1-001": 3, "B2a-001": 2, "P-A-001": 1, "Z9-007": 4])
    }

    func testReimportsOwnExport() {
        let data = CollectionData(time: 0, bag: ["A1-001": 2, "P-A-001": 1], wishes: [])
        XCTAssertEqual(try ImportParser.parse(catalog.csv(for: data), catalog: catalog).get(),
                       ["A1-001": 2, "B2a-001": 0, "P-A-001": 1])
    }

    func testWideCSV() {
        let text = """
        "Id","CardName","Rarity","Quantity","Set","Pack","Type","Note"
        "A1-001","Bulbasaur, the seed","◆","3","A1","Mewtwo","Grass",""
        "PROMO-A-001","Poké Ball","","2","P-A","","Item",""
        """
        XCTAssertEqual(try ImportParser.parse(text, catalog: catalog).get(), ["A1-001": 3, "P-A-001": 2])
    }

    func testErrors() {
        XCTAssertEqual(failure("A1-001,3\nhello"), "2번째 줄의 번호와 수량을 확인하세요.")
        XCTAssertEqual(failure("A1-001,3\na1-1,4"), "A1-001 번호가 중복됩니다.")
        XCTAssertEqual(failure("   "), "목록을 입력하세요.")
        XCTAssertEqual(failure("A1-001,123456"), "1번째 줄의 번호와 수량을 확인하세요.")
    }

    func testReview() {
        let data = CollectionData(time: 0, bag: ["A1-001": 1, "B2a-001": 4], wishes: [])
        let review = ImportReview(patch: ["A1-001": 3, "P-A-001": 0], data: data)
        XCTAssertEqual(review.before, 5)
        XCTAssertEqual(review.after, 7)
        XCTAssertEqual(review.changes.map(\.id), ["A1-001"])
        XCTAssertEqual(review.kept.map(\.id), ["B2a-001"])
        XCTAssertEqual(review.summary(gameTotal: 8), "현재 5장 → 반영 후 7장 / 게임 대비 -1장\n변경 1종 · 목록에 없어 기존 수량을 유지하는 카드 1종")
        XCTAssertEqual(review.applied(to: data).bag, ["A1-001": 3, "B2a-001": 4, "P-A-001": 0])
    }

    private func failure(_ text: String) -> String? {
        if case .failure(let error) = ImportParser.parse(text, catalog: catalog) { return error.message }
        return nil
    }
}
