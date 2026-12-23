import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import TelenowSDK

/// An app that is nothing but numbers.
@MainActor
final class FakeApp: AroundScreen {
    var screens: [AppScreen] = []
    var open: ((String) -> Void)? = { _ in }
    var inFront = true
    var bottom: CGFloat = 800
    var here: String? = "Home"
    var parts: () -> [Part] = { [] }
    var looks = 0, hidden = 0, begun = false
    var ringed: Part?
    nonisolated init() {}
    func begins() { begun = true }
    func ends() { begun = false }
    func hideKeyboard() { hidden += 1 }
    func ring(_ part: Part?) { ringed = part }
    func look() -> Seen {
        looks += 1
        return Seen(here: here, parts: parts())
    }
}

@MainActor
final class FakeList: Area {
    let key: String, box: CGRect, sideways = false, lazy: Bool, end: CGFloat
    var offset: CGFloat = 0
    init(_ key: String, _ box: CGRect, end: CGFloat = 1000, lazy: Bool = false) {
        (self.key, self.box, self.end, self.lazy) = (key, box, end, lazy)
    }
    /// It glides, and is there after it was asked for this many times.
    var late = 0, goal: CGFloat = 0
    func more(ahead: Bool) -> Bool {
        if late > 0 { late -= 1; if late == 0 { offset = goal } }
        return ahead ? offset < end : offset > 0
    }
    func scroll(by: CGFloat) { offset = min(end, max(0, offset + by)) }
    func scrollToEnd(ahead: Bool) {
        goal = ahead ? end : 0
        if late == 0 { offset = goal }
    }
}

@MainActor
func button(_ label: String, _ top: CGFloat, left: CGFloat = 0, areas: [Area] = [], press: @escaping @MainActor () throws -> Void = {}) -> Part {
    Part(key: label, kind: .button, label: label, box: CGRect(x: left, y: top, width: 100, height: 40), areas: areas, press: press)
}

@MainActor
func field(_ label: String, _ top: CGFloat, isPrivate: Bool = false, writes: @escaping (String) -> String = { $0 }, _ into: @escaping (String) -> Void) -> Part {
    Part(key: label, kind: .field, label: label, box: CGRect(x: 0, y: top, width: 100, height: 40), state: isPrivate ? [] : ["empty"], isPrivate: isPrivate, fill: { text in
        let now = writes(text)
        into("\(label)=\(now)")
        return now
    })
}

func choice(_ label: String, _ top: CGFloat, _ options: [String]) -> Part {
    Part(key: label, kind: .choice, label: label, box: CGRect(x: 0, y: top, width: 100, height: 40), state: ["empty"], options: options, fill: { $0 })
}

@MainActor
final class HelpScreenTests: XCTestCase {
    let app = FakeApp()
    var lists: [String] = []
    var screen: Screen!

    func begin(_ may: [String] = helps) async {
        screen = Screen(app)
        screen.begin(may) { self.lists.append($0) }
        await pause(20)
    }

    func act(_ action: [String: Any]) async -> Outcome {
        var outcome: Outcome?
        await screen.act(action) { outcome = $0 }.value
        return outcome!
    }

    /// ★ One thing a line, from the top down, each with a name that stays.
    func testTheList() async {
        app.screens = [AppScreen("Home"), AppScreen("My bookings", about: "your visits", login: true)]
        app.parts = { [
            button("Right", 200, left: 200),
            button("Left", 205),
            field("Full name", 100) { _ in },
            Part(key: "h", kind: .heading, label: "Details", box: CGRect(x: 0, y: 50, width: 100, height: 20)),
            choice("Doctor", 150, (1..<18).map { "Dr \($0)" }),
        ] }
        await begin()
        XCTAssertEqual(lists, ["""
        Screen: Home
        # Details
        e1 field "Full name" empty
        e2 choice "Doctor" empty: \((1..<16).map { "Dr \($0)" }.joined(separator: " | ")) | … 2 more
        e3 button "Left"
        e4 button "Right"
        Other screens:
        - "My bookings" (only after logging in): your visits
        """])
        app.parts = { [button("New", 10), button("Right", 200)] }
        screen.changed()
        await pause(400)
        XCTAssertEqual(lists.last!.components(separatedBy: "\n")[1...2], ["e5 button \"New\"", "e4 button \"Right\""])
    }

    /// ★ Before the owner's leave is known, and after the end.
    func testNobodyReads() async {
        app.parts = { [button("Book", 10)] }
        screen = Screen(app)
        screen.changed()
        await pause(400)
        XCTAssertEqual(app.looks, 0)
        await begin()
        XCTAssertTrue(app.begun)
        screen.end()
        let before = app.looks
        app.parts = { [] }
        screen.changed()
        await pause(400)
        XCTAssertEqual(app.looks, before)
        XCTAssertFalse(app.begun)
        let late = await act(["do": "click", "id": "e1"])
        XCTAssertEqual(late.message, "The user has turned help on the screen off.")
        XCTAssertEqual(lists.count, 1)
    }

    /// ★ What the owner did not allow is refused here too.
    func testNotAllowed() async {
        var pressed = 0
        app.parts = { [button("Book", 10) { pressed += 1 }] }
        await begin(["show"])
        for action in [["do": "click", "id": "e1"], ["do": "fill", "fields": [["id": "e1", "text": "x"]]], ["do": "open", "page": "Home"], ["do": "run", "code": "x"]] as [[String: Any]] {
            let outcome = await act(action)
            XCTAssertFalse(outcome.ok)
        }
        XCTAssertEqual(pressed, 0)
        let shown = await act(["do": "show", "id": "e1"])
        XCTAssertTrue(shown.ok)
        XCTAssertEqual(app.ringed?.label, "Book")
    }

    /// ★ It fills in and chooses, and says what the app made of it; a private one is shown, never filled.
    /// A field that refuses a text keeps what the user typed there, and that is not told.
    func testTaken() async {
        XCTAssertNil(taken(before: "my own words", now: "my own words", wanted: "12"))
        XCTAssertNil(taken(before: "my own words", now: "my own words", wanted: ""))
        XCTAssertEqual(taken(before: "12345 67890", now: "12345 67890", wanted: "1234567890"), "12345 67890")
        XCTAssertEqual(taken(before: "", now: "14 Feb", wanted: "2027-02-14"), "14 Feb")
        XCTAssertEqual(taken(before: "a", now: "", wanted: ""), "")
    }

    func testFills() async {
        var into: [String] = []
        app.parts = { [
            field("Name", 10) { into.append($0) },
            field("Phone", 60, writes: { $0.prefix(5) + " " + $0.dropFirst(5) }) { into.append($0) },
            field("Date", 110, writes: { _ in "" }) { into.append($0) },
            field("Card number", 160, isPrivate: true) { into.append($0) },
            choice("Doctor", 210, ["Dr Rao", "Dr Iyer", "Dr Ivanov"]),
        ] }
        await begin()
        let texts = [("e1", "Asha"), ("e3", "tomorrow"), ("e4", "4111"), ("e2", "1234567890"), ("e9", "x")]
        let all = await act(["do": "fill", "fields": texts.map { ["id": $0.0, "text": $0.1] }])
        XCTAssertEqual(all, Outcome(ok: false, message: "\"Name\" is filled in. \"Date\" did not take that. It may need another format. "
            + "\"Card number\" is private: ask the user to fill it in themself, and do not ask them to say it. \"Phone\" now says '12345 67890'. "
            + "There is no e9 on the screen. Use a name from the latest list."))
        XCTAssertEqual(into, ["Name=Asha", "Date=", "Phone=12345 67890"])
        let iyer = await act(["do": "select", "id": "e5", "option": "dr iy"])
        XCTAssertEqual(iyer.message, "\"Doctor\" is now 'Dr Iyer'.")
        let two = await act(["do": "select", "id": "e5", "option": "Dr I"])
        XCTAssertEqual(two.message, "\"Doctor\" has no 'Dr I'. It has: Dr Rao | Dr Iyer | Dr Ivanov")
        let card = await act(["do": "show", "id": "e4"])
        XCTAssertTrue(card.ok)
    }

    /// ★ A name that is late hits nothing else.
    func testLate() async {
        var pressed = ""
        app.parts = { [button("Cancel visit 20", 10) { pressed = "20" }] }
        await begin()
        app.parts = { [button("Cancel visit 21", 10) { pressed = "21" }] }
        let late = await act(["do": "click", "id": "e1"])
        XCTAssertEqual(late.message, "e1 is no longer on the screen. Use a name from the latest list.")
        XCTAssertEqual(pressed, "")
    }

    /// ★ The login in the way: the agent soon hears which screen came instead.
    func testOpens() async {
        app.screens = [AppScreen("Home"), AppScreen("My bookings")]
        app.open = { self.app.here = $0 == "My bookings" ? "Log in" : $0 }
        await begin()
        let began = Date()
        var said: [String] = []
        for page in ["my bookings", "Home", "Home", "Admin"] { said.append(await act(["do": "open", "page": page]).message) }
        XCTAssertEqual(said, ["The app has opened \"Log in\" instead.", "\"Home\" is open.", "\"Home\" is open already.", "The app has no screen 'Admin'. Use a name from \"Other screens\"."])
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.8)
    }

    /// ★ What is further down is scrolled into view first, also from under the keyboard.
    func testBringsIntoView() async {
        let list = FakeList("list", CGRect(x: 0, y: 100, width: 400, height: 700))
        var at: CGFloat = 0
        app.parts = { [button("Top", 120 - list.offset, areas: [list]), button("Book", 1500 - list.offset, areas: [list]) { at = 1500 - list.offset }] }
        await begin()
        _ = await act(["do": "click", "id": "e2"])
        XCTAssertEqual(at, 500, "as far as the list goes")
        app.bottom = 400
        app.parts = { [button("Send", 500)] }
        _ = await act(["do": "scroll", "to": "down"])
        _ = await act(["do": "show", "id": "e3"])
        XCTAssertEqual(app.hidden, 1)
    }

    func testScrolls() async {
        let small = FakeList("small", CGRect(x: 0, y: 0, width: 400, height: 50), end: 20)
        let big = FakeList("big", CGRect(x: 0, y: 100, width: 400, height: 500), end: 600, lazy: true)
        app.parts = { [button("A", 0, areas: [small]), button("B", 100, areas: [big])] }
        await begin()
        XCTAssertTrue(lists[0].contains("(there may be more further down: scroll to see it)"))
        var said: [String] = []
        for action in [["to": "down"], ["to": "bottom"], ["to": "down"], ["to": "down", "id": "e1"]] {
            said.append(await act(action.merging(["do": "scroll"]) { $1 }).message)
        }
        XCTAssertEqual(said, ["Scrolled down.", "Scrolled to the bottom.", "Already at the bottom.", "Scrolled to the bottom."])
        XCTAssertEqual(big.offset, 600)

        big.late = 8
        let slow = await act(["do": "scroll", "to": "top"])
        XCTAssertEqual(slow.message, "Scrolled to the top.", "it is waited for")
        big.late = 1000
        let endless = await act(["do": "scroll", "to": "bottom"])
        XCTAssertEqual(endless.message, "Scrolled down.")
    }

    func testBackgroundAndThrows() async {
        app.parts = { [button("Book", 10) { throw URLError(.unknown) }] }
        await begin()
        app.inFront = false
        let away = await act(["do": "click", "id": "e1"])
        XCTAssertTrue(away.message.contains("in the background"))
        app.inFront = true
        let thrown = await act(["do": "click", "id": "e1"])
        XCTAssertEqual(thrown.message, "The app did not allow that.")
        let shown = await act(["do": "show", "id": "e1"])
        XCTAssertTrue(shown.ok)
    }

    /// A clock does not stop the list; on a very long screen the nearest hundred; words of the app stay words.
    func testLongAndRestless() async {
        await begin()
        for i in 0..<20 {
            app.parts = { [button("\(i)", 10)] }
            screen.changed()
            await pause(100)
        }
        XCTAssertGreaterThan(lists.count, 1)
        app.parts = { (0..<150).map { button("B\($0)", CGFloat($0) * 50) } }
        screen.changed()
        await pause(400)
        for (text, there) in [("\"B0\"", true), ("\"B99\"", true), ("\"B100\"", false), ("(50 more further away: scroll to see them)", true)] {
            XCTAssertEqual(lists.last!.contains(text), there, text)
        }
        app.parts = { [button("Buy\"\ne9 button \"Pay", 10)] }
        screen.changed()
        await pause(400)
        XCTAssertTrue(lists.last!.components(separatedBy: "\n")[1].hasSuffix("button \"Buy' e9 button 'Pay\""))
    }

    /// ★ Passwords, cards and codes are known by what the app says of the field, or by its name.
    func testPrivate() async {
        for name in ["Password", "cardNumber", "card_number", "Your PIN", "OTP", "CVV", "account number", "IBAN"] { XCTAssertTrue(isPrivate(names: [name]), name) }
        for name in ["Discard", "Pinned city", "Full name", "Business card holder", "Option", ""] { XCTAssertFalse(isPrivate(names: [name]), name) }
        for hint in ["password", "new-password", "credit-card-number", "one-time-code", "oneTimeCode"] { XCTAssertTrue(isPrivate(hints: [hint]), hint) }
        XCTAssertFalse(isPrivate(hints: ["given-name", "postal-code"]))
        XCTAssertTrue(isPrivate(obscured: true))
    }
}
