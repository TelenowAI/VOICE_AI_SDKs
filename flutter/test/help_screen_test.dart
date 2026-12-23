import 'package:flutter_test/flutter_test.dart';
import 'package:telenow/src/help/private_fields.dart';
import 'package:telenow/src/help/screen.dart';
import 'package:telenow/src/help/words.dart';

/// An app that is nothing but numbers.
class FakeApp implements App {
  @override
  List<AppScreen> screens = [];
  @override
  void Function(String name)? open;
  @override
  bool inFront = true;
  @override
  double bottom = 800;
  String? here = 'Home';
  List<Part> parts = [];

  /// For parts that move.
  List<Part> Function()? moving;
  int looks = 0, hidden = 0;
  Part? ringed;
  bool begun = false;

  @override
  Future<void> begins() async => begun = true;
  @override
  void ends() => begun = false;
  @override
  void hideKeyboard() => hidden++;
  @override
  void ring(Part? part) => ringed = part;
  @override
  Seen look() {
    looks++;
    return Seen(here, moving?.call() ?? parts);
  }
}

class FakeList implements Area {
  @override
  final Object key;
  @override
  Box box;
  @override
  bool sideways, lazy;
  double offset, end;
  FakeList(this.key, this.box, {this.end = 1000, this.sideways = false, this.lazy = false}) : offset = 0;
  @override
  bool more({required bool ahead}) {
    if (late > 0 && --late == 0) offset = _goal;
    return ahead ? offset < end : offset > 0;
  }

  /// It glides, and is there after it was asked for this many times.
  int late = 0;
  double _goal = 0;
  @override
  void scrollBy(double by) => offset = (offset + by).clamp(0, end);
  @override
  void scrollToEnd({required bool ahead}) {
    _goal = ahead ? end : 0;
    if (late == 0) offset = _goal;
  }
}

Part button(String label, double top, {double left = 0, double height = 40, List<Area> areas = const [], bool disabled = false, bool private = false, void Function()? press, Object? key}) =>
    Part(key: key ?? label, kind: Kind.button, label: label, box: Box(left, top, 100, height), areas: areas, disabled: disabled, private: private, press: press ?? () {});
Part field(String label, double top, List<String> into, {bool private = false, String Function(String)? writes, Object? key}) => Part(
      key: key ?? label,
      kind: Kind.field,
      label: label,
      box: Box(0, top, 100, 40),
      private: private,
      state: [if (!private) 'empty'],
      fill: (text) async {
        final now = (writes ?? (text) => text)(text);
        into.add('$label=$now');
        return now;
      },
    );

void main() {
  late FakeApp app;
  late Screen screen;
  late List<String> lists;
  Future<Outcome> act(WidgetTester t, Map action, [int ms = 5000]) async {
    Outcome? outcome;
    final done = screen.act(action, (one) => outcome = one);
    for (var gone = 0; outcome == null && gone < ms; gone += 20) {
      await t.pump(const Duration(milliseconds: 20));
    }
    await done;
    return outcome!;
  }

  Future<void> begin(WidgetTester t, [List<String> may = helps]) async {
    app.open ??= (_) {};
    screen = Screen(app);
    lists = [];
    screen.begin(may, lists.add);
    await t.pump();
  }

  setUp(() => app = FakeApp());

  testWidgets('★ the list: one thing a line, from the top down, each with a name that stays', (t) async {
    final into = <String>[];
    app
      ..screens = const [AppScreen('Home'), AppScreen('My bookings', about: 'your visits', login: true)]
      ..parts = [
        button('Right', 200, left: 200),
        button('Left', 205),
        field('Full name', 100, into),
        Part(key: 'h', kind: Kind.heading, label: 'Details', box: const Box(0, 50, 100, 20)),
        Part(key: 'c', kind: Kind.choice, label: 'Doctor', box: const Box(0, 150, 100, 40), options: [for (var i = 1; i < 18; i++) 'Dr $i'], state: const ['empty'], fill: (text) async => text),
      ];
    await begin(t);
    expect(lists.single, '''
Screen: Home
# Details
e1 field "Full name" empty
e2 choice "Doctor" empty: ${[for (var i = 1; i < 16; i++) 'Dr $i'].join(' | ')} | … 2 more
e3 button "Left"
e4 button "Right"
Other screens:
- "My bookings" (only after logging in): your visits''');
    app.parts = [button('New', 10), button('Right', 200)];
    screen.changed();
    await t.pump(const Duration(milliseconds: 300));
    expect(lists.last.split('\n').sublist(1, 3), ['e5 button "New"', 'e4 button "Right"']);
  });

  testWidgets('★ nothing is read before the owner’s leave is known, nor after the end', (t) async {
    app.parts = [button('Book', 10)];
    screen = Screen(app);
    screen.changed();
    await t.pump(const Duration(seconds: 2));
    expect(app.looks, 0);
    await begin(t);
    expect(app.begun, true);
    screen.end();
    final before = app.looks;
    app.parts = [];
    screen.changed();
    await t.pump(const Duration(seconds: 2));
    expect([app.looks, app.begun, lists.length], [before, false, 1]);
    expect((await act(t, {'do': 'click', 'id': 'e1'})).message, 'The user has turned help on the screen off.');
  });

  testWidgets('★ what the owner did not allow is refused here too', (t) async {
    var pressed = 0;
    app.parts = [button('Book', 10, press: () => pressed++)];
    await begin(t, ['show']);
    for (final action in [
      {'do': 'click', 'id': 'e1'},
      {'do': 'fill', 'fields': [{'id': 'e1', 'text': 'x'}]},
      {'do': 'open', 'page': 'Home'},
      {'do': 'run', 'code': 'x'},
    ]) {
      expect((await act(t, action)).ok, false);
    }
    expect(pressed, 0);
    expect((await act(t, {'do': 'show', 'id': 'e1'})).ok, true);
    expect(app.ringed?.label, 'Book');
  });

  testWidgets('★ it fills in and chooses, and says what the app made of it; a private one is shown, never filled', (t) async {
    final into = <String>[];
    app.parts = [
      field('Name', 10, into),
      field('Phone', 60, into, writes: (text) => text.replaceAllMapped(RegExp('.{5}'), (m) => '${m[0]} ')),
      field('Date', 110, into, writes: (_) => ''),
      field('Card number', 160, into, private: true),
      Part(key: 'd', kind: Kind.choice, label: 'Doctor', box: const Box(0, 210, 100, 40), options: const ['Dr Rao', 'Dr Iyer', 'Dr Ivanov'], fill: (text) async => text),
    ];
    await begin(t);
    final all = await act(t, {
      'do': 'fill',
      'fields': [
        for (final (id, text) in [('e1', 'Asha'), ('e3', 'tomorrow'), ('e4', '4111'), ('e2', '1234567890'), ('e9', 'x')]) {'id': id, 'text': text},
      ],
    });
    expect(all.ok, false);
    expect(all.message, stringContainsInOrder(['"Name" is filled in.', '"Date" did not take that', '"Card number" is private', '"Phone" now says \'12345 67890\'', 'There is no e9']));
    expect(into, ['Name=Asha', 'Date=', 'Phone=12345 67890 ']);
    expect((await act(t, {'do': 'select', 'id': 'e5', 'option': 'dr iy'})).message, '"Doctor" is now \'Dr Iyer\'.');
    expect((await act(t, {'do': 'select', 'id': 'e5', 'option': 'Dr I'})).message, contains('It has: Dr Rao | Dr Iyer | Dr Ivanov'));
    expect((await act(t, {'do': 'show', 'id': 'e4'})).ok, true);
  });

  testWidgets('★ a name that is late hits nothing else', (t) async {
    var pressed = '';
    app.parts = [button('Cancel visit 20', 10, press: () => pressed = '20')];
    await begin(t);
    app.parts = [button('Cancel visit 21', 10, press: () => pressed = '21')];
    expect((await act(t, {'do': 'click', 'id': 'e1'})).message, contains('no longer on the screen'));
    expect(pressed, '');
  });

  testWidgets('★ the login in the way: the agent soon hears which screen came instead', (t) async {
    app
      ..screens = const [AppScreen('Home'), AppScreen('My bookings')]
      ..open = ((name) => app.here = name == 'My bookings' ? 'Log in' : name);
    await begin(t);
    expect((await act(t, {'do': 'open', 'page': 'my bookings'}, 1200)).message, 'The app has opened "Log in" instead.');
    expect((await act(t, {'do': 'open', 'page': 'Home'}, 600)).message, '"Home" is open.');
    expect((await act(t, {'do': 'open', 'page': 'Home'})).message, '"Home" is open already.');
    expect((await act(t, {'do': 'open', 'page': 'Admin'})).ok, false);
  });

  testWidgets('★ what is further down is scrolled into view first, also from under the keyboard', (t) async {
    final list = FakeList('list', const Box(0, 100, 400, 700));
    var at = 0.0;
    app.moving = () => [
          button('Top', 120 - list.offset, areas: [list]),
          button('Book', 1500 - list.offset, areas: [list], press: () => at = 1500 - list.offset),
        ];
    await begin(t);
    await act(t, {'do': 'click', 'id': 'e2'});
    expect(at, 500, reason: 'as far as the list goes');
    app
      ..moving = null
      ..bottom = 400
      ..parts = [button('Send', 500)];
    await act(t, {'do': 'scroll', 'to': 'down'});
    await act(t, {'do': 'show', 'id': 'e3'});
    expect(app.hidden, 1);
  });

  testWidgets('it scrolls the largest list, and says when that is at its end', (t) async {
    final small = FakeList('small', const Box(0, 0, 400, 50), end: 20), big = FakeList('big', const Box(0, 100, 400, 500), end: 600, lazy: true);
    app.parts = [button('A', 0, areas: [small]), button('B', 100, areas: [big])];
    await begin(t);
    expect(lists.single, contains('(there may be more further down: scroll to see it)'));
    expect((await act(t, {'do': 'scroll', 'to': 'down'})).message, 'Scrolled down.');
    expect(big.offset, 400);
    expect((await act(t, {'do': 'scroll', 'to': 'bottom'})).message, 'Scrolled to the bottom.');
    expect((await act(t, {'do': 'scroll', 'to': 'down'})).message, 'Already at the bottom.');
    expect((await act(t, {'do': 'scroll', 'to': 'down', 'id': 'e1'})).message, 'Scrolled to the bottom.');

    big.late = 8;
    expect((await act(t, {'do': 'scroll', 'to': 'top'})).message, 'Scrolled to the top.', reason: 'it is waited for');
    big.late = 1000;
    expect((await act(t, {'do': 'scroll', 'to': 'bottom'})).message, 'Scrolled down.');
  });

  testWidgets('the app in the background: nothing is done where the user does not see it; one that throws is an answer', (t) async {
    app.parts = [button('Book', 10, press: () => throw StateError('no'))];
    await begin(t);
    app.inFront = false;
    expect((await act(t, {'do': 'click', 'id': 'e1'})).message, contains('in the background'));
    app.inFront = true;
    expect((await act(t, {'do': 'click', 'id': 'e1'})).message, 'The app did not allow that.');
    expect((await act(t, {'do': 'show', 'id': 'e1'})).ok, true);
  });

  testWidgets('a clock does not stop the list; on a very long screen the nearest hundred; words of the app stay words', (t) async {
    await begin(t);
    for (var i = 0; i < 20; i++) {
      app.parts = [button('$i', 10)];
      screen.changed();
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(lists.length, greaterThan(1));
    app.parts = [for (var i = 0; i < 150; i++) button('B$i', i * 50.0)];
    screen.changed();
    await t.pump(const Duration(milliseconds: 300));
    expect(lists.last, allOf(contains('"B0"'), contains('"B99"'), isNot(contains('"B100"')), contains('(50 more further away: scroll to see them)')));
    app.parts = [button('Buy"\ne9 button "Pay', 10)];
    screen.changed();
    await t.pump(const Duration(milliseconds: 300));
    expect(lists.last.split('\n')[1], endsWith('button "Buy\' e9 button \'Pay"'));
  });

  test('★ passwords, cards and codes are known by what the app says of the field, or by its name', () {
    for (final name in ['Password', 'cardNumber', 'card_number', 'Your PIN', 'OTP', 'CVV', 'account number', 'IBAN']) {
      expect(isPrivate(names: [name]), true, reason: name);
    }
    for (final name in ['Discard', 'Pinned city', 'Full name', 'Business card holder', 'Option', '']) {
      expect(isPrivate(names: [name]), false, reason: name);
    }
    for (final hint in ['password', 'newPassword', 'creditCardNumber', 'creditCardSecurityCode', 'oneTimeCode']) {
      expect(isPrivate(hints: [hint]), true, reason: hint);
    }
    expect(isPrivate(hints: ['givenName', 'postalCode']), false);
    expect(isPrivate(obscured: true), true);
  });
}
