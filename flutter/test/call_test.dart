import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telenow/telenow.dart';

/// A server on this computer, and what the app says to it.
class Server {
  final HttpServer _http;
  final lines = <List<Map<String, dynamic>>>[];
  final sockets = <WebSocket>[];
  Map<String, dynamic>? asked;
  bool webrtc = false;
  Server(this._http) {
    _http.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        final heard = <Map<String, dynamic>>[];
        lines.add(heard);
        sockets.add(socket);
        socket.listen((text) {
          final message = jsonDecode(text as String) as Map<String, dynamic>;
          heard.add(message);
          if (message['event'] == 'start') socket.add(jsonEncode({'event': 'connected', 'resumed': message['resume'] == true}));
        });
      } else {
        asked = {'path': request.uri.path, ...jsonDecode(await utf8.decodeStream(request)) as Map};
        request.response
          ..write(jsonEncode({'success': true, 'data': {'sessionId': 's1', if (!webrtc) 'websocketUrl': url}}))
          ..close();
      }
    });
  }
  static Future<Server> start() async => Server(await HttpServer.bind('localhost', 0));
  String get url => 'ws://localhost:${_http.port}/ws';
  String get base => 'http://localhost:${_http.port}';
}

class FakeHelp implements CallHelp {
  final heard = <String>[];
  @override
  void ended() => heard.add('ended');
  @override
  void hear(Map<String, dynamic> message) => heard.add('${message['event']}');
  @override
  void listens() => heard.add('listens');
}

Future<void> until(bool Function() done) async {
  for (var i = 0; !done(); i++) {
    if (i > 300) throw StateError('never');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final sound = <String>[];
  late Server server;
  late List<CallState> states;
  setUp(() async {
    HttpOverrides.global = null;
    server = await Server.start();
    sound.clear();
    states = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ai.telenow.sdk/audio'), (call) async {
      sound.add(call.method);
      return null;
    });
    binding.defaultBinaryMessenger.setMockStreamHandler(const EventChannel('ai.telenow.sdk/mic'), MockStreamHandler.inline(onListen: (_, __) {}));
  });
  Future<Telenow> call([TelenowCallOptions? options]) async {
    final call = Telenow(options ?? TelenowCallOptions(sessionId: 's1', websocketUrl: server.url));
    call.state.listen(states.add);
    await call.start();
    await until(() => states.contains(CallState.live));
    return call;
  }

  test('★ a lost line does not end the call: the app says that it comes back, and then that it is back', () async {
    final it = await call();
    final help = FakeHelp();
    it.attachHelp(help);
    expect(server.lines.single.first, {'event': 'start', 'sessionId': 's1', 'reconnectable': true});
    await server.sockets.single.close();
    await until(() => server.lines.length == 2 && server.lines.last.isNotEmpty && help.heard.length == 2);
    expect(server.lines.last.first, {'event': 'start', 'sessionId': 's1', 'reconnectable': true, 'resume': true});
    expect(help.heard, ['listens', 'listens']);
    server.sockets.last.add('{"event":"page_may","may":["show"]}');
    await until(() => help.heard.length == 3);
    it.sendHelp({'event': 'page_off'});
    await it.stop();
    await until(() => server.lines.last.length == 3);
    expect(server.lines.last.map((one) => one['event']), ['start', 'page_off', 'stop'], reason: 'a hang-up is no lost line: the server does not wait');
    expect(help.heard.last, 'ended');
    expect(states, [CallState.connecting, CallState.live, CallState.reconnecting, CallState.live, CallState.ended]);
    expect(sound, ['startPlayback', 'startCapture', 'stop']);
    await it.start();
    await until(() => server.lines.length == 3 && server.lines.last.isNotEmpty);
    expect(server.lines.last.first['resume'], null, reason: 'the next call begins anew');
    server.sockets.last.add('{"event":"connected"}');
    await until(() => help.heard.last == 'listens');
    server.sockets.last.add('{"event":"session_end"}');
    await until(() => states.last == CallState.ended);
  });

  test('★ a call the SDK starts says that the app has the help, and which app it is, never on a public link', () async {
    const app = {'platform': 'ios', 'id': 'com.lotusclinic.app', 'name': 'Lotus Clinic', 'version': '2.4.0'};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ai.telenow.sdk/audio'), (call) async => call.method == 'thisApp' ? app : null);
    final own = await call(TelenowCallOptions(baseUrl: server.base, token: 't', appHelp: true));
    expect([server.asked!['path'], server.asked!['appHelp'], server.asked!['app']], ['/api/sessions/init-web-call', true, app]);
    await own.stop();
    states.clear();
    final public = await call(TelenowCallOptions(baseUrl: server.base, publicSlug: 'clinic', appHelp: true));
    expect([server.asked!['path'], server.asked!.containsKey('appHelp'), server.asked!.containsKey('app')], ['/api/public/widget/clinic/session', false, false]);
    await public.stop();
  });

  test('★ a phone that does not say which app it is has its call all the same', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ai.telenow.sdk/audio'), (call) async {
      if (call.method == 'thisApp') throw MissingPluginException();
      return null;
    });
    final own = await call(TelenowCallOptions(baseUrl: server.base, token: 't', appHelp: true));
    expect([server.asked!['appHelp'], server.asked!.containsKey('app')], [true, false]);
    await own.stop();
  });

  test('no microphone: the app hears it, and nothing is left on', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ai.telenow.sdk/audio'), (call) async {
      sound.add(call.method);
      if (call.method == 'startCapture') throw PlatformException(code: 'microphone');
      return null;
    });
    final it = Telenow(TelenowCallOptions(sessionId: 's1', websocketUrl: server.url));
    it.state.listen(states.add);
    await expectLater(it.start(), throwsA(isA<PlatformException>()));
    await until(() => states.length == 2);
    expect([states.last, sound.last, server.lines.length], [CallState.error, 'stop', 0]);
  });

  test('an agent on WebRTC: the app reads what to change', () async {
    server.webrtc = true;
    final it = Telenow(TelenowCallOptions(baseUrl: server.base, token: 't'));
    await expectLater(it.start(), throwsA(isA<StateError>().having((e) => e.message, 'message', contains('Set it to WebSocket'))));
  });

  test('★ a hang-up while the user is still asked for the microphone: it does not stay on', () async {
    final yes = Completer<void>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ai.telenow.sdk/audio'), (call) async {
      sound.add(call.method);
      if (call.method == 'startCapture') await yes.future;
      return null;
    });
    final it = Telenow(TelenowCallOptions(sessionId: 's1', websocketUrl: server.url));
    final started = it.start();
    await until(() => sound.contains('startCapture'));
    await it.stop();
    sound.clear();
    yes.complete();
    await started;
    expect([sound, server.lines.length], [['stop'], 0]);
  });
}
