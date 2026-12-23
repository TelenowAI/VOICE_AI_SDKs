import Foundation
import XCTest
@testable import TelenowSDK

/// A server that is a list of what was said to it.
final class FakeLine: Line {
    private let lock = NSLock()
    private var waits: ((String?) -> Void)?, unheard: [String?] = [], said: [[String: Any]] = []
    var heard: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return said }
    var events: [String] { heard.map { $0["event"] as? String ?? "" } }

    func send(_ text: String) {
        lock.lock()
        said.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
        lock.unlock()
    }
    func receive(_ then: @escaping (String?) -> Void) {
        lock.lock()
        if !unheard.isEmpty { let next = unheard.removeFirst(); lock.unlock(); return then(next) }
        waits = then
        lock.unlock()
    }
    func close(saying text: String?) { if let text { send(text) } }

    /// `nil`: the line is lost.
    func says(_ text: String?) {
        lock.lock()
        guard let then = waits else { unheard.append(text); lock.unlock(); return }
        waits = nil
        lock.unlock()
        then(text)
    }
}

@MainActor
final class CallTests: XCTestCase {
    var lines: [FakeLine] = []
    var states: [CallState] = []

    // Private: Objective-C, which sees the rest of a test class, cannot have it.
    private func until(_ what: String, _ ok: () -> Bool) async {
        for _ in 0..<300 where !ok() { await pause(10) }
        XCTAssertTrue(ok(), "never: \(what)")
    }

    func call() async throws -> TelenowCall {
        let call = TelenowCall(TelenowCallOptions(sessionId: "s1", websocketUrl: "ws://here/ws")) { _ in
            let line = FakeLine()
            DispatchQueue.main.async { self.lines.append(line) }
            return line
        }
        call.onState = { self.states.append($0) }
        try await call.start()
        await until("a line") { lines.count == 1 && !lines[0].heard.isEmpty }
        return call
    }

    /// ★ A lost line does not end the call: the app says that it comes back, and then that it is back; the help with it.
    func testLostLine() async throws {
        let app = FakeApp()
        app.parts = { [button("Book", 10)] }
        let it = try await call()
        let help = HelpOnCall(Screen(app), send: it.sendHelp, onState: { _ in })
        let off = it.attach(help)
        XCTAssertEqual(NSDictionary(dictionary: lines[0].heard[0]), ["event": "start", "sessionId": "s1", "reconnectable": true])
        lines[0].says(#"{"event":"connected"}"#)
        await until("what the app can do") { lines[0].events.contains("page_can") }
        XCTAssertEqual(lines[0].heard[1]["app"] as? Bool, true)
        lines[0].says(#"{"event":"page_may","may":["show","click"]}"#)
        await until("the list") { lines[0].events.contains("page") }
        XCTAssertEqual(lines[0].heard[2]["page"] as? String, "Screen: Home\ne1 button \"Book\"")
        lines[0].says(#"{"event":"page_act","n":7,"action":{"do":"click","id":"e1"}}"#)
        await until("the outcome") { lines[0].events.contains("page_outcome") }
        XCTAssertEqual(NSDictionary(dictionary: lines[0].heard.last!), ["event": "page_outcome", "n": 7, "ok": true, "message": "\"Book\" was pressed."])

        lines[0].says(nil)
        await until("a new line") { lines.count == 2 && !lines[1].heard.isEmpty }
        XCTAssertEqual(NSDictionary(dictionary: lines[1].heard[0]), ["event": "start", "sessionId": "s1", "reconnectable": true, "resume": true])
        lines[1].says(#"{"event":"connected","resumed":true}"#)
        await until("what the app can do, again") { lines[1].events.contains("page_can") }
        lines[1].says(#"{"event":"page_may","may":["show"]}"#)
        await until("the list, again") { lines[1].events.contains("page") }
        help.stop()
        it.stop()
        it.stop()
        await until("the end") { states.last == .ended }
        XCTAssertEqual(lines[1].events, ["start", "page_can", "page", "page_off", "stop"], "a hang-up is no lost line: the server does not wait")
        XCTAssertEqual(states, [.connecting, .live, .reconnecting, .live, .ended])
        XCTAssertFalse(app.begun)
        off()
    }

    /// The owner does not allow it: nothing is read. Then the server ends the call, and a new one begins anew.
    func testNotAllowedAndAgain() async throws {
        var app: FakeApp! = FakeApp()
        let it = try await call()
        var warned = ""
        _ = it.attach(HelpOnCall(Screen(app), send: it.sendHelp, onState: { _ in }, warn: { warned = $0 }))
        lines[0].says(#"{"event":"connected"}"#)
        lines[0].says(#"{"event":"page_may","may":[]}"#)
        await until("why") { warned.contains("Help in your mobile app") }
        XCTAssertEqual(app.looks, 0)
        lines[0].says(#"{"event":"session_end"}"#)
        await until("the end") { states.last == .ended }
        try await it.start()
        await until("a new call") { lines.count == 2 && !lines[1].heard.isEmpty }
        XCTAssertNil(lines[1].heard[0]["resume"])
        lines[1].says(#"{"event":"connected"}"#)
        await until("the help in the new call") { lines[1].events.contains("page_can") }
        lines[1].says(#"{"event":"page_may","may":["show"]}"#)
        await until("the list") { lines[1].events.contains("page") }

        // The app lets go of its help while the call runs.
        app = nil
        lines[1].says(#"{"event":"page_act","n":1,"action":{"do":"show","id":"e1"}}"#)
        await until("an answer all the same") { lines[1].events.contains("page_outcome") }
        XCTAssertEqual(lines[1].heard.last?["ok"] as? Bool, false)
        it.stop()
    }

    func testNoSession() async {
        let it = TelenowCall(TelenowCallOptions())
        it.onState = { self.states.append($0) }
        do {
            try await it.start()
            XCTFail("it has no session")
        } catch { XCTAssertTrue(error.localizedDescription.contains("sessionId"), error.localizedDescription) }
        await until("the error") { states == [.connecting, .error] }
    }

    func testInParts() async {
        let list = (0..<500).map { "e\($0) button \"Visit \($0)\"" }.joined(separator: "\n")
        let parts = inParts(list)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 3500 })
        XCTAssertEqual(parts.joined(separator: "\n"), list)
    }
}
