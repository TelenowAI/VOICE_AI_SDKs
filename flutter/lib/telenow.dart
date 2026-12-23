// Telenow Voice SDK for Flutter, with auto-reconnect.
//
// Control plane (session init, WebSocket, transcripts, jitter, reconnect) is pure
// Dart. Audio I/O goes through a platform plugin over MethodChannel/EventChannel
// (`ai.telenow.sdk/*`): `android/` and `ios/`.
//
// Help on the user's screen during a call is a part of its own: `package:telenow/help.dart`.
library telenow;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'src/dsp.dart';
export 'src/dsp.dart';

enum CallState { idle, connecting, live, reconnecting, ended, error }

/// Help on the user's screen during a call: `AgentHelp(call: …)` of `package:telenow/help.dart`. It is a part of its own,
/// so an app that does not use it carries none of it.
abstract interface class CallHelp {
  /// The server listens now, or again after the line was lost.
  void listens();

  /// `page_may` or `page_act`.
  void hear(Map<String, dynamic> message);
  void ended();
}

class TelenowCallOptions {
  final String? token;
  final String? publicSlug;
  final String baseUrl;
  final Map<String, String>? variables;

  /// 'mulaw' (8 kHz, works with the current server) or 'pcm16' (16 kHz HD).
  final String uplinkEncoding;

  /// Pre-initialized session (your backend called init-web-call with an org
  /// API key). When both are set the SDK skips session init — no token or
  /// publicSlug needed on the device.
  final String? sessionId;
  final String? websocketUrl;

  /// The app has an `AgentHelp` (`package:telenow/help.dart`), and the agent may help on its screens: as far as its owner
  /// allows it, in the agent's Publish settings under "Help in your mobile app". For a call this SDK starts with a
  /// [token]; when your backend starts it, it says so there (`appHelp: true`, and `app` with [Telenow.thisApp]). Never on
  /// a public link ([publicSlug]).
  final bool appHelp;

  const TelenowCallOptions({
    this.token,
    this.publicSlug,
    this.baseUrl = 'https://api.telenow.ai',
    this.variables,
    this.uplinkEncoding = 'mulaw',
    this.sessionId,
    this.websocketUrl,
    this.appHelp = false,
  });
}

class _Reconnector {
  int attempt = 0;
  static const maxAttempts = 6;
  static const baseMs = 500.0;
  static const maxMs = 10000.0;
  static const jitter = 0.3;

  void reset() => attempt = 0;

  double? next(double rand) {
    if (attempt >= maxAttempts) return null;
    final exp = math.min(maxMs, baseMs * math.pow(2, attempt));
    final factor = 1 - jitter + rand * 2 * jitter;
    attempt++;
    return exp * factor;
  }
}

/// What `AgentHelp` needs of a call: a [Telenow].
abstract interface class HelpedCall {
  void Function() attachHelp(CallHelp help);
  void sendHelp(Map<String, Object?> message);
}

class Telenow implements HelpedCall {
  static const _audio = MethodChannel('ai.telenow.sdk/audio');
  static const _mic = EventChannel('ai.telenow.sdk/mic');

  final TelenowCallOptions options;
  final _state = StreamController<CallState>.broadcast();
  final _transcript = StreamController<Map<String, String>>.broadcast();
  final _jitter = AdaptiveJitterBuffer();
  final _recon = _Reconnector();
  final _rng = math.Random();
  double _clock = 0;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _micSub;
  bool _stopped = false;
  bool _liveAnnounced = false;
  String _sessionId = '';
  String _wsUrl = '';

  /// This call has had a line before: the next one takes the same call up again.
  bool _begun = false;

  /// The server hears what is said to it.
  bool _heard = false;
  CallHelp? _help;

  Telenow(this.options);

  Stream<CallState> get state => _state.stream;
  Stream<Map<String, String>> get transcript => _transcript.stream;

  /// Throws when the call cannot begin: no session, no microphone (`PlatformException` with the code `microphone`).
  Future<void> start() async {
    _stopped = false;
    _begun = false;
    _recon.reset();
    _state.add(CallState.connecting);
    try {
      final info = await _initSession();
      _sessionId = info.$1;
      _wsUrl = info.$2;
      await _audio.invokeMethod('startPlayback', {'rate': 24000});
      await _audio.invokeMethod('startCapture', {'rate': options.uplinkEncoding == 'pcm16' ? 16000 : 8000});
    } catch (_) {
      _audio.invokeMethod('stop').ignore();
      if (!_stopped) _state.add(CallState.error);
      _stopped = true;
      rethrow;
    }
    // The user may have hung up while they were asked for the microphone: it must not stay on.
    if (_stopped) return _audio.invokeMethod('stop');
    _micSub = _mic.receiveBroadcastStream().listen((frame) {
      final bytes = frame as Uint8List;
      final shorts = Dsp.le16ToShorts(bytes);
      final out = options.uplinkEncoding == 'pcm16'
          ? Dsp.shortsToLe16(shorts)
          : Uint8List.fromList([for (final s in shorts) Dsp.linear16ToMulawByte(s)]);
      _ws?.add(jsonEncode({'event': 'media', 'data': base64Encode(out)}));
    });
    await _openSocket();
  }

  Future<void> setMuted(bool muted) => _audio.invokeMethod('setMuted', muted);

  /// Which app this is, as its owner sees it among the agent's connected apps: for `app` when your own backend starts the
  /// call. One that this package starts with `appHelp` says it by itself. Null where the phone does not say it: nothing
  /// but the list of connected apps needs it.
  static Future<Map<String, Object?>?> thisApp() async {
    try {
      return await _audio.invokeMapMethod<String, Object?>('thisApp');
    } catch (_) {
      return null;
    }
  }

  Future<void> sendText(String text) async {
    _ws?.add(jsonEncode({'event': 'text', 'text': text, 'chat': true}));
  }

  /// For `AgentHelp`. Gives back what takes it off again.
  @override
  void Function() attachHelp(CallHelp help) {
    _help?.ended();
    _help = help;
    if (_heard) help.listens();
    return () {
      if (_help == help) _help = null;
      help.ended();
    };
  }

  /// For `AgentHelp`: about the screen, to the server. What cannot be sent now is lost.
  @override
  void sendHelp(Map<String, Object?> message) {
    if (_heard) _ws?.add(jsonEncode(message));
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _heard = false;
    _help?.ended();
    // Without it the server would take this for a lost line, and wait for us.
    _ws?.add('{"event":"stop"}');
    await _micSub?.cancel();
    await _ws?.close();
    await _audio.invokeMethod('stop');
    _state.add(CallState.ended);
  }

  Future<(String, String)> _initSession() async {
    final preSession = options.sessionId;
    final preWsUrl = options.websocketUrl;
    if (preSession != null && preWsUrl != null) return (preSession, preWsUrl);
    final base = options.baseUrl.endsWith('/')
        ? options.baseUrl.substring(0, options.baseUrl.length - 1)
        : options.baseUrl;
    final appHelp = options.appHelp && options.publicSlug == null;
    final app = appHelp ? await thisApp() : null;
    final client = HttpClient();
    final uri = options.publicSlug != null
        ? Uri.parse('$base/api/public/widget/${options.publicSlug}/session')
        : Uri.parse('$base/api/sessions/init-web-call');
    final req = await client.postUrl(uri);
    req.headers.set('content-type', 'application/json');
    if (options.publicSlug == null && options.token != null) {
      req.headers.set('authorization', 'Bearer ${options.token}');
    }
    req.add(utf8.encode(jsonEncode({
      'variables': options.variables ?? {},
      if (appHelp) 'appHelp': true,
      if (app != null) 'app': app,
    })));
    final resp = await req.close();
    final body = await resp.transform(utf8.decoder).join();
    final env = jsonDecode(body) as Map;
    final data = env['data'];
    if (env['success'] != true || data is! Map) {
      throw StateError('session init failed: ${env['error'] ?? 'HTTP ${resp.statusCode}'}');
    }
    final wsUrl = data['websocketUrl'];
    if (wsUrl is! String) throw StateError('This agent is set to WebRTC, which this package cannot do yet. Set it to WebSocket in its settings.');
    return (data['sessionId'] as String, wsUrl);
  }

  Future<void> _openSocket() async {
    _liveAnnounced = false;
    try {
      _ws = await WebSocket.connect(_wsUrl);
    } catch (_) {
      _handleDrop();
      return;
    }
    if (_stopped) {
      _ws?.close();
      return;
    }
    // The server ends a call when its line is lost, unless the app says that it comes back.
    _ws!.add(jsonEncode({'event': 'start', 'sessionId': _sessionId, 'reconnectable': true, if (_begun) 'resume': true}));
    _begun = true;
    _ws!.listen(
      (data) {
        if (_stopped) return;
        if (!_liveAnnounced) {
          _liveAnnounced = true;
          _recon.reset();
          _state.add(CallState.live);
        }
        _handle(jsonDecode(data as String) as Map);
      },
      onDone: _handleDrop,
      // `onDone` comes after it.
      onError: (_) {},
    );
  }

  void _handleDrop() {
    if (_stopped) return;
    _heard = false;
    final delay = _recon.next(_rng.nextDouble());
    if (delay == null) {
      stop();
      return;
    }
    _state.add(CallState.reconnecting);
    Future.delayed(Duration(milliseconds: delay.round()), () {
      if (!_stopped) _openSocket();
    });
  }

  void _handle(Map m) {
    switch (m['event']) {
      case 'media':
        final b64 = m['data'] as String?;
        if (b64 == null) return;
        final bytes = base64Decode(b64);
        final fmt = (m['format'] as String?) ?? 'mulaw';
        final rate = (m['sampleRate'] as int?) ?? 8000;
        final pcm = fmt == 'mulaw'
            ? Int16List.fromList([for (final b in bytes) Dsp.mulawByteToPcm16(b)])
            : Dsp.le16ToShorts(bytes);
        if (pcm.isEmpty) return;
        final d = _jitter.schedule(_clock, pcm.length / rate, _clock);
        _clock = _clock > d.startAt ? _clock : d.startAt;
        final play = rate != 24000 ? Dsp.resample(pcm, rate, 24000) : pcm;
        _audio.invokeMethod('playPcm', {'data': Dsp.shortsToLe16(play), 'rate': 24000});
        break;
      case 'clear': // barge-in: drop queued agent audio immediately
        _clock = 0;
        _jitter.reset();
        // Optional native method — older plugin builds may not implement it.
        _audio.invokeMethod('clearPlayback').catchError((_) {});
        break;
      case 'ping': // echo for server-measured RTT (latency breakdown)
        _ws?.add(jsonEncode({'event': 'pong', 't': m['t']}));
        break;
      case 'transcript':
        _transcript.add({
          'role': (m['role'] ?? '').toString(),
          'text': (m['text'] ?? '').toString(),
        });
        break;
      case 'connected':
        _heard = true;
        _help?.listens();
        break;
      case 'page_may' || 'page_act':
        _help?.hear(m.cast<String, dynamic>());
        break;
      case 'session_end':
        stop();
        break;
    }
  }
}
