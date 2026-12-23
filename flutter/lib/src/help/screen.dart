/// The screen as the agent knows it: what is on it, as a short list, and what may be done there.
///
///     Screen: Book a visit
///     # Your details
///     e1 field "Full name" empty
///     e2 choice "Doctor" empty: Dr Rao | Dr Iyer
///     e3 button "Book"
///     Other screens:
///     - "My bookings" (only after logging in): your visits, and how to cancel one
///
/// A name stays with its part as long as that is there and says the same, and is never given to another one: an answer that
/// comes late cannot hit the wrong thing. What the user typed is never in the list, only whether a field is empty.
///
/// No Flutter in here, so that it runs in a plain test. Not in here: how a screen is read (`reader.dart`), the call
/// (`on_call.dart`), the ring (`agent_help.dart`).
library;

import 'dart:async';
import 'dart:math' as math;

import 'words.dart';

/// Where something is, in the window.
class Box {
  final double left, top, width, height;
  const Box(this.left, this.top, this.width, this.height);
  double get right => left + width;
  double get bottom => top + height;
}

/// A part of the app that scrolls.
abstract class Area {
  /// The same as long as it is there.
  Object get key;
  Box get box;

  /// It goes from side to side.
  bool get sideways;

  /// There is more this way.
  bool more({required bool ahead});

  /// It draws what is far away only when that comes near: the list cannot tell of it.
  bool get lazy;
  void scrollBy(double by);
  void scrollToEnd({required bool ahead});
}

enum Kind { heading, message, field, box, choice, button }

class Part {
  /// The same as long as it is there.
  final Object key;
  final Kind kind;
  final String label;

  /// `required`, `empty`, `ticked` …: what the agent is told of it.
  final List<String> state;
  final List<String>? options;

  /// Only the user fills this in.
  final bool private;
  final bool disabled;
  final Box box;

  /// What it scrolls in, from the outside in.
  final List<Area> areas;
  final void Function()? press;

  /// Takes it over and gives back what it says then, or refuses.
  final Future<String?> Function(String text)? fill;

  const Part({
    required this.key,
    required this.kind,
    required this.label,
    required this.box,
    this.state = const [],
    this.options,
    this.private = false,
    this.disabled = false,
    this.areas = const [],
    this.press,
    this.fill,
  });

  /// As the agent calls it.
  String get name => '"${plain(label)}"';
}

/// Another screen the agent may open.
class AppScreen {
  /// As users know it.
  final String name;

  /// What it is for.
  final String? about;

  /// Only after the user has logged in.
  final bool login;
  const AppScreen(this.name, {this.about, this.login = false});
}

class Seen {
  /// The screen the user is on, if it has a name.
  final String? here;
  final List<Part> parts;
  const Seen(this.here, this.parts);
}

/// The app around the screen.
abstract class App {
  /// The help begins, and [look] is called from now on.
  Future<void> begins();
  void ends();

  List<AppScreen> get screens;
  void Function(String name)? get open;

  /// The app is in front of the user now.
  bool get inFront;

  /// The lowest line of the window that the keyboard leaves free.
  double get bottom;
  void hideKeyboard();

  /// What is to be seen or could be scrolled to now.
  Seen look();

  /// Around this part for a while; `null`: away with it.
  void ring(Part? part);
}

/// More than this no agent needs at once, and every line is read again at every answer.
const _most = 100;
const _mostOptions = 15;

/// The app is left to finish: this long without a change …
const _quiet = 250; // ms
/// … but one that never rests is read all the same.
const _atLatest = 1500; // ms
/// Long enough for the app to take something and draw itself anew.
const _settled = 150; // ms

/// A long list glides this long until its end at most.
const _glides = 1500; // ms
/// A new screen has come within this, or it did not open.
const _opens = 2500; // ms
/// Another screen than the wanted one that stays this long is where the app leads.
const _elsewhere = 500; // ms
const _edge = 60.0;

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
String _same(String text) => plain(text, 200).toLowerCase();
bool _is(String? here, AppScreen screen) => here != null && _same(here) == _same(screen.name);

class Screen {
  final App _app;
  final _names = <Object, String>{};
  var _listed = <String, Object>{};
  int _last = 0;
  String _told = '';
  void Function(String list)? _onChange;
  List<String> _may = const [];
  Timer? _resting, _latest;

  /// One after the other: two answers at once would get into each other's way.
  Future<void> _busy = Future.value();

  Screen(this._app);

  bool get isRead => _onChange != null;

  /// What this app can do, whatever the agent's owner allows.
  List<String> can() => helps.where((help) => help != 'open' || (_app.open != null && _app.screens.isNotEmpty)).toList();

  /// From now on it is read, and [onChange] hears of every other list. Before, and after [end], nobody reads it.
  void begin(List<String> may, void Function(String list) onChange) {
    _may = may;
    _onChange = onChange;
    _told = '';
    _next(() async {
      await _app.begins();
      _tell();
    });
  }

  void end() {
    if (_onChange == null) return;
    _may = const [];
    _onChange = null;
    _rested();
    _app.ring(null);
    _app.ends();
  }

  Future<void> _next(FutureOr<void> Function() work) => _busy = _busy.then((_) => work()).catchError((Object _) {});

  /// Something on the screen is new, gone, or says something else.
  void changed() {
    if (_onChange == null) return;
    void look() {
      _rested();
      // Not while an action is under way: it says itself how the screen is afterwards.
      _next(_tell);
    }

    _resting?.cancel();
    _resting = Timer(const Duration(milliseconds: _quiet), look);
    _latest ??= Timer(const Duration(milliseconds: _atLatest), look);
  }

  void _rested() {
    _resting?.cancel();
    _latest?.cancel();
    _resting = _latest = null;
  }

  void _tell() {
    if (_onChange == null) return;
    final before = _told;
    final now = read();
    if (now != before) _onChange?.call(now);
  }

  /// [then]: with the outcome, after the list if that is another one now.
  Future<void> act(Map action, void Function(Outcome outcome) then) => _next(() async {
        Outcome outcome;
        try {
          if (_onChange == null) throw const Refused('The user has turned help on the screen off.');
          if (!_app.inFront) throw const Refused('The app is in the background now, and the user does not see it. Ask them to open it again.');
          if (_told.isEmpty) _tell();
          outcome = await _carryOut(action);
        } on Refused catch (why) {
          outcome = Outcome(false, why.message);
        } catch (_) {
          // The app's own code may throw at a press: that is an answer too, not the end of the help.
          outcome = const Outcome(false, 'The app did not allow that.');
        }
        try {
          _tell();
        } catch (_) {
          // The next change is read again.
        }
        then(outcome);
      });

  // ---- The list ------------------------------------------------------------------------------------------------------

  /// Looks at the screen anew.
  String read() {
    final Seen(:here, :parts) = _app.look();
    final all = _inOrder(parts, 0);
    final shown = all.length > _most ? _nearest(all, _app.bottom) : all;
    _listed = {};
    final lines = <String>[
      for (final part in shown)
        switch (part.kind) {
          Kind.heading => '# ${plain(part.label)}',
          Kind.message => '! ${plain(part.label, 160)}',
          _ => '${_nameOf(part)} ${part.kind.name} ${part.name}${_stateOf(part)}',
        },
    ];
    // Of what is gone for good no name is kept.
    if (_names.length > 1000) _names.removeWhere((key, name) => !_listed.containsKey(name));
    final left = all.length - shown.length;
    return _told = [
      'Screen: ${plain(here ?? 'of the app', 120)}',
      ...lines,
      if (left > 0)
        '($left more further away: scroll to see them)'
      else if (_areas(parts).any((area) => area.lazy && !area.sideways && area.more(ahead: true)))
        '(there may be more further down: scroll to see it)',
      ..._others(here),
    ].join('\n');
  }

  String _nameOf(Part part) {
    final name = _names[part.key] ??= 'e${++_last}';
    _listed[name] = part.key;
    return name;
  }

  List<String> _others(String? here) {
    if (!_may.contains('open') || _app.open == null) return const [];
    final others = _app.screens.where((one) => !_is(here, one));
    return [
      if (others.isNotEmpty) 'Other screens:',
      for (final one in others)
        '- "${plain(one.name)}"${one.login ? ' (only after logging in)' : ''}${one.about != null ? ': ${plain(one.about, 200)}' : ''}',
    ];
  }

  Part _find(Object? name) {
    final key = _listed[name];
    if (key == null) throw Refused('There is no ${plain('$name', 20)} on the screen. Use a name from the latest list.');
    return _again(key) ?? (throw Refused('$name is no longer on the screen. Use a name from the latest list.'));
  }

  /// The same part, as it is and where it is now.
  Part? _again(Object key) {
    for (final part in _app.look().parts) {
      if (part.key == key) return part;
    }
    return null;
  }

  // ---- The hands -----------------------------------------------------------------------------------------------------

  void _need(String help) {
    if (!_may.contains(help)) throw Refused("This app does not allow '$help'. Tell the user how to do it themself.");
  }

  Future<Outcome> _carryOut(Map action) async {
    switch (action['do']) {
      case 'show':
        _need('show');
        final part = _find(action['id']);
        await _point(part);
        return Outcome(true, 'The user sees a ring around ${part.name}.');
      case 'scroll':
        _need('scroll');
        return Outcome(true, await _scroll('${action['to']}', action['id'] == null ? null : _find(action['id'])));
      case 'fill':
        _need('fill');
        final fields = action['fields'];
        if (fields is! List || fields.isEmpty) throw const Refused('No field was named.');
        // One that fails does not stop the others: the agent asks again for that one only.
        final said = <String>[];
        var ok = true;
        for (final field in fields) {
          try {
            said.add(await _fill(_find((field as Map)['id']), '${field['text']}'));
          } on Refused catch (why) {
            ok = false;
            said.add(why.message);
          }
        }
        return Outcome(ok, said.join(' '));
      case 'select':
        _need('select');
        return Outcome(true, await _choose(_find(action['id']), '${action['option']}'));
      case 'click':
        _need('click');
        final found = _find(action['id']);
        _usable(found);
        if (found.private) throw Refused('${found.name} is for the user alone.');
        if (found.press == null) throw Refused('${found.name} cannot be pressed.');
        await _point(found);
        _still(found).press!();
        await _wait(_settled);
        return Outcome(true, '${found.name} was pressed.');
      case 'open':
        _need('open');
        return Outcome(true, await _open('${action['page']}'));
      default:
        throw const Refused('There is no such action.');
    }
  }

  /// It has been scrolled to: what was taken hold of before may be another one now.
  Part _still(Part part) => _again(part.key) ?? (throw Refused('${part.name} is no longer on the screen. Use a name from the latest list.'));

  Future<String> _fill(Part part, String text) async {
    _writable(part);
    if (part.kind == Kind.choice) return _choose(part, text);
    if (part.fill == null) throw Refused('${part.name} is not a field that can be filled. Try to press it.');
    await _point(part);
    if (part.kind == Kind.box) {
      final on = !RegExp(r'^(no|false|off|0|untick|uncheck)$', caseSensitive: false).hasMatch(text.trim());
      final now = await _still(part).fill!(on ? 'on' : 'off');
      if ((now == 'on') != on) throw Refused('${part.name} did not change.');
      return '${part.name} is ${on ? 'ticked' : 'not ticked'}.';
    }
    final now = await _still(part).fill!(text);
    if (now == null || (now.isEmpty && text.isNotEmpty)) throw Refused('${part.name} did not take that. It may need another format.');
    // A date or a phone number may be written another way than it was said. That is fine, but the agent should know.
    return now == text ? '${part.name} is filled in.' : "${part.name} now says '${plain(now)}'.";
  }

  Future<String> _choose(Part part, String wanted) async {
    _writable(part);
    final options = part.options;
    if (options == null || part.fill == null) throw Refused('${part.name} is no plain list. Press it, then press what is wanted in the new list.');
    final same = options.where((one) => _same(one) == _same(wanted));
    final starts = options.where((one) => _same(one).startsWith(_same(wanted)));
    final option = same.isNotEmpty ? same.first : (wanted.trim().isNotEmpty && starts.length == 1 ? starts.first : null);
    if (option == null) {
      throw Refused("${part.name} has no '${plain(wanted, 40)}'. It has: ${options.take(40).map((one) => plain(one, 40)).join(' | ')}");
    }
    await _point(part);
    if (await _still(part).fill!(option) != option) throw Refused("${part.name} did not keep '${plain(option, 40)}'.");
    return "${part.name} is now '${plain(option, 40)}'.";
  }

  Future<String> _open(String name) async {
    final open = _app.open;
    final wanted = _app.screens.where((one) => _same(one.name) == _same(name)).firstOrNull;
    if (wanted == null || open == null) throw Refused('The app has no screen \'${plain(name, 60)}\'. Use a name from "Other screens".');
    final from = _app.look().here;
    if (_is(from, wanted)) return '"${plain(wanted.name)}" is open already.';
    open(wanted.name);
    // An app that does not name its screens cannot say when the new one is there.
    var other = 0;
    for (var gone = 0; from != null && gone < _opens; gone += 50, await _wait(50)) {
      final now = _app.look().here;
      if (_is(now, wanted)) {
        await _wait(_settled);
        return '"${plain(wanted.name)}" is open.';
      }
      // Another one, for example the login: it may only be on the way to the one that is wanted.
      other = now == from ? 0 : other + 50;
      if (other > _elsewhere) break;
    }
    await _wait(_settled);
    final now = _app.look().here;
    return _is(now, wanted)
        ? '"${plain(wanted.name)}" is open.'
        : now != null
            ? 'The app has opened "${plain(now)}" instead.'
            : 'The app was asked to open "${plain(wanted.name)}".';
  }

  /// Brings it to where the user sees it, and puts the ring around it.
  Future<void> _point(Part part) async {
    if (!_may.contains('show')) return;
    await _bringIntoView(part);
    _app.ring(_again(part.key) ?? part);
  }

  Future<void> _bringIntoView(Part part) async {
    for (var level = part.areas.length - 1; level >= 0; level--) {
      final now = _again(part.key);
      if (now == null || level >= now.areas.length) return;
      final area = now.areas[level];
      final (begins, long) = area.sideways ? (now.box.left, now.box.width) : (now.box.top, now.box.height);
      final first = area.sideways ? area.box.left : area.box.top;
      final last = area.sideways ? area.box.right : math.min(area.box.bottom, _app.bottom);
      final free = last - first;
      final edge = area.sideways ? 0.0 : math.min(_edge, free / 5);
      if (free <= 0 || (begins >= first + edge && begins + long <= last - edge)) continue;
      final by = begins - first - math.max(0, (free - long) / 2);
      if (by.abs() < 2 || !area.more(ahead: by > 0)) continue;
      area.scrollBy(by);
      await _rests(part.key);
    }
    final now = _again(part.key);
    if (now != null && now.box.bottom > _app.bottom) _app.hideKeyboard();
  }

  /// A list that glides has arrived once it stands still.
  Future<void> _rests(Object key) async {
    Box? was;
    for (var i = 0; i < 20; i++) {
      await _wait(60);
      final now = _again(key)?.box;
      if (now == null || (was != null && now.left == was.left && now.top == was.top)) return;
      was = now;
    }
  }

  Future<String> _scroll(String to, Part? part) async {
    bool goes(Area area) => !area.sideways && (area.more(ahead: true) || area.more(ahead: false));
    Area? area;
    if (part != null) {
      area = part.areas.where(goes).lastOrNull;
    } else {
      // The largest that is seen.
      for (final one in _areas(_app.look().parts)) {
        if (goes(one) && (area == null || one.box.width * one.box.height > area.box.width * area.box.height)) area = one;
      }
    }
    if (area == null) throw const Refused('Nothing scrolls here: all of it is on the screen.');
    final ahead = switch (to) { 'down' || 'bottom' => true, 'up' || 'top' => false, _ => throw const Refused("Scroll 'up', 'down', 'top' or 'bottom'.") };
    if (!area.more(ahead: ahead)) return 'Already at the ${ahead ? 'bottom' : 'top'}.';
    final toEnd = to == 'top' || to == 'bottom';
    if (toEnd) {
      area.scrollToEnd(ahead: ahead);
    } else {
      area.scrollBy((ahead ? 0.8 : -0.8) * area.box.height);
    }
    // A long list draws the rest only as it comes into view.
    await _wait(2 * _settled);
    for (var gone = 0; toEnd && area.more(ahead: ahead) && gone < _glides; gone += 50) {
      await _wait(50);
    }
    return area.more(ahead: ahead) ? 'Scrolled ${ahead ? 'down' : 'up'}.' : 'Scrolled to the ${ahead ? 'bottom' : 'top'}.';
  }
}

Iterable<Area> _areas(List<Part> parts) => {for (final part in parts) for (final area in part.areas) area.key: area}.values;

void _usable(Part part) {
  if (part.disabled) throw Refused('${part.name} is disabled now. Something else may have to be done first.');
}

void _writable(Part part) {
  _usable(part);
  if (part.private) throw Refused('${part.name} is private: ask the user to fill it in themself, and do not ask them to say it.');
}

String _stateOf(Part part) {
  final says = [...part.state, if (part.private) 'only the user fills this in', if (part.disabled) 'disabled'];
  final state = says.isEmpty ? '' : ' ${says.join(', ')}';
  final options = part.options;
  if (options == null || part.private) return state;
  final more = options.length > _mostOptions ? ' | … ${options.length - _mostOptions} more' : '';
  return '$state: ${options.take(_mostOptions).map((one) => plain(one, 40)).join(' | ')}$more';
}

/// As one reads: line by line, and what scrolls in one piece, also the end of it that is far below.
List<Part> _inOrder(List<Part> all, int level) {
  final pieces = <Object, ({Box box, bool scrolls, List<Part> all})>{};
  for (final one in all) {
    final area = level < one.areas.length ? one.areas[level] : null;
    pieces.putIfAbsent(area?.key ?? one, () => (box: area?.box ?? one.box, scrolls: area != null, all: [])).all.add(one);
  }
  // `sort` may swap two that are equal, and the app has them in an order.
  final placed = pieces.values.indexed.toList()
    ..sort((a, b) => a.$2.box.top != b.$2.box.top ? a.$2.box.top.compareTo(b.$2.box.top) : a.$1.compareTo(b.$1));
  final rows = <List<(int, ({Box box, bool scrolls, List<Part> all}))>>[];
  for (final one in placed) {
    if (rows.isNotEmpty && one.$2.box.top + one.$2.box.height / 2 < rows.last.first.$2.box.bottom) {
      rows.last.add(one);
    } else {
      rows.add([one]);
    }
  }
  return [
    for (final row in rows)
      for (final (_, piece) in row..sort((a, b) => a.$2.box.left != b.$2.box.left ? a.$2.box.left.compareTo(b.$2.box.left) : a.$1.compareTo(b.$1)))
        ...piece.scrolls ? _inOrder(piece.all, level + 1) : piece.all,
  ];
}

/// On a very long screen: what is closest to what the user sees, in its own order.
List<Part> _nearest(List<Part> all, double bottom) {
  double far(Part part) => (part.box.top + part.box.height / 2 - bottom / 2).abs();
  final kept = ([...all]..sort((a, b) => far(a).compareTo(far(b)))).take(_most).toSet();
  return all.where(kept.contains).toList();
}
