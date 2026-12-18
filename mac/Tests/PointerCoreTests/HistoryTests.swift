import XCTest
@testable import PointerCore

final class HistoryTests: XCTestCase {
    func entry(_ title: String) -> HistoryEntry {
        HistoryEntry(source: "Safari", kind: "explain", title: title, body: "본문", suggestions: [])
    }

    func testNewestFirstAndCapped() {
        var log = HistoryLog()
        for i in 0..<(HistoryLog.limit + 5) { log.add(entry("\(i)")) }
        XCTAssertEqual(log.entries.count, HistoryLog.limit)
        XCTAssertEqual(log.entries.first?.title, "\(HistoryLog.limit + 4)")
    }

    func testTurnsAttachToTheirBubble() {
        var log = HistoryLog()
        let a = entry("a"), b = entry("b")
        log.add(a); log.add(b)
        log.addTurn(HistoryTurn(question: "왜?", answer: "그래서요."), to: a.id)
        XCTAssertEqual(log.entries.first { $0.id == a.id }?.turns.count, 1)
        XCTAssertEqual(log.entries.first { $0.id == b.id }?.turns.count, 0)
        log.remove(a.id)
        XCTAssertEqual(log.entries.map(\.title), ["b"])
    }

    func testRoundTripsAndToleratesBadFiles() throws {
        var log = HistoryLog()
        log.add(entry("한글 제목"))
        log.addTurn(HistoryTurn(question: "q", answer: "a"), to: log.entries[0].id)
        let back = HistoryLog.decode(try log.encoded())
        XCTAssertEqual(back.entries.map(\.title), ["한글 제목"])
        XCTAssertEqual(back.entries[0].turns, [HistoryTurn(question: "q", answer: "a")])
        XCTAssertEqual(HistoryLog.decode(Data("not json".utf8)).entries, [])
    }
}
