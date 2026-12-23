// The help on the screen, during one call: what is on the screen goes to the server, and the agent's wishes go to it.
//
//     to the server    page_can · page, in parts when it is long · page_outcome, after the list it changed · page_off
//     from it          page_may · page_act
//
// The server says first what the agent's owner allows (`page_may`). Before that nothing is read, and when it is nothing,
// the call is one like any other.
// Who makes it: `AgentHelp.swift`. Who calls it: `TelenowCall`, on its web socket.

import Foundation

/// `off`: this call has none of it, or not yet.
public enum HelpState { case off, on, stopped }

/// More than this in one message is cut in two.
private let partSize = 3500
/// No answer to `page_can` within this: say it again.
private let answers = 3000 // ms
private let tries = 5

private let notAllowed = "telenow: the agent does not help on the screen in this call. Turn on \"Help in your mobile app\" in its Publish settings, and start the call with `appHelp: true`."
private let noAnswer = "telenow: the server does not answer about help on the screen. The call goes on without it."

/// Whole lines, so that the server puts them together with a line break.
func inParts(_ list: String) -> [String] {
    var parts: [String] = []
    for line in list.components(separatedBy: "\n") {
        if let last = parts.last, last.count + line.count < partSize { parts[parts.count - 1] = "\(last)\n\(line)" } else { parts.append(line) }
    }
    return parts
}

@MainActor
final class HelpOnCall {
    private let screen: Screen
    /// To the server. What cannot be sent is lost: `listens` says it again.
    private let send: ([String: Any]) -> Void
    private let onState: (HelpState) -> Void
    private let warn: (String) -> Void
    private(set) var state = HelpState.off
    private var asking: Task<Void, Never>?
    private var over = false

    init(_ screen: Screen, send: @escaping ([String: Any]) -> Void, onState: @escaping (HelpState) -> Void, warn: @escaping (String) -> Void = { _ in }) {
        self.screen = screen
        self.send = send
        self.onState = onState
        self.warn = warn
    }

    /// The server listens now, or again after the line was lost: it may not have heard what was said before.
    func listens() {
        // After the end: the same call was started anew.
        over = false
        if state == .stopped { return send(["event": "page_off"]) }
        asking?.cancel()
        asking = Task { [weak self] in
            for _ in 0..<tries {
                guard let self, !Task.isCancelled else { return }
                self.send(["event": "page_can", "can": self.screen.can, "stays": true, "app": true])
                await pause(answers)
            }
            if !Task.isCancelled { self?.warn(noAnswer) }
        }
    }

    func hear(_ message: [String: Any]) {
        if over { return }
        switch message["event"] as? String {
        case "page_may":
            asking?.cancel()
            if state == .stopped { return }
            let said = message["may"] as? [Any] ?? []
            let may = helps.filter { help in said.contains { $0 as? String == help } }
            if may.isEmpty {
                warn(notAllowed)
                screen.end()
                return becomes(.off)
            }
            screen.begin(may) { [weak self] in self?.tell($0) }
            becomes(.on)
        case "page_act":
            guard let action = message["action"] as? [String: Any] else { return }
            screen.act(action) { [weak self] outcome in
                guard let self, !self.over else { return }
                self.send(["event": "page_outcome", "n": message["n"] ?? 0, "ok": outcome.ok, "message": outcome.message])
            }
        default:
            break
        }
    }

    private func tell(_ list: String) {
        let parts = inParts(list)
        for (at, part) in parts.enumerated() {
            send(at < parts.count - 1 ? ["event": "page", "page": part, "more": true] : ["event": "page", "page": part])
        }
    }

    /// By the user. It holds until the call is over.
    func stop() {
        if over || state != .on { return }
        screen.end()
        becomes(.stopped)
        send(["event": "page_off"])
    }

    func ended() {
        if over { return }
        over = true
        asking?.cancel()
        screen.end()
        becomes(.off)
    }

    private func becomes(_ next: HelpState) {
        if state == next { return }
        state = next
        onState(next)
    }
}
