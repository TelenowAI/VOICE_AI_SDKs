/// The help on the screen, during one call: what is on the screen goes to the server, and the agent's wishes go to it.
///
///     to the server    page_can · page, in parts when it is long · page_outcome, after the list it changed · page_off
///     from it          page_may · page_act
///
/// The server says first what the agent's owner allows (`page_may`). Before that nothing is read, and when it is nothing,
/// the call is one like any other.
/// Who makes it: `agent_help.dart`. Who calls it: `Telenow`, on its web socket.
library;

import 'dart:async';

import '../../telenow.dart' show CallHelp;
import 'screen.dart';
import 'words.dart';

/// `off`: this call has none of it, or not yet.
enum HelpState { off, on, stopped }

/// More than this in one message is cut in two.
const _part = 3500;

/// No answer to `page_can` within this: say it again.
const _answers = Duration(seconds: 3);
const _tries = 5;

const _notAllowed =
    'telenow: the agent does not help on the screen in this call. Turn on "Help in your mobile app" in its Publish settings, and start the call with `appHelp: true`.';
const _noAnswer = 'telenow: the server does not answer about help on the screen. The call goes on without it.';

/// Whole lines, so that the server puts them together with a line break.
List<String> inParts(String list) {
  final parts = <String>[];
  for (final line in list.split('\n')) {
    if (parts.isNotEmpty && parts.last.length + line.length < _part) {
      parts.last += '\n$line';
    } else {
      parts.add(line);
    }
  }
  return parts;
}

class HelpOnCall implements CallHelp {
  final Screen _screen;

  /// To the server. What cannot be sent is lost: [listens] says it again.
  final void Function(Map<String, Object?> message) _send;
  final void Function(HelpState state) _onState;
  final void Function(String words)? _warn;

  HelpState state = HelpState.off;
  Timer? _asking;
  bool _over = false;

  HelpOnCall(this._screen, this._send, this._onState, [this._warn]);

  /// The server listens now, or again after the line was lost: it may not have heard what was said before.
  @override
  void listens() {
    // After the end: the same call was started anew.
    _over = false;
    if (state == HelpState.stopped) return _send({'event': 'page_off'});
    _ask(1);
  }

  void _ask(int time) {
    _asking?.cancel();
    _send({'event': 'page_can', 'can': _screen.can(), 'stays': true, 'app': true});
    _asking = Timer(_answers, () {
      _asking = null;
      time < _tries ? _ask(time + 1) : _warn?.call(_noAnswer);
    });
  }

  @override
  void hear(Map<String, dynamic> message) {
    if (_over) return;
    switch (message['event']) {
      case 'page_may':
        _asking?.cancel();
        _asking = null;
        if (state == HelpState.stopped) return;
        final said = message['may'];
        final may = said is List ? helps.where(said.contains).toList() : const <String>[];
        if (may.isEmpty) {
          _warn?.call(_notAllowed);
          _screen.end();
          return _becomes(HelpState.off);
        }
        _screen.begin(may, _tell);
        _becomes(HelpState.on);
      case 'page_act':
        final action = message['action'];
        if (action is! Map) return;
        _screen.act(action, (outcome) {
          if (!_over) _send({'event': 'page_outcome', 'n': message['n'], 'ok': outcome.ok, 'message': outcome.message});
        });
    }
  }

  void _tell(String list) {
    final parts = inParts(list);
    for (var at = 0; at < parts.length; at++) {
      _send({'event': 'page', 'page': parts[at], if (at < parts.length - 1) 'more': true});
    }
  }

  /// By the user. It holds until the call is over.
  void stop() {
    if (_over || state != HelpState.on) return;
    _screen.end();
    _becomes(HelpState.stopped);
    _send({'event': 'page_off'});
  }

  @override
  void ended() {
    if (_over) return;
    _over = true;
    _asking?.cancel();
    _screen.end();
    _becomes(HelpState.off);
  }

  void _becomes(HelpState next) {
    if (state == next) return;
    state = next;
    _onState(next);
  }
}
