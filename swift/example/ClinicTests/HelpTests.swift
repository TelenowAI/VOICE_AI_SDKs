// The help on the screen in the real app on a simulator: the agent's wishes come from a stand-in for the server, everything
// else is as it is on a phone. `SHOTS`: a folder for pictures of what the user sees.

import SwiftUI
import UIKit
import XCTest
@testable import Clinic
@testable import TelenowSDK

private final class FakeLine: Line {
    var said: [[String: Any]] = []
    private var waits: ((String?) -> Void)?, unheard: [String] = []
    func send(_ text: String) {
        let message = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        DispatchQueue.main.async { self.said.append(message) }
    }
    func receive(_ then: @escaping (String?) -> Void) {
        DispatchQueue.main.async { if self.unheard.isEmpty { self.waits = then } else { then(self.unheard.removeFirst()) } }
    }
    func close(saying: String?) {}
    func says(_ message: [String: Any]) {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: message), as: UTF8.self)
        if let then = waits { waits = nil; then(text) } else { unheard.append(text) }
    }
}

@MainActor
final class HelpTests: XCTestCase {
    private let clinic = Clinic.shared
    private var line = FakeLine()
    private var call: TelenowCall!
    private var asked = 0

    private var pages: [String] { line.said.filter { $0["event"] as? String == "page" }.compactMap { $0["page"] as? String } }
    private var page: String { pages.last ?? "" }
    private var window: UIWindow { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }! }

    private func until(_ what: String, _ ok: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<250 where !ok() { await pause(20) }
        XCTAssertTrue(ok(), "never: \(what)\n\(page)", file: file, line: line)
    }

    private func shot(_ name: String) {
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] { try? picture.pngData()?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png")) }
        print("----- \(name)\n\(page)")
    }

    /// The name of the part whose line has these words in it.
    private func id(_ words: String) -> String { page.components(separatedBy: "\n").first { $0.contains(words) }?.components(separatedBy: " ").first ?? "none" }

    private func ask(_ action: [String: Any]) async -> (ok: Bool, message: String) {
        asked += 1
        let n = asked
        line.says(["event": "page_act", "n": n, "action": action])
        func outcome() -> [String: Any]? { line.said.first { $0["event"] as? String == "page_outcome" && $0["n"] as? Int == n } }
        await until("an answer to \(action)") { outcome() != nil }
        return (outcome()?["ok"] as? Bool ?? false, outcome()?["message"] as? String ?? "")
    }

    override func setUp() async throws {
        clinic.tab = "Home"
        clinic.loggedIn = false
        clinic.asks = false
        clinic.remind = false
        for field in [\Clinic.name, \.phone, \.notes, \.doctor, \.card, \.error, \.booked] { clinic[keyPath: field] = "" }
        let line = FakeLine()
        self.line = line
        call = TelenowCall(TelenowCallOptions(sessionId: "s1", websocketUrl: "ws://localhost/ws")) { _ in line }
        clinic.call = call
        await pause(100)
        // Not `start()`: a simulator would ask for the microphone. From here on it is the same.
        call.startWithoutSound()
        line.says(["event": "connected"])
        await until("what the app can do") { line.said.contains { $0["event"] as? String == "page_can" } }
        line.says(["event": "page_may", "may": helps])
        await until("the list") { !pages.isEmpty }
    }

    override func tearDown() async throws {
        clinic.asks = false
        call.stop()
        clinic.call = nil
        await pause(700)
    }

    /// ★ SwiftUI: what is seen of a form, what is filled in, and what the app makes of it.
    func testForm() async {
        XCTAssertTrue(page.hasPrefix("Screen: Home\n"), page)
        XCTAssertTrue(page.contains("# Lotus Clinic"), page)
        XCTAssertTrue(page.contains("button \"End the call\""), page)
        XCTAssertTrue(page.contains("- \"My bookings\" (only after logging in)"), page)
        shot("1-home")

        let opened = await ask(["do": "open", "page": "Book a visit"])
        XCTAssertEqual(opened.message, "\"Book a visit\" is open.")
        await until("the form") { page.contains("field \"Full name\" empty") }
        shot("2-form")
        for words in ["field \"Phone\" empty", "field \"Anything we should know?\" empty", "choice \"Doctor\" empty: Dr Rao | Dr Iyer | Dr Khan", "box \"Remind me by SMS\" not ticked",
                      "field \"Card number\" a number, only the user fills this in", "button \"Book\"", "button \"Book a visit\" chosen"] {
            XCTAssertTrue(page.contains(words), "\(words)\n\(page)")
        }

        let filled = await ask(["do": "fill", "fields": [["id": id("Full name"), "text": "Asha Rao"], ["id": id("Phone"), "text": "9876543210"], ["id": id("Doctor"), "text": "Dr Iyer"], ["id": id("Remind me"), "text": "on"]]])
        XCTAssertEqual(filled.message, "\"Full name\" is filled in. \"Phone\" now says '98765 43210'. \"Doctor\" is now 'Dr Iyer'. \"Remind me by SMS\" is ticked.")
        XCTAssertEqual([clinic.name, clinic.phone, clinic.doctor, "\(clinic.remind)"], ["Asha Rao", "98765 43210", "Dr Iyer", "true"])
        shot("3-filled")
        let card = await ask(["do": "fill", "fields": [["id": id("Card number"), "text": "4111111111111111"]]])
        XCTAssertFalse(card.ok)
        XCTAssertEqual(clinic.card, "")

        // Far below: it scrolls there first. Then the phone asks, and that is the user's to answer.
        let booked = await ask(["do": "click", "id": id("button \"Book\"")])
        XCTAssertEqual(booked.message, "\"Book\" was pressed.")
        await until("the question") { page.contains("# Book with Dr Iyer?") }
        shot("4-question")
        XCTAssertTrue(page.contains("button \"Yes, book it\" only the user presses this"), page)
        XCTAssertFalse(page.contains("Full name"), "what is behind the question is not for the user now")
        let yes = await ask(["do": "click", "id": id("Yes, book it")])
        XCTAssertEqual(yes.message, "That can only be pressed by the user. Ask them to do it.")
    }

    /// ★ UIKit: a list of the app that knows nothing of the agent. The login before it; what is private is not told.
    func testList() async {
        let opened = await ask(["do": "open", "page": "My bookings"])
        XCTAssertEqual(opened.message, "The app has opened \"Log in\" instead.")
        XCTAssertTrue(page.contains("field \"Password\" only the user fills this in"), page)
        let entered = await ask(["do": "click", "id": id("button \"Log in\"")])
        XCTAssertTrue(entered.ok, entered.message)
        await until("the visits") { page.contains("button \"Cancel Visit 3\"") }
        shot("5-visits")
        XCTAssertFalse(page.contains("Blood group"), page)
        XCTAssertTrue(page.contains("(there may be more further down: scroll to see it)"), page)
        let third = await ask(["do": "click", "id": id("Cancel Visit 3\"")])
        XCTAssertTrue(third.ok, third.message)
        await until("one visit less") { page.contains("Cancel Visit 4\"") && !page.contains("Cancel Visit 3\"") }
        let end = await ask(["do": "scroll", "to": "bottom"])
        XCTAssertEqual(end.message, "Scrolled to the bottom.")
        await until("the last visit") { page.contains("Cancel Visit 60\"") }
    }

    /// ★ The ring is where its part is, the note tells the user and covers nothing, and Stop stops it.
    func testRingAndStop() async {
        _ = await ask(["do": "open", "page": "Book a visit"])
        await until("the form") { page.contains("Full name") }
        let shown = await ask(["do": "show", "id": id("Full name")])
        XCTAssertTrue(shown.ok, shown.message)
        await pause(400)
        XCTAssertTrue(page.contains("field \"Full name\" empty"), page)
        let ours = window.subviews.filter { $0 is Ours && !$0.isHidden }
        let field = find(UITextField.self, in: window).first { $0.placeholder == "Full name" }!
        let box = field.convert(field.bounds, to: nil).insetBy(dx: -6, dy: -6)
        XCTAssertTrue(ours.contains { abs($0.frame.minX - box.minX) < 1 && abs($0.frame.minY - box.minY) < 1 && abs($0.frame.width - box.width) < 1 }, "\(ours.map(\.frame)) \(box)")
        shot("6-ring")
        let note = ours.max { $0.frame.minY < $1.frame.minY }!, tabs = find(UITabBar.self, in: window).first!
        XCTAssertTrue(find(UILabel.self, in: note).contains { $0.text == "I can see this screen and help you on it." })
        let item = find(UILabel.self, in: tabs).first { $0.text == "Home" }
        XCTAssertLessThanOrEqual(item.map { $0.convert($0.bounds, to: nil).maxY } ?? 0, note.frame.minY + 1, "the note covers the tabs")

        find(UIButton.self, in: note).first!.sendActions(for: .touchUpInside)
        await until("the stop") { line.said.last?["event"] as? String == "page_off" }
        let before = pages.count
        clinic.tab = "Home"
        await pause(900)
        XCTAssertEqual(pages.count, before, "nothing more of the screen is sent")
        shot("7-stopped")
    }

    /// ★ A window that the app has built itself in SwiftUI: what lies behind it is not for the user now.
    func testCovered() async {
        let page = UIHostingController(rootView: ZStack {
            VStack {
                AgentButton("Behind") {}.buttonStyle(.borderedProminent)
                AgentButton("Plain behind") {}
            }
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack {
                Spacer()
                AgentButton("In front") {}.buttonStyle(.borderedProminent)
                AgentButton("Plain in front") {}
            }
        })
        page.modalPresentationStyle = .fullScreen
        window.rootViewController!.present(page, animated: false)
        await until("the window") { self.page.contains("button \"In front\"") }
        shot("8-covered")
        XCTAssertTrue(self.page.contains("button \"Plain in front\""), self.page)
        XCTAssertFalse(self.page.lowercased().contains("behind"), self.page)
        await page.dismissed()
    }

    /// ★ A field right under the title keeps its own name, and a ring that is covered for a moment comes back.
    func testUnderTheTitle() async {
        let page = UIViewController(), field = UITextField(), cover = UIView()
        page.title = "Your details"
        page.navigationItem.largeTitleDisplayMode = .always
        page.view.backgroundColor = .white
        field.placeholder = "Full name"
        field.borderStyle = .roundedRect
        field.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(field)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.topAnchor), field.leadingAnchor.constraint(equalTo: page.view.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: page.view.trailingAnchor, constant: -16), field.heightAnchor.constraint(equalToConstant: 40),
        ])
        let stack = UINavigationController(rootViewController: page)
        stack.navigationBar.prefersLargeTitles = true
        stack.modalPresentationStyle = .fullScreen
        window.rootViewController!.present(stack, animated: false)
        await until("the field") { self.page.contains("Screen: Your details") && self.page.contains("field \"Full name\" empty") }

        let shown = await ask(["do": "show", "id": id("Full name")])
        XCTAssertTrue(shown.ok, shown.message)
        func rings() -> Int { window.subviews.filter { $0 is Ours && !$0.isHidden && abs($0.frame.height - 52) < 1 }.count }
        await until("the ring") { rings() == 1 }
        cover.frame = page.view.bounds
        page.view.addSubview(cover)
        await until("no ring") { rings() == 0 }
        cover.removeFromSuperview()
        await until("the ring again") { rings() == 1 }
        await stack.dismissed()
    }

    private func find<T: UIView>(_ kind: T.Type, in view: UIView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { find(kind, in: $0) } }
}

private extension UIViewController {
    func dismissed() async { await withCheckedContinuation { then in dismiss(animated: false) { then.resume() } } }
}
