/// A small clinic app, to try the help on the screen on a real phone: a home screen, a form with a list to choose from and a
/// window that asks before it books, bookings behind a login. Your agent sees each of them and helps there.
///
/// The screens are ordinary Flutter. Of ours are only `AgentHelp` around the app, and `AgentChoice` and `AgentPrivate`,
/// once each. How to run it: README.md beside this folder.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:telenow/help.dart';
import 'package:telenow/telenow.dart';

/// Where `start-call.mjs` runs. From an iPhone: the address of your computer in your Wi-Fi, for example http://192.168.1.20:4000
const backend = String.fromEnvironment('BACKEND', defaultValue: 'http://localhost:4000');

const doctors = ['Dr Rao', 'Dr Iyer', 'Dr Khan'];

void main() => runApp(const Clinic());

class Clinic extends StatefulWidget {
  const Clinic({super.key});
  @override
  State<Clinic> createState() => _ClinicState();
}

class _ClinicState extends State<Clinic> {
  static const tabs = ['Home', 'Book a visit', 'My bookings'];
  String at = tabs.first;
  bool loggedIn = false;
  String booked = '';
  Telenow? call;
  String state = '';

  @override
  void dispose() {
    call?.stop();
    super.dispose();
  }

  void go(String name) => setState(() => at = name);

  Future<void> talk() async {
    try {
      final request = await HttpClient().postUrl(Uri.parse(backend));
      final session = jsonDecode(await utf8.decodeStream(await request.close())) as Map<String, dynamic>;
      final next = Telenow(TelenowCallOptions(sessionId: session['sessionId'] as String, websocketUrl: session['websocketUrl'] as String));
      next.state.listen((now) {
        if (!mounted) return;
        setState(() {
          state = now.name;
          if (now == CallState.ended || now == CallState.error) call = null;
        });
      });
      setState(() => call = next);
      await next.start();
    } catch (error) {
      if (mounted) setState(() => state = '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    // What the user sees may be another screen than the one they asked for.
    final shown = at == 'My bookings' && !loggedIn ? 'Log in' : at;
    return MaterialApp(
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0F766E)),
      builder: (context, app) => AgentHelp(
        call: call,
        open: go,
        color: const Color(0xFFE11D48),
        screens: [
          const AppScreen('Home'),
          const AppScreen('Book a visit', about: 'choose a doctor and a time'),
          AppScreen('My bookings', about: 'your visits, and how to cancel one', login: !loggedIn),
        ],
        child: app!,
      ),
      home: Scaffold(
        // The agent takes the name of a screen from here.
        appBar: AppBar(title: Text(shown)),
        body: switch (shown) {
          'Book a visit' => Book(onBooked: (doctor) {
              booked = doctor;
              go('My bookings');
            }),
          'My bookings' => Bookings(booked: booked),
          'Log in' => Login(onLogin: () => setState(() => loggedIn = true)),
          _ => Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Lotus Clinic', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 16),
                FilledButton(onPressed: call == null ? talk : () => call?.stop(), child: Text(call == null ? 'Talk to us' : 'End the call')),
                const SizedBox(height: 16),
                Text(state),
              ]),
            ),
        },
        bottomNavigationBar: NavigationBar(
          selectedIndex: tabs.indexOf(at),
          onDestinationSelected: (i) => go(tabs[i]),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.edit_calendar), label: 'Book a visit'),
            NavigationDestination(icon: Icon(Icons.list), label: 'My bookings'),
          ],
        ),
      ),
    );
  }
}

class Book extends StatefulWidget {
  final void Function(String doctor) onBooked;
  const Book({super.key, required this.onBooked});
  @override
  State<Book> createState() => _BookState();
}

class _BookState extends State<Book> {
  final form = GlobalKey<FormState>();
  String doctor = '';
  bool remind = false;

  Future<void> book() async {
    if (!form.currentState!.validate()) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(doctor.isEmpty ? 'Book a visit?' : 'Book with $doctor?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, book it')),
        ],
      ),
    );
    if (sure == true) widget.onBooked(doctor);
  }

  @override
  Widget build(BuildContext context) => Form(
        key: form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            TextFormField(
              decoration: const InputDecoration(labelText: 'Full name'),
              validator: (text) => text!.isEmpty ? 'Please fill in your name.' : null,
            ),
            // The app writes a number in its own way, and the agent hears how.
            TextFormField(
              decoration: const InputDecoration(labelText: 'Phone'),
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                TextInputFormatter.withFunction((_, now) {
                  final text = now.text.replaceFirstMapped(RegExp(r'^(\d{5})(\d+)$'), (found) => '${found[1]} ${found[2]}');
                  return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                }),
              ],
            ),
            TextFormField(decoration: const InputDecoration(labelText: 'Anything we should know?')),
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'City'),
              items: [for (final one in ['Pune', 'Mumbai', 'Delhi']) DropdownMenuItem(value: one, child: Text(one))],
              onChanged: (_) {},
            ),
            // A choice of your own making. The agent does not see from the outside that these belong together.
            AgentChoice(
              label: 'Doctor',
              options: doctors,
              value: doctor,
              onChoose: (one) => setState(() => doctor = one),
              child: Wrap(spacing: 8, children: [
                for (final one in doctors)
                  GestureDetector(
                    onTap: () => setState(() => doctor = one),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(border: Border.all(width: one == doctor ? 2 : 1, color: one == doctor ? const Color(0xFF0F766E) : const Color(0xFFCCCCCC))),
                      child: Text(one),
                    ),
                  ),
              ]),
            ),
            SwitchListTile(title: const Text('Remind me by SMS'), value: remind, onChanged: (now) => setState(() => remind = now)),
            // The agent points at it, and only the user fills it in.
            TextFormField(decoration: const InputDecoration(labelText: 'Card number'), keyboardType: TextInputType.number),
            Container(height: 900, padding: const EdgeInsets.all(10), color: const Color(0xFFF8FAFC), child: const Text('How we work. This part is long, so that the button below is out of sight.')),
            FilledButton(onPressed: book, child: const Text('Book')),
          ]),
        ),
      );
}

class Login extends StatelessWidget {
  final VoidCallback onLogin;
  const Login({super.key, required this.onLogin});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
          const TextField(decoration: InputDecoration(labelText: 'Email'), keyboardType: TextInputType.emailAddress),
          const TextField(decoration: InputDecoration(labelText: 'Password'), obscureText: true),
          FilledButton(onPressed: onLogin, child: const Text('Log in')),
        ]),
      );
}

class Bookings extends StatefulWidget {
  final String booked;
  const Bookings({super.key, required this.booked});
  @override
  State<Bookings> createState() => _BookingsState();
}

class _BookingsState extends State<Bookings> {
  final visits = [for (var i = 1; i <= 60; i++) 'Visit $i'];
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // The agent does not know that this is here.
        AgentPrivate(child: TextButton(onPressed: () {}, child: const Text('Blood group: B+'))),
        if (widget.booked.isNotEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Semantics(liveRegion: true, child: Text('Booked with ${widget.booked}'))),
        Expanded(
          child: ListView.builder(
            itemCount: visits.length,
            itemBuilder: (context, i) => ListTile(
              title: Text(visits[i]),
              trailing: IconButton(icon: const Icon(Icons.close), tooltip: 'Cancel ${visits[i]}', onPressed: () => setState(() => visits.removeAt(i))),
            ),
          ),
        ),
      ]);
}
