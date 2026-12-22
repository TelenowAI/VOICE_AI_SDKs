/// What the agent may ask of the screen, and what is answered. The Telenow server speaks in the same words, and so do the
/// other SDKs. An app runs no code that comes from outside, so these are all.
library;

const helps = ['show', 'scroll', 'fill', 'select', 'click', 'open'];

class Outcome {
  final bool ok;

  /// For the agent: what happened, or why not and what to do instead.
  final String message;
  const Outcome(this.ok, this.message);
}

/// Said to the agent.
class Refused implements Exception {
  final String message;
  const Refused(this.message);
  @override
  String toString() => message;
}

final _spaces = RegExp(r'\s+');
final _marks = RegExp(r'["\[\]]');

/// One line, and nothing in it that looks like a line of our own list: the words are the app's, not ours.
String plain(String? text, [int longest = 80]) {
  final line = (text ?? '').replaceAll(_spaces, ' ').replaceAll(_marks, "'").trim();
  final letters = line.runes;
  return letters.length > longest ? '${String.fromCharCodes(letters.take(longest - 1))}…' : line;
}
