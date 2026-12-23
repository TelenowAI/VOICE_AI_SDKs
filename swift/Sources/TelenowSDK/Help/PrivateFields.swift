// The fields that the agent never fills in: passwords, card numbers, one-time codes. They are in its list, so that it can
// point at them, and the user fills them in. What is private for the agent as a whole (`agentPrivate`) is not in the list
// at all.

import Foundation

private let bySystem = "password|one-?time-?code|sms-?otp|credit-?card|^cc-"

/// The names apps give such fields when they say nothing to the system. Whole words: `card` is in `discard` too.
private let byName = "(^|[^a-z])(password|passwd|passcode|pwd|pin|otp|cvv2?|cvc2?|csc|card ?(number|no|num)|cc ?(number|no|num)|"
    + "security ?code|ssn|aadhaar|aadhar|iban|account ?(number|no))([^a-z]|$)"

/// `cardNumber`, `card_number` and `card-number` as `card number`.
private func words(_ name: String) -> String {
    name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        .replacingOccurrences(of: "[_\\-.\\[\\]]+", with: " ", options: .regularExpression)
}

/// `hints`: what the field says to the system for filling it in by itself (`textContentType`). `names`: its label, its
/// identifier.
func isPrivate(obscured: Bool = false, hints: [String] = [], names: [String?] = []) -> Bool {
    obscured
        // `creditCardNumber`, `new-password` and `oneTimeCode`, however a system writes them.
        || hints.contains { has($0, bySystem) || has(words($0).replacingOccurrences(of: " ", with: "-"), bySystem) }
        || names.contains { $0.map { has(words($0), byName) } ?? false }
}
