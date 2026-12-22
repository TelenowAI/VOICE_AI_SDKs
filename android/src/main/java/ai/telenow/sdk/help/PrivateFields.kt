// The fields that the agent never fills in: passwords, card numbers, one-time codes. They are in its list, so that it can
// point at them, and the user fills them in. What is private for the agent as a whole (`agentPrivate`) is not in the list
// at all.
package ai.telenow.sdk.help

private val BY_SYSTEM = Regex("password|one-?time-?code|sms-?otp|credit-?card|^cc-", RegexOption.IGNORE_CASE)

/** The names apps give such fields when they say nothing to the system. Whole words: `card` is in `discard` too. */
private val BY_NAME = Regex(
    "(^|[^a-z])(password|passwd|passcode|pwd|pin|otp|cvv2?|cvc2?|csc|card ?(number|no|num)|cc ?(number|no|num)|" +
        "security ?code|ssn|aadhaar|aadhar|iban|account ?(number|no))([^a-z]|$)",
    RegexOption.IGNORE_CASE,
)

private val HUMPS = Regex("([a-z])([A-Z])")
private val JOINTS = Regex("[_\\-.\\[\\]]+")

/** `cardNumber`, `card_number` and `card-number` as `card number`. */
private fun words(name: String) = name.replace(HUMPS, "$1 $2").replace(JOINTS, " ")

/** [hints]: what the field says to the system for filling it in by itself (`autofillHints`). [names]: its label, its id. */
internal fun isPrivate(obscured: Boolean = false, hints: List<String> = emptyList(), names: List<String?> = emptyList()): Boolean =
    obscured ||
        // `creditCardNumber`, `new-password` and `smsOTPCode`, however a system writes them.
        hints.any { BY_SYSTEM.containsMatchIn(it) || BY_SYSTEM.containsMatchIn(words(it).replace(' ', '-')) } ||
        names.any { it != null && BY_NAME.containsMatchIn(words(it)) }
