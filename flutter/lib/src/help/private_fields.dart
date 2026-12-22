/// The fields that the agent never fills in: passwords, card numbers, one-time codes. They are in its list, so that it can
/// point at them, and the user fills them in. What is inside an `AgentPrivate` is not in the list at all.
library;

final _bySystem = RegExp(r'password|one-?time-?code|sms-?otp|credit-?card|^cc-', caseSensitive: false);

/// The names apps give such fields when they say nothing to the system. Whole words: `card` is in `discard` too.
final _byName = RegExp(
  r'(^|[^a-z])(password|passwd|passcode|pwd|pin|otp|cvv2?|cvc2?|csc|card ?(number|no|num)|cc ?(number|no|num)|security ?code|ssn|aadhaar|aadhar|iban|account ?(number|no))([^a-z]|$)',
  caseSensitive: false,
);

final _humps = RegExp('([a-z])([A-Z])');
final _joints = RegExp(r'[_\-.\[\]]+');

/// `cardNumber`, `card_number` and `card-number` as `card number`.
String _words(String name) => name.replaceAllMapped(_humps, (m) => '${m[1]} ${m[2]}').replaceAll(_joints, ' ');

/// [hints]: what the field says to the system for filling it in by itself (`AutofillHints`). [names]: its label, its key.
bool isPrivate({bool obscured = false, Iterable<String> hints = const [], Iterable<String?> names = const []}) =>
    obscured ||
    // `creditCardNumber`, `newPassword` and `oneTimeCode`, however a system writes them.
    hints.any((one) => _bySystem.hasMatch(one) || _bySystem.hasMatch(_words(one).replaceAll(' ', '-'))) ||
    names.any((one) => one != null && _byName.hasMatch(_words(one)));
