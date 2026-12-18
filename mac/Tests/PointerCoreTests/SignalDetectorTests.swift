import XCTest
@testable import PointerCore

final class SignalDetectorTests: XCTestCase {
    let A = Block(id: "a", text: "요금제 A는 월 9,900원이고 데이터 10GB를 제공합니다.")
    let B = Block(id: "b", text: "요금제 B는 월 14,900원이고 데이터가 무제한입니다.")

    func testDwellTriggersOnce() {
        let d = SignalDetector()
        XCTAssertNil(d.move(x: 100, y: 100, t: 0, block: A))
        XCTAssertNil(d.tick(2000))
        let r = d.tick(6500)
        XCTAssertEqual(r?.signal.kind, "dwell")
        XCTAssertNil(d.tick(12000))
    }

    func testDwellSurvivesUnreadableMoments() {
        let d = SignalDetector()
        XCTAssertNil(d.move(x: 100, y: 100, t: 0, block: nil)) // text not readable yet
        XCTAssertNil(d.move(x: 104, y: 101, t: 500, block: A))
        XCTAssertNil(d.move(x: 106, y: 102, t: 1500, block: nil)) // flicker
        XCTAssertNil(d.move(x: 105, y: 100, t: 2000, block: A))
        XCTAssertEqual(d.tick(6100)?.signal.kind, "dwell")
    }

    func testJitterKeepsDwell() {
        let d = SignalDetector()
        _ = d.move(x: 100, y: 100, t: 0, block: A)
        _ = d.move(x: 110, y: 108, t: 1000, block: A)
        XCTAssertNotNil(d.tick(6600))
    }

    func testBackAndForthTriggersCompare() {
        let d = SignalDetector()
        var t = 0.0
        var result: Trigger?
        for blk in [A, B, A, B, A] {
            let y: Double = blk.id == "a" ? 100 : 400
            _ = d.move(x: 100, y: y, t: t + 10, block: blk)
            t += 710
            result = d.move(x: 101, y: y, t: t, block: blk) ?? result
        }
        guard case let .compare(a, b, switches)? = result?.signal else { return XCTFail("no compare") }
        XCTAssertEqual(Set([a, b]), Set([A.text, B.text]))
        XCTAssertGreaterThanOrEqual(switches, 4)
    }

    func testThreeBlocksIsNotCompare() {
        let d = SignalDetector()
        let C = Block(id: "c", text: "다른 문단의 내용이 여기에 있습니다.")
        var t = 0.0
        for blk in [A, B, C, A, B, C] {
            _ = d.move(x: 0, y: 0, t: t + 10, block: blk)
            t += 710
            if case .compare? = d.move(x: 1, y: 0, t: t, block: blk)?.signal { XCTFail("unexpected compare") }
        }
    }

    func testRepeatedSelection() {
        let d = SignalDetector()
        XCTAssertNil(d.select("데이터 무제한", t: 0))
        let r = d.select("데이터가 무제한입니다", t: 5000) // the second time is enough
        XCTAssertEqual(r?.signal, .repeatedSelection(text: "데이터가 무제한입니다", count: 2))
        XCTAssertNil(d.select("데이터 무제한", t: 9000), "the same passage doesn't fire again right away")
    }

    func testSelectionWindow() {
        let d = SignalDetector()
        _ = d.select("같은 문장", t: 0)
        _ = d.select("같은 문장", t: 100_000)
        XCTAssertNil(d.select("같은 문장", t: 200_000))
    }

    func testRepeatedEditVsTyping() {
        let d = SignalDetector()
        d.edit(field: "f", value: "안녕하세요, 회의", t: 0)
        XCTAssertNil(d.flushEdits(2000))
        d.edit(field: "f", value: "안녕하세요, 회의 일정을 잡고 싶어요", t: 3000)
        XCTAssertNil(d.flushEdits(5000), "appending is not a rewrite")
        d.edit(field: "f", value: "안녕하세요, 미팅 일정을 잡고 싶어요", t: 6000)
        XCTAssertNil(d.flushEdits(8000))
        d.edit(field: "f", value: "안녕하세요, 다음 주에 미팅 가능하실까요", t: 9000, label: "메시지")
        guard case let .repeatedEdit(versions, label)? = d.flushEdits(11000)?.signal else { return XCTFail() }
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(versions.last, "안녕하세요, 다음 주에 미팅 가능하실까요")
        XCTAssertEqual(label, "메시지")
    }

    func testWindowCompareWithExcerpts() {
        let d = SignalDetector()
        var r: Trigger?
        for (i, w) in ["chrome|쿠팡", "chrome|11번가", "chrome|쿠팡", "chrome|11번가", "chrome|쿠팡"].enumerated() {
            let t = Double(i) * 3000
            r = d.focusWindow(id: w, title: w.replacingOccurrences(of: "chrome|", with: ""), t: t) ?? r
            if i < 2 { _ = d.visit(Block(id: "x\(i)", text: "\(w) 가격 정보"), t: t + 100) }
        }
        guard case let .windowCompare(a, b, switches)? = r?.signal else { return XCTFail("no window compare") }
        XCTAssertEqual(switches, 4)
        XCTAssertEqual(Set([a.title, b.title]), ["쿠팡", "11번가"])
        XCTAssertEqual(a.excerpt, "chrome|쿠팡 가격 정보")
    }

    func testContextAndReset() {
        let d = SignalDetector()
        _ = d.move(x: 0, y: 0, t: 0, block: A)
        _ = d.move(x: 300, y: 300, t: 2500, block: nil)
        _ = d.select("x y z", t: 3000)
        let r = d.select("x y z", t: 4000) // the second time is enough
        XCTAssertEqual(r?.context.map(\.kind), ["dwell", "repeated_selection"])
        d.reset()
        XCTAssertEqual(d.context(at: 6000), [])
    }

    func testFocusVersions() {
        let long = String(repeating: "가", count: 500)
        let v = SignalDetector.focusVersions([long + "회의 일정" + long, long + "미팅 일정" + long])
        XCTAssertTrue(v[0].contains("회의") && v[1].contains("미팅"))
        XCTAssertLessThan(v[0].count, 400)
    }
}

final class PrivacyAndClientTests: XCTestCase {
    func testRedactAndClean() {
        XCTAssertEqual(Privacy.redact("메일 kim@example.com 전화 010-1234-5678"), "메일 [이메일] 전화 [번호]")
        XCTAssertEqual(Privacy.clean("  a \n  b  "), "a b")
        XCTAssertEqual(Privacy.clean(String(repeating: "x", count: 2000)).count, 1201)
        XCTAssertTrue(Privacy.isSensitiveRole(role: "AXTextField", subrole: "AXSecureTextField"))
        XCTAssertTrue(Privacy.looksSensitive(label: "비밀번호 입력"))
        XCTAssertFalse(Privacy.looksSensitive(label: "메시지"))
    }

    func testRequestMatchesServerSchema() throws {
        let body = InferRequest(
            appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "요금제 비교",
            locale: "ko-KR",
            signals: [.windowCompare(a: .init(title: "쿠팡", excerpt: nil), b: .init(title: "11번가", excerpt: "x"), switches: 4)]
        )
        let req = try PointerClient(serverURL: URL(string: "https://api.example.com")!, token: "t").makeRequest(body)
        XCTAssertEqual(req.url?.absoluteString, "https://api.example.com/v1/infer")
        XCTAssertEqual(req.value(forHTTPHeaderField: "authorization"), "Bearer t")
        let json = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        let page = json["page"] as! [String: Any]
        XCTAssertEqual(page["url"] as? String, "app://com.google.Chrome")
        XCTAssertEqual(page["title"] as? String, "Google Chrome — 요금제 비교")
        let sig = (json["signals"] as! [[String: Any]])[0]
        XCTAssertEqual(sig["type"] as? String, "tab_compare")
        XCTAssertEqual((sig["a"] as! [String: Any])["title"] as? String, "쿠팡")
        XCTAssertNil((sig["a"] as! [String: Any])["excerpt"])
    }

    func testEmptyTokenIsNotConfigured() {
        let c = PointerClient(serverURL: URL(string: "http://localhost:8787")!, token: "")
        XCTAssertThrowsError(try c.makeRequest(InferRequest(appName: "a", bundleId: "b", windowTitle: "", locale: "ko", signals: [])))
    }

    func testAskRequestMatchesServerSchema() throws {
        let context = InferRequest(appName: "Notes", bundleId: "com.apple.Notes", windowTitle: "메모",
                                   locale: "ko", signals: [.dwell(text: "확률적 경사 하강법", durationMs: 5000)])
        let bubble = Inference(show: true, intent: "", kind: "explain", title: "경사 하강법", body: "손실을 줄이는 방법이에요.",
                               suggestions: [])
        let body = AskRequest(context: context, bubble: bubble,
                              history: [.init(question: "왜 확률적이야?", answer: "표본 일부만 써서요.")],
                              question: "  예시 들어줘 test@example.com ")
        let req = try PointerClient(serverURL: URL(string: "http://localhost:8787")!, token: "t").makeRequest(body, path: "v1/ask")
        XCTAssertEqual(req.url?.absoluteString, "http://localhost:8787/v1/ask")
        let json = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        XCTAssertEqual((json["bubble"] as! [String: Any])["title"] as? String, "경사 하강법")
        XCTAssertEqual((json["history"] as! [[String: Any]]).count, 1)
        XCTAssertEqual((json["signals"] as! [[String: Any]]).count, 1)
        let q = json["question"] as! String
        XCTAssertTrue(q.hasPrefix("예시 들어줘"))
        XCTAssertFalse(q.contains("test@example.com")) // personal details are masked before sending
    }
}
