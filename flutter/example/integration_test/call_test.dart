/// A call with sound on a phone or a simulator: the app and the package are the real ones, and a stand-in plays the server.
/// It answers on the port where `start-call.mjs` would.
///
///     flutter test integration_test -d <device>
///
/// The phone asks for the microphone: say yes. For a simulator: `xcrun simctl privacy booted grant microphone com.example.clinic`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clinic/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

class Agent {
  final HttpServer _server;
  final heard = <Map<String, dynamic>>[];
  WebSocket? line;
  int calls = 0, _n = 0;

  Agent._(this._server) {
    _server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final line = this.line = await WebSocketTransformer.upgrade(request);
        line.listen((text) => heard.add(jsonDecode(text as String) as Map<String, dynamic>));
        return;
      }
      heard.clear();
      calls++;
      request.response.write(jsonEncode({'sessionId': 's$calls', 'websocketUrl': 'ws://localhost:4000/'}));
      await request.response.close();
    });
  }
  static Future<Agent> begin() async => Agent._(await HttpServer.bind(InternetAddress.loopbackIPv4, 4000));

  void says(Map<String, Object?> message) => line!.add(jsonEncode(message));
  Iterable<Map<String, dynamic>> all(String event) => heard.where((one) => one['event'] == event);
  String get page => all('page').lastOrNull?['page'] as String? ?? '';
  String named(String words) => page.split('\n').firstWhere((line) => line.contains(words)).split(' ').first;

  /// A tone of one second, in pieces, as the voice comes from the server.
  void speaks() {
    for (var piece = 0; piece < 50; piece++) {
      final samples = Int16List.fromList([for (var i = 0; i < 480; i++) (8000 * math.sin(2 * math.pi * 440 * (piece * 480 + i) / 24000)).round()]);
      says({'event': 'media', 'format': 'pcm16', 'sampleRate': 24000, 'data': base64Encode(samples.buffer.asUint8List())});
    }
  }
}

// The result goes to the plain output as well: a simulator's log, where Flutter prints, loses lines when the Mac is busy.
void main() => runZoned(_tests, zoneSpecification: ZoneSpecification(print: (_, parent, zone, line) {
      stdout.writeln(line);
      parent.print(zone, line);
    }));

void _tests() {
  final flutter = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // On a simulator Flutter describes the screen from its first picture on, and the test must not take that for a rest of ours.
  setUpAll(() async {
    for (var i = 0; Platform.isIOS && i < 50 && !flutter.platformDispatcher.semanticsEnabled; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });

  testWidgets('two calls with sound, and the help on the screen', (t) async {
    final agent = await Agent.begin();
    Future<void> until(String what, bool Function() ok) async {
      for (var i = 0; i < 300 && !ok(); i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(ok(), isTrue, reason: 'never: $what\n${agent.heard.lastOrNull}\n${agent.page}\n${t.allWidgets.whereType<Text>().map((one) => one.data).join(' | ')}');
    }

    Future<String> asks(Map<String, Object?> action) async {
      final n = ++agent._n;
      agent.says({'event': 'page_act', 'n': n, 'action': action});
      Map<String, dynamic>? outcome() => agent.all('page_outcome').where((one) => one['n'] == n).firstOrNull;
      await until('an answer to $action', () => outcome() != null);
      return outcome()!['message'] as String;
    }

    await t.pumpWidget(const Clinic());
    debugPrint('the app is there');
    final described = flutter.debugOutstandingSemanticsHandles;
    for (var call = 1; call <= 2; call++) {
      await until('the button', () => t.any(find.text('Talk to us')));
      await t.tap(find.text('Talk to us'));
      await until('the start', () => agent.calls == call && agent.all('start').isNotEmpty);
      debugPrint('call $call begins');
      agent.says({'event': 'connected'});
      await until('what the app can do', () => agent.all('page_can').isNotEmpty);
      agent.says({'event': 'page_may', 'may': ['show', 'scroll', 'fill', 'select', 'click', 'open']});
      await until('the screen', () => agent.page.startsWith('Screen: Home'));

      // The voice, an interruption, and the voice again: a wrong format of it would stop the whole app.
      agent.speaks();
      await t.pump(const Duration(milliseconds: 500));
      agent.says({'event': 'clear'});
      agent.speaks();
      await t.pump(const Duration(milliseconds: 1200));
      debugPrint('call $call: ${agent.all('media').length} pieces from the microphone');
      expect(agent.all('media'), isNotEmpty, reason: 'the microphone');

      expect(await asks({'do': 'open', 'page': 'Book a visit'}), '"Book a visit" is open.');
      await until('the form', () => agent.page.contains('"Full name"'));
      expect(await asks({'do': 'fill', 'fields': [{'id': agent.named('"Full name"'), 'text': 'Asha Rao'}]}), '"Full name" is filled in.');
      await t.pump(const Duration(seconds: 1));
      expect(await asks({'do': 'open', 'page': 'Home'}), '"Home" is open.');

      if (call == 1) {
        agent.says({'event': 'session_end'});
      } else {
        await t.tap(find.text('End the call'));
        await until('the stop', () => agent.all('stop').isNotEmpty);
      }
      await until('the end', () => t.any(find.text('ended')));
      expect(flutter.debugOutstandingSemanticsHandles, described, reason: 'the help has let go of the screen');
      final heard = agent.all('media').length;
      await t.pump(const Duration(milliseconds: 500));
      expect(agent.all('media').length, heard, reason: 'the microphone is off after the call');
    }
  });
}
