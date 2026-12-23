// The screen as the agent knows it: what is on it, as a short list, and what may be done there.
//
//     Screen: Book a visit
//     # Your details
//     e1 field "Full name" empty
//     e2 choice "Doctor" empty: Dr Rao | Dr Iyer
//     e3 button "Book"
//     Other screens:
//     - "My bookings" (only after logging in): your visits, and how to cancel one
//
// A name stays with its part as long as that is there and says the same, and is never given to another one: an answer that
// comes late cannot hit the wrong thing. What the user typed is never in the list, only whether a field is empty.
//
// No UIKit in here, so that it runs in a plain test. Not in here: how a screen is read (`Reader.swift`), the call
// (`HelpOnCall.swift`), the ring (`AgentHelp.swift`).

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A part of the app that scrolls.
@MainActor
protocol Area: AnyObject {
    /// The same as long as it is there.
    var key: String { get }
    /// In the window, as all places here.
    var box: CGRect { get }
    /// It goes from side to side.
    var sideways: Bool { get }
    /// It draws what is far away only when that comes near: the list cannot tell of it.
    var lazy: Bool { get }
    /// There is more this way.
    func more(ahead: Bool) -> Bool
    func scroll(by: CGFloat)
    func scrollToEnd(ahead: Bool)
}

enum Kind: String { case heading, message, field, box, choice, button }

struct Part {
    /// The same as long as it is there.
    let key: String
    let kind: Kind
    let label: String
    let box: CGRect
    /// `required`, `empty`, `ticked` …: what the agent is told of it.
    var state: [String] = []
    var options: [String]?
    /// Only the user fills this in.
    var isPrivate = false
    var isDisabled = false
    /// What it scrolls in, from the outside in.
    var areas: [Area] = []
    var press: (@MainActor () throws -> Void)?
    /// Takes it over and gives back what it says then, or refuses.
    var fill: (@MainActor (String) async throws -> String?)?

    /// As the agent calls it.
    var name: String { "\"\(plain(label))\"" }
}

/// Another screen the agent may open.
public struct AppScreen: Equatable {
    /// As users know it.
    public var name: String
    /// What it is for.
    public var about: String?
    /// Only after the user has logged in.
    public var login: Bool
    public init(_ name: String, about: String? = nil, login: Bool = false) {
        self.name = name
        self.about = about
        self.login = login
    }
}

struct Seen {
    /// The screen the user is on, if it has a name.
    var here: String?
    var parts: [Part] = []
}

/// The app around the screen.
@MainActor
protocol AroundScreen: AnyObject {
    /// The help begins, and `look` is called from now on.
    func begins()
    func ends()

    var screens: [AppScreen] { get }
    var open: ((String) -> Void)? { get }
    /// The app is in front of the user now.
    var inFront: Bool { get }
    /// The lowest line of the window that the keyboard leaves free.
    var bottom: CGFloat { get }
    func hideKeyboard()
    /// What is to be seen or could be scrolled to now.
    func look() -> Seen
    /// Around this part for a while; `nil`: away with it.
    func ring(_ part: Part?)
}

private final class Gone: AroundScreen {
    @MainActor static let it = Gone()
    let screens: [AppScreen] = [], open: ((String) -> Void)? = nil, inFront = false, bottom: CGFloat = 0
    func begins() {}
    func ends() {}
    func hideKeyboard() {}
    func look() -> Seen { Seen(here: nil, parts: []) }
    func ring(_ part: Part?) {}
}

/// More than this no agent needs at once, and every line is read again at every answer.
private let most = 100
private let mostOptions = 15
/// The app is left to finish: this long without a change …
private let quiet = 250 // ms
/// … but one that never rests is read all the same.
private let atLatest = 1500 // ms
/// Long enough for the app to take something and draw itself anew.
private let settled = 150 // ms
/// A new screen has come within this, or it did not open.
private let opens = 2500 // ms
/// Another screen than the wanted one that stays this long is where the app leads.
private let elsewhere = 500 // ms
/// A long list glides this long until its end at most.
private let glides = 1500 // ms
private let edge: CGFloat = 60

func pause(_ ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }

private func same(_ text: String) -> String { plain(text, 200).lowercased() }
private func isIt(_ here: String?, _ screen: AppScreen) -> Bool { here.map { same($0) == same(screen.name) } ?? false }

@MainActor
final class Screen {
    private weak var around: AroundScreen?
    /// An app may let go of its `AgentHelp` during a call. Then there is nothing to be seen.
    private var app: AroundScreen { around ?? Gone.it }
    private var names: [String: String] = [:]
    private var listed: [String: String] = [:]
    private var last = 0
    private var told = ""
    private var onChange: ((String) -> Void)?
    private var may: [String] = []
    private var resting: Task<Void, Never>?
    private var latest: Task<Void, Never>?
    /// One after the other: two answers at once would get into each other's way.
    private var busy: Task<Void, Never>?

    init(_ app: AroundScreen) { around = app }

    /// What this app can do, whatever the agent's owner allows.
    var can: [String] { helps.filter { $0 != "open" || (app.open != nil && !app.screens.isEmpty) } }

    /// From now on it is read, and `onChange` hears of every other list. Before, and after `end`, nobody reads it.
    func begin(_ may: [String], _ onChange: @escaping (String) -> Void) {
        self.may = may
        self.onChange = onChange
        told = ""
        app.begins()
        next { self.tell() }
    }

    func end() {
        guard onChange != nil else { return }
        may = []
        onChange = nil
        rested()
        app.ring(nil)
        app.ends()
    }

    @discardableResult
    private func next(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = busy
        let now = Task {
            await before?.value
            await work()
        }
        busy = now
        return now
    }

    /// Something on the screen is new, gone, or says something else.
    func changed() {
        guard onChange != nil else { return }
        resting?.cancel()
        resting = after(quiet)
        if latest == nil { latest = after(atLatest) }
    }

    private func after(_ ms: Int) -> Task<Void, Never> {
        Task {
            await pause(ms)
            guard !Task.isCancelled else { return }
            rested()
            // Not while an action is under way: it says itself how the screen is afterwards.
            next { self.tell() }
        }
    }

    private func rested() {
        resting?.cancel()
        latest?.cancel()
        resting = nil
        latest = nil
    }

    private func tell() {
        guard onChange != nil else { return }
        let before = told
        let now = read()
        if now != before { onChange?(now) }
    }

    /// `then`: with the outcome, after the list if that is another one now.
    @discardableResult
    func act(_ action: [String: Any], _ then: @escaping (Outcome) -> Void) -> Task<Void, Never> {
        next {
            var outcome: Outcome
            do {
                guard self.onChange != nil else { throw Refused("The user has turned help on the screen off.") }
                guard self.app.inFront else {
                    throw Refused("The app is in the background now, and the user does not see it. Ask them to open it again.")
                }
                if self.told.isEmpty { self.tell() }
                outcome = try await self.carryOut(action)
            } catch let why as Refused {
                outcome = Outcome(ok: false, message: why.message)
            } catch {
                outcome = Outcome(ok: false, message: "The app did not allow that.")
            }
            self.tell()
            then(outcome)
        }
    }

    // MARK: - The list

    /// Looks at the screen anew.
    @discardableResult
    func read() -> String {
        let seen = app.look()
        let all = inOrder(seen.parts, 0)
        let shown = all.count > most ? nearest(all, app.bottom) : all
        listed = [:]
        var lines = ["Screen: \(plain(seen.here ?? "of the app", 120))"]
        for part in shown {
            switch part.kind {
            case .heading: lines.append("# \(plain(part.label))")
            case .message: lines.append("! \(plain(part.label, 160))")
            default: lines.append("\(nameOf(part)) \(part.kind.rawValue) \(part.name)\(stateOf(part))")
            }
        }
        // Of what is gone for good no name is kept.
        if names.count > 1000 { names = names.filter { listed[$0.value] != nil } }
        let left = all.count - shown.count
        if left > 0 {
            lines.append("(\(left) more further away: scroll to see them)")
        } else if areas(of: seen.parts).contains(where: { $0.lazy && !$0.sideways && $0.more(ahead: true) }) {
            lines.append("(there may be more further down: scroll to see it)")
        }
        told = (lines + others(seen.here)).joined(separator: "\n")
        return told
    }

    private func nameOf(_ part: Part) -> String {
        let name = names[part.key] ?? {
            last += 1
            return "e\(last)"
        }()
        names[part.key] = name
        listed[name] = part.key
        return name
    }

    private func others(_ here: String?) -> [String] {
        guard may.contains("open"), app.open != nil else { return [] }
        let others = app.screens.filter { !isIt(here, $0) }
        guard !others.isEmpty else { return [] }
        return ["Other screens:"] + others.map { one in
            "- \"\(plain(one.name))\"\(one.login ? " (only after logging in)" : "")\(one.about.map { ": \(plain($0, 200))" } ?? "")"
        }
    }

    private func find(_ name: Any?) throws -> Part {
        let name = name as? String ?? ""
        guard let key = listed[name] else {
            throw Refused("There is no \(plain(name, 20)) on the screen. Use a name from the latest list.")
        }
        guard let part = again(key) else { throw Refused("\(name) is no longer on the screen. Use a name from the latest list.") }
        return part
    }

    /// The same part, as it is and where it is now.
    private func again(_ key: String) -> Part? { app.look().parts.first { $0.key == key } }

    // MARK: - The hands

    private func need(_ help: String) throws {
        if !may.contains(help) { throw Refused("This app does not allow '\(help)'. Tell the user how to do it themself.") }
    }

    private func carryOut(_ action: [String: Any]) async throws -> Outcome {
        switch action["do"] as? String {
        case "show":
            try need("show")
            let part = try find(action["id"])
            await point(part)
            return Outcome(ok: true, message: "The user sees a ring around \(part.name).")
        case "scroll":
            try need("scroll")
            let part = action["id"] is String ? try find(action["id"]) : nil
            return Outcome(ok: true, message: try await scroll(action["to"] as? String ?? "", part))
        case "fill":
            try need("fill")
            guard let fields = action["fields"] as? [[String: Any]], !fields.isEmpty else { throw Refused("No field was named.") }
            // One that fails does not stop the others: the agent asks again for that one only.
            var said: [String] = []
            var ok = true
            for field in fields {
                do {
                    said.append(try await fill(try find(field["id"]), field["text"] as? String ?? ""))
                } catch let why as Refused {
                    ok = false
                    said.append(why.message)
                }
            }
            return Outcome(ok: ok, message: said.joined(separator: " "))
        case "select":
            try need("select")
            return Outcome(ok: true, message: try await choose(try find(action["id"]), action["option"] as? String ?? ""))
        case "click":
            try need("click")
            let part = try find(action["id"])
            try usable(part)
            if part.isPrivate { throw Refused("\(part.name) is for the user alone.") }
            if part.press == nil { throw Refused("\(part.name) cannot be pressed.") }
            await point(part)
            try still(part).press?()
            await pause(settled)
            return Outcome(ok: true, message: "\(part.name) was pressed.")
        case "open":
            try need("open")
            return Outcome(ok: true, message: try await open(action["page"] as? String ?? ""))
        default:
            throw Refused("There is no such action.")
        }
    }

    /// It has been scrolled to: what was taken hold of before may be another one now.
    private func still(_ part: Part) throws -> Part {
        guard let now = again(part.key) else { throw Refused("\(part.name) is no longer on the screen. Use a name from the latest list.") }
        return now
    }

    private func fill(_ part: Part, _ text: String) async throws -> String {
        try writable(part)
        if part.kind == .choice { return try await choose(part, text) }
        if part.fill == nil { throw Refused("\(part.name) is not a field that can be filled. Try to press it.") }
        await point(part)
        if part.kind == .box {
            let on = !has(text.trimmingCharacters(in: .whitespacesAndNewlines), "^(no|false|off|0|untick|uncheck)$")
            let now = try await still(part).fill?(on ? "on" : "off")
            if (now == "on") != on { throw Refused("\(part.name) did not change.") }
            return "\(part.name) is \(on ? "ticked" : "not ticked")."
        }
        guard let now = try await still(part).fill?(text), text.isEmpty || !now.isEmpty else {
            throw Refused("\(part.name) did not take that. It may need another format.")
        }
        // A date or a phone number may be written another way than it was said. That is fine, but the agent should know.
        return now == text ? "\(part.name) is filled in." : "\(part.name) now says '\(plain(now))'."
    }

    private func choose(_ part: Part, _ wanted: String) async throws -> String {
        try writable(part)
        guard let options = part.options, part.fill != nil else {
            throw Refused("\(part.name) is no plain list. Press it, then press what is wanted in the new list.")
        }
        let starts = options.filter { same($0).hasPrefix(same(wanted)) }
        guard let option = options.first(where: { same($0) == same(wanted) }) ?? (!same(wanted).isEmpty && starts.count == 1 ? starts[0] : nil) else {
            throw Refused("\(part.name) has no '\(plain(wanted, 40))'. It has: \(options.prefix(40).map { plain($0, 40) }.joined(separator: " | "))")
        }
        await point(part)
        if try await still(part).fill?(option) != option { throw Refused("\(part.name) did not keep '\(plain(option, 40))'.") }
        return "\(part.name) is now '\(plain(option, 40))'."
    }

    private func open(_ name: String) async throws -> String {
        guard let open = app.open, let wanted = app.screens.first(where: { same($0.name) == same(name) }) else {
            throw Refused("The app has no screen '\(plain(name, 60))'. Use a name from \"Other screens\".")
        }
        let from = app.look().here
        if isIt(from, wanted) { return "\"\(plain(wanted.name))\" is open already." }
        open(wanted.name)
        // An app that does not name its screens cannot say when the new one is there.
        var other = 0, gone = 0
        while from != nil && gone < opens {
            let now = app.look().here
            if isIt(now, wanted) {
                await pause(settled)
                return "\"\(plain(wanted.name))\" is open."
            }
            // Another one, for example the login: it may only be on the way to the one that is wanted.
            other = now == from ? 0 : other + 50
            if other > elsewhere { break }
            await pause(50)
            gone += 50
        }
        await pause(settled)
        let now = app.look().here
        if isIt(now, wanted) { return "\"\(plain(wanted.name))\" is open." }
        return now.map { "The app has opened \"\(plain($0))\" instead." } ?? "The app was asked to open \"\(plain(wanted.name))\"."
    }

    /// Brings it to where the user sees it, and puts the ring around it.
    private func point(_ part: Part) async {
        guard may.contains("show") else { return }
        await bringIntoView(part)
        app.ring(again(part.key) ?? part)
    }

    private func bringIntoView(_ part: Part) async {
        // Twice: a large title comes back as one scrolls up, and takes room again.
        for level in part.areas.indices.reversed().flatMap({ [$0, $0] }) {
            guard let now = again(part.key), level < now.areas.count else { return }
            let area = now.areas[level], sideways = area.sideways
            let begins = sideways ? now.box.minX : now.box.minY, long = sideways ? now.box.width : now.box.height
            let first = sideways ? area.box.minX : area.box.minY
            let end = sideways ? area.box.maxX : min(area.box.maxY, app.bottom)
            let free = end - first
            let margin = sideways ? 0 : min(edge, free / 5)
            if free <= 0 || (begins >= first + margin && begins + long <= end - margin) { continue }
            let by = begins - first - max(0, (free - long) / 2)
            if abs(by) < 2 || !area.more(ahead: by > 0) { continue }
            area.scroll(by: by)
            await rests(part.key)
        }
        if let now = again(part.key), now.box.maxY > app.bottom { app.hideKeyboard() }
    }

    /// A list that glides has arrived once it stands still.
    private func rests(_ key: String) async {
        var was: CGPoint?
        for _ in 0..<20 {
            await pause(60)
            guard let now = again(key)?.box.origin, now != was else { return }
            was = now
        }
    }

    private func scroll(_ to: String, _ part: Part?) async throws -> String {
        func goes(_ area: Area) -> Bool { !area.sideways && (area.more(ahead: true) || area.more(ahead: false)) }
        func size(_ area: Area) -> CGFloat { area.box.width * area.box.height }
        // The largest that is seen, if none is named.
        let area = part.map { $0.areas.last(where: goes) } ?? areas(of: app.look().parts).filter(goes).max { size($0) < size($1) }
        guard let area else { throw Refused("Nothing scrolls here: all of it is on the screen.") }
        guard ["up", "down", "top", "bottom"].contains(to) else { throw Refused("Scroll 'up', 'down', 'top' or 'bottom'.") }
        let ahead = to == "down" || to == "bottom", end = ahead ? "bottom" : "top"
        if !area.more(ahead: ahead) { return "Already at the \(end)." }
        if to == end { area.scrollToEnd(ahead: ahead) } else { area.scroll(by: (ahead ? 0.8 : -0.8) * area.box.height) }
        // A long list draws the rest only as it comes into view.
        await pause(2 * settled)
        var gone = 0
        while to == end && area.more(ahead: ahead) && gone < glides {
            await pause(50)
            gone += 50
        }
        return area.more(ahead: ahead) ? "Scrolled \(ahead ? "down" : "up")." : "Scrolled to the \(end)."
    }
}

@MainActor
private func areas(of parts: [Part]) -> [Area] {
    var known = Set<String>()
    return parts.flatMap(\.areas).filter { known.insert($0.key).inserted }
}

private func usable(_ part: Part) throws {
    if part.isDisabled { throw Refused("\(part.name) is disabled now. Something else may have to be done first.") }
}

private func writable(_ part: Part) throws {
    try usable(part)
    if part.isPrivate { throw Refused("\(part.name) is private: ask the user to fill it in themself, and do not ask them to say it.") }
}

private func stateOf(_ part: Part) -> String {
    let says = part.state + (part.isPrivate ? ["only the user fills this in"] : []) + (part.isDisabled ? ["disabled"] : [])
    let state = says.isEmpty ? "" : " " + says.joined(separator: ", ")
    guard let options = part.options, !part.isPrivate else { return state }
    let more = options.count > mostOptions ? " | … \(options.count - mostOptions) more" : ""
    return "\(state): \(options.prefix(mostOptions).map { plain($0, 40) }.joined(separator: " | "))\(more)"
}

/// As one reads: line by line, and what scrolls in one piece, also the end of it that is far below.
@MainActor
private func inOrder(_ all: [Part], _ level: Int) -> [Part] {
    struct Piece { let at: Int, box: CGRect, scrolls: Bool; var all: [Part] }
    var pieces: [Piece] = [], places: [String: Int] = [:]
    for one in all {
        let area = level < one.areas.count ? one.areas[level] : nil
        if let area, let place = places[area.key] {
            pieces[place].all.append(one)
            continue
        }
        if let area { places[area.key] = pieces.count }
        pieces.append(Piece(at: pieces.count, box: area?.box ?? one.box, scrolls: area != nil, all: [one]))
    }
    // Two that are equal keep the order the app has them in.
    pieces.sort { ($0.box.minY, $0.at) < ($1.box.minY, $1.at) }
    var rows: [[Piece]] = []
    for one in pieces {
        if let first = rows.last?.first, one.box.midY < first.box.maxY { rows[rows.count - 1].append(one) } else { rows.append([one]) }
    }
    return rows.flatMap { $0.sorted { ($0.box.minX, $0.at) < ($1.box.minX, $1.at) } }
        .flatMap { $0.scrolls ? inOrder($0.all, level + 1) : $0.all }
}

/// On a very long screen: what is closest to what the user sees, in its own order.
private func nearest(_ all: [Part], _ bottom: CGFloat) -> [Part] {
    let far = all.indices.sorted { abs(all[$0].box.midY - bottom / 2) < abs(all[$1].box.midY - bottom / 2) }
    let kept = Set(far.prefix(most))
    return all.indices.filter(kept.contains).map { all[$0] }
}
