import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telenow/help.dart';
import 'package:telenow/telenow.dart';

/// The server's side of a call.
class FakeCall implements HelpedCall {
  CallHelp? help;
  final sent = <Map<String, Object?>>[];
  int _n = 0;
  @override
  void Function() attachHelp(CallHelp help) {
    this.help = help;
    return help.ended;
  }

  @override
  void sendHelp(Map<String, Object?> message) => sent.add(message);
  Iterable<String> get lists => sent.where((one) => one['event'] == 'page').map((one) => one['page']! as String);
  List<String> get lines => lists.last.split('\n');
}

const all = ['show', 'scroll', 'fill', 'select', 'click', 'open'];

extension on WidgetTester {
  Future<void> on(FakeCall call, [List<String> may = all]) async {
    call.help!.listens();
    call.help!.hear({'event': 'page_may', 'may': may});
    await pump();
    await pump(const Duration(milliseconds: 400));
  }

  Future<String> act(FakeCall call, Map<String, Object?> action) async {
    final n = ++call._n;
    call.help!.hear({'event': 'page_act', 'n': n, 'action': action});
    for (var i = 0; i < 300; i++) {
      await pump(const Duration(milliseconds: 20));
      final said = call.sent.where((one) => one['event'] == 'page_outcome' && one['n'] == n).firstOrNull;
      if (said != null) return '${said['ok'] == true ? '' : 'NO: '}${said['message']}';
    }
    throw StateError('no answer to $action');
  }

  /// The name of the part whose line has this in it.
  String named(FakeCall call, String words) => call.lines.firstWhere((line) => line.contains(words)).split(' ').first;
}

Widget app(FakeCall? call, Widget home, {List<AppScreen> screens = const [], void Function(String)? open, GlobalKey<NavigatorState>? navigator, bool note = true, Map<String, WidgetBuilder> routes = const {}}) => MaterialApp(
      navigatorKey: navigator,
      routes: routes,
      home: home,
      builder: (context, child) => AgentHelp(call: call, screens: screens, open: open, note: note, child: child!),
    );

class Form1 extends StatefulWidget {
  final void Function(String)? log;
  const Form1({super.key, this.log});
  @override
  State<Form1> createState() => _Form1State();
}

class _Form1State extends State<Form1> {
  final name = TextEditingController(), pin = TextEditingController();
  bool remind = false, news = true;
  String? doctor, slot, city;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Book a visit'), actions: [IconButton(tooltip: 'Menu', onPressed: () => widget.log?.call('menu'), icon: const Icon(Icons.menu))]),
        body: ListView(
          children: [
            Semantics(header: true, child: const Text('Your details')),
            TextField(controller: name, onChanged: (text) => widget.log?.call('name $text'), decoration: const InputDecoration(labelText: 'Full name', hintText: 'As on your card')),
            TextFormField(
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (text) => widget.log?.call('phone $text'),
              decoration: const InputDecoration(hintText: 'Mobile number', helperText: 'Only digits', errorText: 'Too short'),
            ),
            TextField(controller: pin, obscureText: true, decoration: const InputDecoration(labelText: 'Secret')),
            const TextField(autofillHints: [AutofillHints.creditCardNumber], decoration: InputDecoration(labelText: 'Number on the front')),
            const TextField(key: ValueKey('otp'), decoration: InputDecoration(labelText: 'From the message')),
            TextField(readOnly: true, onTap: () => widget.log?.call('calendar'), decoration: const InputDecoration(labelText: 'Day')),
            CheckboxListTile(value: remind, onChanged: (on) => setState(() => remind = on!), title: const Text('Remind me')),
            SwitchListTile(value: news, onChanged: null, title: const Text('News')),
            RadioListTile<String>(value: 'am', groupValue: slot, onChanged: (one) => setState(() => slot = one), title: const Text('Morning')),
            RadioListTile<String>(value: 'pm', groupValue: slot, onChanged: (one) => setState(() => slot = one), title: const Text('Evening')),
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'Doctor'),
              items: const [DropdownMenuItem(value: 'r', child: Text('Dr Rao')), DropdownMenuItem(value: 'i', child: Text('Dr Iyer'))],
              onChanged: (one) => setState(() => doctor = one),
            ),
            const AgentPrivate(child: ListTile(title: Text('Balance ₹ 9,000'))),
            AgentChoice(
              label: 'City',
              options: const ['Pune', 'Chennai'],
              value: city,
              onChoose: (one) => setState(() => city = one),
              child: Wrap(children: [for (final one in ['Pune', 'Chennai']) OutlinedButton(onPressed: () => setState(() => city = one), child: Text(one))]),
            ),
            ListTile(title: const Text('Visit 20'), subtitle: const Text('Dr Rao'), onTap: () => widget.log?.call('visit'), trailing: TextButton(onPressed: () => widget.log?.call('cancel'), child: const Text('Cancel'))),
            const Text('Only words'),
            const SizedBox(height: 900),
            FilledButton(onPressed: remind ? () => widget.log?.call('book') : null, child: const Text('Book')),
          ],
        ),
      );
}

void main() {
  late FakeCall call;
  setUp(() => call = FakeCall());

  testWidgets('★ what each part of a screen tells the agent, with nothing changed in the app', (t) async {
    t.view.physicalSize = const Size(1200, 3600);
    addTearDown(t.view.reset);
    await t.pumpWidget(app(call, const Form1()));
    expect(t.binding.pipelineOwner.semanticsOwner, isNull, reason: 'before the owner’s leave is known, nothing is read');
    await t.on(call);
    expect(call.lists.single, '''
Screen: Book a visit
# Book a visit
e1 button "Menu"
# Your details
e2 field "Full name" empty
e3 field "Mobile number" empty, a number, marked as wrong
! Too short
e4 field "Secret" only the user fills this in
e5 field "Number on the front" only the user fills this in
e6 field "From the message" only the user fills this in
e7 field "Day" empty, read only
e8 box "Remind me" not ticked
e9 box "News" ticked, disabled
e10 button "Morning"
e11 button "Evening"
e12 choice "Doctor" empty: Dr Rao | Dr Iyer
e13 choice "City" empty: Pune | Chennai
e14 button "Visit 20 Dr Rao"
e15 button "Cancel"
(there may be more further down: scroll to see it)''');
  }, semanticsEnabled: false);

  testWidgets('★ the agent’s actions go the way a user’s do: through the app’s own code', (t) async {
    t.view.physicalSize = const Size(1200, 3600);
    addTearDown(t.view.reset);
    final log = <String>[];
    await t.pumpWidget(app(call, Form1(log: log.add)));
    await t.on(call);
    expect(
      await t.act(call, {
        'do': 'fill',
        'fields': [
          {'id': 'e2', 'text': 'Asha Rao'},
          {'id': 'e3', 'text': '98-76'},
          {'id': 'e4', 'text': 'x'},
          {'id': 'e8', 'text': 'yes'},
          {'id': 'e9', 'text': 'no'},
          {'id': 'e7', 'text': 'x'},
        ],
      }),
      'NO: "Full name" is filled in. "Mobile number" now says \'9876\'. "Secret" is private: ask the user to fill it in themself, and do not ask them to say it. "Remind me" is ticked. "News" is disabled now. Something else may have to be done first. "Day" cannot be written in. It may open something when it is pressed.',
    );
    expect(log, ['name Asha Rao', 'phone 9876']);
    expect(find.byKey(const ValueKey('telenow-ring')), findsOneWidget);
    expect(call.lines, containsAll(['e2 field "Full name" filled', 'e8 box "Remind me" ticked']));
    expect(await t.act(call, {'do': 'select', 'id': 'e12', 'option': 'dr iyer'}), '"Doctor" is now \'Dr Iyer\'.');
    expect(await t.act(call, {'do': 'select', 'id': 'e13', 'option': 'Pune'}), '"City" is now \'Pune\'.');
    expect(await t.act(call, {'do': 'click', 'id': 'e11'}), '"Evening" was pressed.');
    expect(call.lines, containsAll(['e11 button "Evening" chosen', 'e12 choice "Doctor" filled: Dr Rao | Dr Iyer', 'e13 choice "City" filled: Pune | Chennai']));
    for (final id in ['e7', 'e14', 'e15', 'e1']) {
      await t.act(call, {'do': 'click', 'id': id});
    }
    expect(log.sublist(2), ['calendar', 'visit', 'cancel', 'menu']);
    expect(await t.act(call, {'do': 'scroll', 'to': 'bottom'}), 'Scrolled to the bottom.');
    expect(await t.act(call, {'do': 'click', 'id': t.named(call, '"Book"')}), '"Book" was pressed.');
    expect(log.last, 'book');
    expect(call.lists.join(), isNot(anyOf(contains('Asha'), contains('9,000'), contains('Only words'))));
    await t.pump(const Duration(seconds: 9));
    expect(find.byKey(const ValueKey('telenow-ring')), findsNothing);
  });

  testWidgets('★ a field that refuses a text keeps what the user typed there, and that is not told', (t) async {
    final call = FakeCall();
    final own = TextEditingController(text: 'my own words');
    final letters = TextInputFormatter.withFunction((old, now) => now.text.contains(RegExp(r'[0-9]')) ? old : now);
    await t.pumpWidget(app(call, Scaffold(body: TextField(controller: own, inputFormatters: [letters], decoration: const InputDecoration(labelText: 'Code')))));
    await t.on(call);
    final said = await t.act(call, {'do': 'fill', 'fields': [{'id': t.named(call, 'Code'), 'text': '12'}]});
    expect(said, 'NO: "Code" did not take that. It may need another format.');
    expect(own.text, 'my own words');
    await t.pump(const Duration(seconds: 9));
  });

  testWidgets('★ the ring sits around its part, also while that is scrolled', (t) async {
    await t.pumpWidget(app(call, const Form1()));
    await t.on(call);
    await t.act(call, {'do': 'show', 'id': t.named(call, '"Full name"')});
    Rect ring() => t.getRect(find.byKey(const ValueKey('telenow-ring'))).deflate(6);
    await t.pump(const Duration(seconds: 1));
    final field = find.widgetWithText(TextField, 'Full name');
    expect(ring(), t.getRect(field));
    await t.drag(find.byType(ListView), const Offset(0, -30));
    await t.pump();
    await t.pump();
    expect(ring(), t.getRect(field));
    await t.pump(const Duration(seconds: 9));
  });

  testWidgets('★ a dialog is all the agent sees while it is open; the screen keeps its name', (t) async {
    final log = <String>[];
    await t.pumpWidget(app(
      call,
      Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('My bookings')),
          body: Center(
            child: ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(title: const Text('Cancel this visit?'), content: const TextField(decoration: InputDecoration(labelText: 'Why')), actions: [TextButton(onPressed: () => log.add('yes'), child: const Text('Yes'))]),
              ),
              child: const Text('Cancel'),
            ),
          ),
        ),
      ),
    ));
    await t.on(call);
    await t.act(call, {'do': 'click', 'id': 'e1'});
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(call.lines, ['Screen: My bookings', isNot(contains('"Cancel"')), contains('field "Why"'), contains('button "Yes"')]);
    await t.act(call, {'do': 'fill', 'fields': [{'id': t.named(call, '"Why"'), 'text': 'ill'}]});
    await t.act(call, {'do': 'click', 'id': t.named(call, '"Yes"')});
    expect(log, ['yes']);
    expect(find.text('ill'), findsOneWidget);
    await t.pump(const Duration(seconds: 9));
  });

  testWidgets('★ it opens a screen by its name; a covered page and a closed tab are not read', (t) async {
    final navigator = GlobalKey<NavigatorState>();
    Widget page(String title, String button) => Scaffold(appBar: AppBar(title: Text(title)), body: TextButton(onPressed: () {}, child: Text(button)));
    await t.pumpWidget(app(
      call,
      Scaffold(
        body: IndexedStack(index: 1, children: [
          AgentScreen(name: 'Home', child: TextButton(onPressed: () {}, child: const Text('First'))),
          AgentScreen(name: 'Offers', child: TextButton(onPressed: () {}, child: const Text('Second'))),
        ]),
      ),
      navigator: navigator,
      routes: {'/visits': (_) => page('My bookings', 'Cancel visit 20'), '/login': (_) => page('Log in', 'Go')},
      screens: const [AppScreen('Offers'), AppScreen('My bookings', about: 'your visits'), AppScreen('Account', login: true)],
      open: (name) => navigator.currentState!.pushNamed(name == 'My bookings' ? '/visits' : '/login'),
    ));
    await t.on(call);
    expect(call.lists.single, 'Screen: Offers\ne1 button "Second"\nOther screens:\n- "My bookings": your visits\n- "Account" (only after logging in)');
    expect(await t.act(call, {'do': 'open', 'page': 'My bookings'}), '"My bookings" is open.');
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 400));
    expect(call.lists.last, allOf(startsWith('Screen: My bookings\n'), contains('"Cancel visit 20"'), isNot(contains('Second'))));
    expect(await t.act(call, {'do': 'open', 'page': 'Account'}), 'The app has opened "Log in" instead.');
  });

  testWidgets('★ the user is told, and Stop holds; what is under the app is not covered', (t) async {
    late AgentHelpNow now;
    await t.pumpWidget(app(call, Scaffold(body: Builder(builder: (context) {
      now = AgentHelp.of(context);
      return Align(alignment: Alignment.bottomLeft, child: TextButton(onPressed: () {}, child: const Text('Lowest')));
    }))));
    expect(find.text('Stop'), findsNothing);
    await t.on(call);
    expect(now.state, HelpState.on);
    expect(call.lists.last, isNot(contains('Stop')), reason: 'our own line is not the app’s');
    expect(t.getRect(find.text('Lowest')).bottom, lessThan(t.getRect(find.text('Stop')).top));
    await t.tap(find.text('Stop'));
    await t.pump();
    expect(call.sent.last, {'event': 'page_off'});
    expect(find.text('Help on the screen is off.'), findsOneWidget);
    final before = call.sent.length;
    call.help!.listens();
    call.help!.hear({'event': 'page_may', 'may': all});
    await t.pump(const Duration(seconds: 2));
    expect(call.sent.sublist(before), [{'event': 'page_off'}]);
    expect(await t.act(call, {'do': 'click', 'id': 'e1'}), 'NO: The user has turned help on the screen off.');
    await t.pumpWidget(app(null, const SizedBox()));
    expect(find.text('Help on the screen is off.'), findsNothing);
  });

  testWidgets('★ over the keyboard: the note stays in reach, and a field behind it comes up', (t) async {
    t.view.physicalSize = const Size(1200, 2400);
    addTearDown(t.view.reset);
    await t.pumpWidget(app(call, Scaffold(body: ListView(children: [for (var i = 0; i < 12; i++) TextField(decoration: InputDecoration(labelText: 'Field $i'))]))));
    await t.on(call);
    t.view.viewInsets = const FakeViewPadding(bottom: 900);
    await t.pump();
    expect(t.getRect(find.text('Stop')).bottom, lessThan(500));
    await t.act(call, {'do': 'show', 'id': t.named(call, '"Field 9"')});
    await t.pump(const Duration(milliseconds: 500));
    expect(t.getRect(find.widgetWithText(TextField, 'Field 9')).bottom, lessThan(t.getRect(find.text('Stop')).top));
    await t.pump(const Duration(seconds: 9));
  });

  testWidgets('★ a long list: the rows that are drawn, and it scrolls to the others; a chat that counts from below too', (t) async {
    await t.pumpWidget(app(call, Scaffold(body: ListView.builder(itemCount: 200, itemBuilder: (_, i) => ListTile(title: Text('Visit $i'), onTap: () {})))));
    await t.on(call);
    expect(call.lists.last, allOf(contains('"Visit 0"'), isNot(contains('"Visit 60"')), contains('further down')));
    await t.act(call, {'do': 'scroll', 'to': 'down'});
    expect(call.lists.last, contains('"Visit 15"'));
    await t.act(call, {'do': 'scroll', 'to': 'bottom'});
    expect(call.lists.last, allOf(contains('"Visit 199"'), isNot(contains('further down'))));
    await t.pumpWidget(app(call, Scaffold(body: ListView.builder(key: const ValueKey(2), reverse: true, itemCount: 200, itemBuilder: (_, i) => ListTile(title: Text('Word $i'), onTap: () {})))));
    await t.pump(const Duration(milliseconds: 400));
    expect(await t.act(call, {'do': 'scroll', 'to': 'down'}), 'Already at the bottom.');
    expect(await t.act(call, {'do': 'scroll', 'to': 'up'}), 'Scrolled up.');
    expect(call.lines.length, greaterThan(5));
  });

  testWidgets('★ Cupertino: the same', (t) async {
    final log = <String>[];
    var on = false;
    await t.pumpWidget(CupertinoApp(
      builder: (context, child) => AgentHelp(call: call, child: child!),
      home: CupertinoPageScaffold(
        navigationBar: const CupertinoNavigationBar(middle: Text('Profile')),
        child: SafeArea(
          child: StatefulBuilder(
            builder: (context, set) => Column(children: [
              CupertinoTextField(placeholder: 'Nickname', onChanged: (text) => log.add(text)),
              const CupertinoTextField(placeholder: 'Passcode'),
              Semantics(label: 'Quiet', child: CupertinoSwitch(value: on, onChanged: (now) => set(() => on = now))),
              CupertinoButton(onPressed: () => log.add('saved'), child: const Text('Save')),
            ]),
          ),
        ),
      ),
    ));
    await t.on(call);
    expect(call.lines.first, 'Screen: Profile');
    expect(call.lines, containsAll([endsWith('field "Nickname" empty'), endsWith('field "Passcode" only the user fills this in'), endsWith('box "Quiet" not ticked'), endsWith('button "Save"')]));
    await t.act(call, {'do': 'fill', 'fields': [{'id': t.named(call, 'Nickname'), 'text': 'Ash'}, {'id': t.named(call, 'Quiet'), 'text': 'on'}]});
    expect(call.lines, containsAll([endsWith('field "Nickname" filled'), endsWith('box "Quiet" ticked')]));
    await t.act(call, {'do': 'click', 'id': t.named(call, 'Save')});
    expect(log, ['Ash', 'saved']);
    await t.pump(const Duration(seconds: 9));
  });

  testWidgets('without a call, and when it is over, the app is as it was', (t) async {
    await t.pumpWidget(app(null, const Form1()));
    expect(t.binding.pipelineOwner.semanticsOwner, isNull);
    await t.enterText(find.byType(TextField).first, 'Mine');
    await t.pumpWidget(app(call, const Form1()));
    expect(find.text('Mine'), findsOneWidget);
    await t.on(call);
    expect(find.text('Mine'), findsOneWidget);
    call.help!.ended();
    await t.pump();
    expect(find.text('Stop'), findsNothing);
    expect(find.text('Mine'), findsOneWidget);
    expect(t.binding.pipelineOwner.semanticsOwner, isNull);
  }, semanticsEnabled: false);
}
