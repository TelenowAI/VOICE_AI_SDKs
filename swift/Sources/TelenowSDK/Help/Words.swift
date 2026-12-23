// What the agent may ask of the screen, and what is answered. The Telenow server speaks in the same words, and so do the
// other SDKs. An app runs no code that comes from outside, so these are all.

import Foundation

let helps = ["show", "scroll", "fill", "select", "click", "open"]

struct Outcome: Equatable {
    let ok: Bool
    /// For the agent: what happened, or why not and what to do instead.
    let message: String
}

/// Said to the agent.
struct Refused: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// One line, and nothing in it that looks like a line of our own list: the words are the app's, not ours.
func plain(_ text: String?, _ longest: Int = 80) -> String {
    let line = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .replacingOccurrences(of: "[\"\\[\\]]", with: "'", options: .regularExpression)
    return line.count > longest ? line.prefix(longest - 1) + "…" : line
}

func has(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

/// What a field says after the agent has written `wanted` into it, for the agent. `nil`: it kept what it said before, and
/// what the user typed there is not told.
func taken(before: String, now: String, wanted: String) -> String? {
    func core(_ text: String) -> String { String(text.filter { $0.isLetter || $0.isNumber }).lowercased() }
    let asked = core(wanted)
    return now == before && now != wanted && (asked.isEmpty || !core(now).contains(asked)) ? nil : now
}
