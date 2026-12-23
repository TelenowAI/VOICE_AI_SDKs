// @telenow/react-native — React Native voice client, with auto-reconnect.
//
// Control plane + DSP + reconnect run in JS (reused from @telenow/client). The
// native module does ONLY raw mic capture + PCM playback (voice-communication
// mode → hardware echo cancel).
//
// @ts-nocheck — react-native types resolve in the host app, not in this package.
import { NativeModules, NativeEventEmitter } from 'react-native';
import {
  AdaptiveJitterBuffer,
  leBytesToInt16,
  int16ToLEBytes,
  mulawToPcm16,
  pcm16ToMulaw,
  bytesToBase64,
  base64ToBytes,
  rmsDbfs,
  resampleFloat32,
  int16ToFloat32,
  float32ToInt16,
  ReconnectingSocket,
} from '@telenow/client';

const Native = NativeModules.TelenowAudio;

/** Which app this is, as its owner sees it among the agent's connected apps. */
export interface ThisApp {
  platform: 'ios' | 'android';
  /** The bundle id on iOS, the application id on Android. */
  id: string;
  name?: string;
  version?: string;
}

/**
 * For `app` when your own backend starts the call; one that this SDK starts with `appHelp` says it by itself. Undefined
 * where the app was built with an older native part of this package: nothing but the list of connected apps needs it.
 */
export const thisApp = (): ThisApp | undefined => Native?.app;
/** The phone's player keeps one rate for the whole call. */
const PLAY_RATE = 24000;
const emitter = new NativeEventEmitter(Native);

// @livekit/react-native's WebRTC globals must be registered once before use.
let lkGlobalsRegistered = false;

// Minimal UTF-8 decoder — React Native has no global TextDecoder, and the
// data-channel transcripts can be multilingual (e.g. Devanagari).
function utf8Decode(bytes: Uint8Array): string {
  if (typeof TextDecoder !== 'undefined') return new TextDecoder().decode(bytes);
  let s = '';
  let i = 0;
  while (i < bytes.length) {
    const b = bytes[i++];
    if (b < 0x80) s += String.fromCharCode(b);
    else if (b < 0xe0) s += String.fromCharCode(((b & 0x1f) << 6) | (bytes[i++] & 0x3f));
    else if (b < 0xf0)
      s += String.fromCharCode(((b & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
    else {
      const cp =
        ((b & 0x07) << 18) |
        ((bytes[i++] & 0x3f) << 12) |
        ((bytes[i++] & 0x3f) << 6) |
        (bytes[i++] & 0x3f);
      const c = cp - 0x10000;
      s += String.fromCharCode(0xd800 + (c >> 10), 0xdc00 + (c & 0x3ff));
    }
  }
  return s;
}

// Minimal UTF-8 encoder, for notes and pings on a WebRTC call's data channel (older React Native
// engines have no global TextEncoder either).
function utf8Encode(s: string): Uint8Array {
  if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(s);
  const out: number[] = [];
  for (const ch of s) {
    const cp = ch.codePointAt(0) as number;
    if (cp < 0x80) out.push(cp);
    else if (cp < 0x800) out.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
    else if (cp < 0x10000) out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
    else out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
  }
  return new Uint8Array(out);
}

/**
 * The data-channel topic notes and activity pings travel on during a WebRTC call — the web
 * socket's own JSON; the replies come back with every other server event (Telenow:
 * `providers/telephony/livekit.rs`, `live_context::client_events::DATA_TOPIC`).
 */
const CONTEXT_TOPIC = 'tn-context';

/** The one for help on the screen (`./help`): `page_can`, `page`, `page_outcome` and `page_off`. */
const SCREEN_TOPIC = 'tn-page';

/**
 * Help on the user's screen during a call: `<AgentHelp call={…}>` of `@telenow/react-native/help`. It is a part of its
 * own, so an app that does not use it carries none of it.
 */
export interface CallHelp {
  /** The server listens now, or again after the line was lost. */
  listens(): void;
  /** `page_may` or `page_act`. */
  hear(message: { event: string; [name: string]: unknown }): void;
  ended(): void;
}

export type CallState = 'idle' | 'connecting' | 'live' | 'reconnecting' | 'ended' | 'error';

/**
 * When the agent will see a note sent with {@link TelenowCall.sendContext}: from its next reply
 * (`next_turn`), once it gets the call back — the caller takes it off hold, or a transfer under way
 * hands the call back (`held`) — or right away (`speaking_now`, for `respond: 'when_idle'` when the
 * line is free). The web SDK's
 * type (`@telenow/client`), declared here so this package needs no newer client than it names.
 */
export type ContextDelivery = 'next_turn' | 'held' | 'speaking_now';

/**
 * `s` with every lone UTF-16 surrogate — half of an emoji, as `text.slice(0, n)` can leave it —
 * replaced by U+FFFD: the server's JSON parser refuses one, the frame would get no reply, and every
 * later reply would settle the wrong promise (the web SDK's rule, `@telenow/client`).
 */
function wellFormed(s: string): string {
  if (!/[\uD800-\uDFFF]/.test(s)) return s;
  let out = '';
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff) {
      const next = s.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        out += s[i] + s[i + 1];
        i++;
      } else {
        out += '\uFFFD';
      }
    } else if (c >= 0xdc00 && c <= 0xdfff) {
      out += '\uFFFD';
    } else {
      out += s[i];
    }
  }
  return out;
}

/** {@link TelenowCall.sendContext} options. */
export interface ContextOptions {
  /** A later note with the same key replaces this one (current screen, cart, form state…). */
  key?: string;
  /** `'when_idle'`: let the agent speak up about it once the line is quiet. Default: silent. */
  respond?: 'none' | 'when_idle';
}

/** A reply owed to a note or a ping: on a WebRTC call, the request id its message carried and its `no_reply` timer. */
interface Owed {
  reject: (e: Error) => void;
  id?: string;
  timer?: ReturnType<typeof setTimeout>;
}

/** The server refused a note or an activity ping, or the call could not carry it. */
export class TelenowContextError extends Error {
  /**
   * `reason` is the stable code: from the server `disabled`, `too_large`, `rate_limited`, `empty`,
   * `engine_unsupported`, `no_agent`, `not_live`, `invalid_respond`; from the SDK `not_connected`,
   * `connection_lost`, `call_ended`, `no_reply` (a WebRTC call only: no reply came in
   * `TelenowCall.replyTimeoutMs` — the server never saw it; safe to send again) (`unsupported_transport`,
   * which older versions sent on a WebRTC call, is no longer sent: notes and pings go on its data channel). `maxChars`, for `too_large`: how many
   * of the note's characters (Unicode code points — cut with `Array.from(text).slice(0, n)`) would
   * fit right now.
   */
  constructor(readonly reason: string, readonly maxChars?: number) {
    super(`telenow: ${reason}${maxChars !== undefined ? ` (maxChars ${maxChars})` : ''}`);
    this.name = 'TelenowContextError';
  }
}

export interface TelenowCallOptions {
  token?: string;
  publicSlug?: string;
  /**
   * Pre-initialized session (your backend called init-web-call with an org
   * API key) — skips session init, no token/publicSlug needed on the device.
   */
  session?: {
    sessionId: string;
    websocketUrl?: string;
    /** `manual`: a person talks here, not an agent (`calls.createManual`). */
    callMode?: string;
    transport?: 'websocket' | 'webrtc';
    livekitUrl?: string;
    token?: string;
    room?: string;
  };
  baseUrl?: string;
  variables?: Record<string, string>;
  /**
   * The app has `<AgentHelp>` (`@telenow/react-native/help`), and the agent may help on its screens: as far as its
   * owner allows it, in the agent's Publish settings under "Help in your mobile app". For a call this SDK starts with
   * a `token`; when your backend starts it, it says so there (`appHelp: true`, and `app` with {@link thisApp}). Never on
   * a public link (`publicSlug`).
   */
  appHelp?: boolean;
  uplinkEncoding?: 'pcm16' | 'mulaw';
  /**
   * Voice-processing toggles, applied to the native capture session.
   * Defaults: echoCancellation true, noiseSuppression true, autoGainControl true.
   * AGC defaults ON to match mobile-browser getUserMedia: a far-field / quiet
   * Android mic otherwise sits below the server barge-in gate and can't
   * interrupt the agent. Android: AcousticEchoCanceler / NoiseSuppressor /
   * AutomaticGainControl effects (hardware-dependent — no-ops where the device
   * lacks them). iOS: echoCancellation/noiseSuppression/AGC all ride together
   * via the input node's Voice-Processing I/O, so the AGC flag is a no-op there.
   */
  audio?: { echoCancellation?: boolean; noiseSuppression?: boolean; autoGainControl?: boolean };
  /**
   * 'duplex' (default): full duplex with barge-in — the caller can interrupt
   * the agent, exactly like the dashboard browser test call. Needs working
   * echo cancellation (real devices have it; EMULATORS DO NOT).
   * 'halfDuplex': the mic is gated while agent audio plays (+ a short tail),
   * so the agent can never hear itself — use on emulators, kiosk speakers, or
   * any hardware without AEC. Trade-off: no barge-in.
   */
  turnTaking?: 'duplex' | 'halfDuplex';
  /** Extra mic-gate time after agent audio drains in halfDuplex mode (ms, default 250). */
  halfDuplexTailMs?: number;
  reconnect?: { maxAttempts?: number; baseDelayMs?: number; maxDelayMs?: number; jitter?: number };
}

export class TelenowCall {
  private socket?: ReconnectingSocket;
  /** LiveKit room + native audio session — set only on a WebRTC call. */
  private lkRoom?: any;
  private lkAudio?: any;
  private jitter = new AdaptiveJitterBuffer();
  private clock = 0;
  private micSub?: { remove: () => void };
  private errSub?: { remove: () => void };
  private ended = false;
  private readonly uplinkRate: number;
  /** Wall-clock ms until which queued agent audio is still playing (halfDuplex gate). */
  private playUntil = 0;
  /**
   * Replies still owed, oldest first: the server answers each frame in order, on one socket. On a WebRTC call
   * each one also has the `id` its message carried (the server sends it back on the reply) and a timer: the
   * data channel answers only messages the server saw.
   */
  private pendingContext: (Owed & { resolve: (d: ContextDelivery) => void })[] = [];
  private pendingActivity: (Owed & { resolve: (ms: number | null) => void })[] = [];
  private help?: CallHelp;
  /** The server's side is there, and hears what is said to it. */
  private heard = false;
  /** This call has had a line before: the next one takes the same call up again. */
  private begun = false;
  /** The last request id given to a WebRTC note or ping. */
  private requestSeq = 0;
  /**
   * How long a note or a ping on a WebRTC call waits for its reply before it rejects with `no_reply` (ms).
   * The data channel answers only what the server saw: a message sent before the agent's side joined the
   * room, after the call ended on the server, or to a server too old to read it gets nothing.
   */
  static replyTimeoutMs = 15_000;
  onState?: (s: CallState) => void;
  onTranscript?: (role: string, text: string) => void;
  /** Mic level per 20 ms frame, dBFS (≈ −90…0) — drive a VU meter. */
  onLevel?: (dbfs: number) => void;

  constructor(private readonly opts: TelenowCallOptions) {
    this.uplinkRate = opts.uplinkEncoding === 'pcm16' ? 16000 : 8000;
  }

  async start(): Promise<void> {
    this.ended = false;
    this.begun = false;
    this.onState?.('connecting');
    const sess = await this.initSession();
    // Transport is chosen by the agent's config. WebRTC connects via LiveKit;
    // the WebSocket path below is unchanged. Same public API either way.
    if (sess.transport === 'webrtc') {
      await this.connectWebRTC(sess);
      return;
    }
    const { sessionId, websocketUrl } = sess;
    if (!websocketUrl) throw new Error('TelenowCall: session missing websocketUrl');
    await Native.startPlayback(PLAY_RATE);

    this.socket = new ReconnectingSocket({
      url: websocketUrl,
      // The server ends a call when its line is lost, unless the app says that it comes back. A person's own call is
      // not kept: the other side would hear nothing meanwhile.
      hello: () => {
        const again = this.begun;
        this.begun = true;
        const keeps = sess.callMode !== 'manual';
        return JSON.stringify({ event: 'start', sessionId, ...(keeps && { reconnectable: true }), ...(keeps && again && { resume: true }) });
      },
      onMessage: (data) => this.handle(data),
      policy: this.opts.reconnect,
      WebSocketImpl: WebSocket, // RN global
      onState: (s) => {
        if (s === 'open') {
          this.clock = 0;
          this.jitter.reset();
          this.onState?.('live');
        } else if (s === 'reconnecting') {
          // A reply to a frame sent on the dropped socket can no longer arrive.
          this.heard = false;
          this.failPending('connection_lost');
          this.onState?.('reconnecting');
        } else if (s === 'connecting') {
          this.onState?.('connecting');
        } else if (s === 'closed') {
          this.teardown();
        }
      },
    });
    this.socket.open();

    const audio = this.opts.audio ?? {};
    await Native.startCapture(
      this.uplinkRate,
      audio.echoCancellation ?? true,
      audio.noiseSuppression ?? true,
      audio.autoGainControl ?? true,
    );
    this.micSub = emitter.addListener('TelenowMicFrame', (b64: string) => {
      const shorts = leBytesToInt16(base64ToBytes(b64));
      this.onLevel?.(rmsDbfs(shorts));
      if (this.micGated()) return; // halfDuplex: agent is speaking
      const out = this.opts.uplinkEncoding === 'pcm16' ? int16ToLEBytes(shorts) : pcm16ToMulaw(shorts);
      this.socket?.send(JSON.stringify({ event: 'media', data: bytesToBase64(out) }));
    });
    // The native module emits TelenowAudioError when the mic fails to initialize
    // (busy, permission race, unsupported rate). Without a listener the socket
    // stays open and reports 'live' with a dead mic — surface 'error' and tear
    // down instead of a silently hanging call.
    this.errSub = emitter.addListener('TelenowAudioError', (msg: string) => {
      console.warn(`TelenowCall: capture error — ${msg}`);
      this.onState?.('error');
      // The server would go on with the call.
      this.stop();
    });
  }

  /** halfDuplex mic gate — closed while agent audio is queued/playing (+tail). */
  private micGated(): boolean {
    if (this.opts.turnTaking !== 'halfDuplex') return false;
    return Date.now() < this.playUntil + (this.opts.halfDuplexTailMs ?? 250);
  }

  setMuted(muted: boolean): void {
    if (this.lkRoom) {
      void this.lkRoom.localParticipant.setMicrophoneEnabled(!muted);
    } else {
      Native.setMuted(muted);
    }
  }

  /**
   * WebRTC (LiveKit) transport for React Native, via @livekit/react-native — a
   * NATIVE module. The host app MUST install it and REBUILD (pod install / gradle
   * sync); it only runs on a real device build, so it can't be exercised by
   * JS-only tooling. The public API (start/stop/setMuted/onState/onTranscript) is
   * identical to the WebSocket path — your call code is unchanged.
   */
  private async connectWebRTC(sess: any): Promise<void> {
    if (!sess.livekitUrl || !sess.token) {
      throw new Error('TelenowCall: WebRTC session missing livekitUrl/token');
    }
    let lk: any;
    // The room itself is LiveKit's own client's; the React Native package has only what is native under it.
    let client: any;
    try {
      lk = await import('@livekit/react-native');
      client = await import('livekit-client');
    } catch (e: any) {
      throw new Error(
        'WebRTC transport requires @livekit/react-native (a native module). ' +
          'Install it and rebuild the native app. ' +
          String(e?.message ?? e),
      );
    }
    if (!lkGlobalsRegistered) {
      lk.registerGlobals();
      lkGlobalsRegistered = true;
    }
    await lk.AudioSession.startAudioSession();
    this.lkAudio = lk.AudioSession;
    const { Room, RoomEvent } = client;
    const room = new Room();
    this.lkRoom = room;
    room.on(RoomEvent.DataReceived, (payload: Uint8Array) => {
      // Transcripts and the replies to notes and pings over the data channel — the same JSON the
      // WS path delivers, settling the same queue.
      let m: any;
      try {
        m = JSON.parse(utf8Decode(payload));
      } catch {
        return;
      }
      if (m.event === 'transcript') this.onTranscript?.(String(m.role ?? ''), String(m.text ?? ''));
      else if (m.event === 'page_may' || m.event === 'page_act') this.help?.hear(m);
      else this.settleReply(m);
    });
    // The agent speaks into the room only once the server's side is in it.
    room.on(RoomEvent.TrackSubscribed, () => this.serverListens());
    room.on(RoomEvent.Disconnected, () => this.teardown());
    await room.connect(sess.livekitUrl, sess.token);
    await room.localParticipant.setMicrophoneEnabled(true);
    // Remote agent audio plays through the native AudioSession automatically.
    this.onState?.('live');
  }

  private serverListens(): void {
    this.heard = true;
    this.help?.listens();
  }

  /** For `<AgentHelp>`. Gives back what takes it off again. */
  attachHelp(help: CallHelp): () => void {
    this.help?.ended();
    this.help = help;
    if (this.heard) help.listens();
    return () => {
      if (this.help === help) this.help = undefined;
      help.ended();
    };
  }

  /** For `<AgentHelp>`: about the screen, to the server. What cannot be sent now is lost. */
  sendHelp(message: object): void {
    if (this.lkRoom) {
      Promise.resolve()
        .then(() => this.lkRoom?.localParticipant.publishData(utf8Encode(JSON.stringify(message)), { reliable: true, topic: SCREEN_TOPIC }))
        .catch(() => undefined);
    } else {
      this.socket?.send(JSON.stringify(message));
    }
  }

  stop(): void {
    // Without it the server would take this for a lost line, and wait for us.
    this.socket?.send('{"event":"stop"}');
    if (this.socket) this.socket.close(); // → onState('closed') → teardown
    else this.teardown();
  }

  /**
   * Tell the agent something it can't hear — what the user is looking at, what is in their
   * cart — without it counting as something the user said. Silent unless `respond: 'when_idle'`:
   * the agent uses it from its next reply. The agent must accept notes from the caller's app (its
   * `liveContext.acceptClientNotes` setting), and it is always told such notes are unverified.
   * Resolves with when the agent will see it; rejects with a {@link TelenowContextError}.
   */
  sendContext(text: string, opts?: ContextOptions): Promise<ContextDelivery> {
    const frame = {
      event: 'contextual_update',
      text: wellFormed(text),
      ...(opts?.key !== undefined ? { key: wellFormed(opts.key) } : {}),
      ...(opts?.respond ? { respond: opts.respond } : {}),
    };
    return new Promise((resolve, reject) => {
      const owed = { resolve, reject };
      this.pendingContext.push(owed);
      if (!this.sendContextFrame(frame, this.pendingContext, owed)) {
        this.dropOwed(this.pendingContext, owed);
      }
    });
  }

  /**
   * "The user is still here, just busy": restarts the agent's silence check-in (or the clock of a
   * wait the caller asked for) so it doesn't ask "are you still there?". Resolves with how long
   * until the agent would speak up unprompted (ms), or `null` when nothing is armed. Call it from
   * your own input handlers, at most about once per the interval it last returned.
   */
  sendActivity(): Promise<number | null> {
    return new Promise((resolve, reject) => {
      const owed = { resolve, reject };
      this.pendingActivity.push(owed);
      if (!this.sendContextFrame({ event: 'user_activity' }, this.pendingActivity, owed)) {
        this.dropOwed(this.pendingActivity, owed);
      }
    });
  }

  /**
   * A note or an activity ping to the server: on the web socket, or — a WebRTC call has no socket
   * to the server — the room's reliable data channel under `tn-context`, in order. False when the
   * call cannot carry it now. On WebRTC the message carries `owed`'s request id, which its reply
   * carries back, and `owed` rejects with `no_reply` if none comes in `TelenowCall.replyTimeoutMs`; a
   * send that fails after it was handed over rejects it at once (no reply will come for it).
   */
  private sendContextFrame<T extends Owed>(frame: Record<string, unknown>, queue: T[], owed: T): boolean {
    if (this.lkRoom) {
      if (this.ended) return false;
      owed.id = `tn${++this.requestSeq}`;
      owed.timer = setTimeout(() => this.dropOwed(queue, owed, 'no_reply'), TelenowCall.replyTimeoutMs);
      const withId = { ...frame, id: owed.id };
      Promise.resolve()
        .then(() => this.lkRoom.localParticipant.publishData(utf8Encode(JSON.stringify(withId)), { reliable: true, topic: CONTEXT_TOPIC }))
        .catch(() => this.dropOwed(queue, owed));
      return true;
    }
    return this.socket?.send(JSON.stringify(frame)) ?? false;
  }

  /** A reply that will never come: out of the queue, so the next reply pairs with the next send. */
  private dropOwed<T extends Owed>(queue: T[], owed: T, reason = 'not_connected'): void {
    const i = queue.indexOf(owed);
    if (i < 0) return;
    queue.splice(i, 1);
    if (owed.timer !== undefined) clearTimeout(owed.timer);
    owed.reject(new TelenowContextError(reason));
  }

  /**
   * The request a reply answers: the one whose id it carries (WebRTC), else the oldest one owed (the web
   * socket answers in order). A reply whose id is no longer owed — it came after `no_reply` — settles nothing.
   */
  private takeOwed<T extends Owed>(queue: T[], m: any): T | undefined {
    const id = typeof m.id === 'string' ? m.id : undefined;
    const i = id === undefined ? 0 : queue.findIndex((o) => o.id === id);
    if (i < 0 || i >= queue.length) return undefined;
    const [p] = queue.splice(i, 1);
    if (p.timer !== undefined) clearTimeout(p.timer);
    return p;
  }

  /** Rejects every reply still owed: it can no longer arrive. */
  private failPending(reason: string): void {
    for (const p of [...this.pendingContext.splice(0), ...this.pendingActivity.splice(0)]) {
      if (p.timer !== undefined) clearTimeout(p.timer);
      p.reject(new TelenowContextError(reason));
    }
  }

  private teardown(): void {
    if (this.ended) return;
    this.ended = true;
    this.failPending('call_ended');
    this.heard = false;
    this.help?.ended();
    this.micSub?.remove();
    this.micSub = undefined;
    this.errSub?.remove();
    this.errSub = undefined;
    this.socket = undefined;
    // WebRTC: disconnect the room + stop the native audio session. The
    // TelenowAudio native module is only used on the WebSocket path.
    if (this.lkRoom) {
      try {
        void this.lkRoom.disconnect();
      } catch {
        /* noop */
      }
      this.lkRoom = undefined;
      try {
        void this.lkAudio?.stopAudioSession();
      } catch {
        /* noop */
      }
      this.lkAudio = undefined;
    } else {
      Native.stop();
    }
    this.onState?.('ended');
  }

  private async initSession(): Promise<{ sessionId: string; websocketUrl: string; callMode?: string }> {
    if (this.opts.session) return this.opts.session;
    const base = (this.opts.baseUrl ?? '').replace(/\/+$/, '');
    const url = this.opts.publicSlug
      ? `${base}/api/public/widget/${this.opts.publicSlug}/session`
      : `${base}/api/sessions/init-web-call`;
    const headers: Record<string, string> = { 'content-type': 'application/json' };
    if (!this.opts.publicSlug && this.opts.token) headers.authorization = `Bearer ${this.opts.token}`;
    const res = await fetch(url, {
      method: 'POST',
      headers,
      body: JSON.stringify({ variables: this.opts.variables ?? {}, ...(this.opts.appHelp && !this.opts.publicSlug ? { appHelp: true, app: thisApp() } : {}) }),
    });
    const j = await res.json();
    if (!j.success) throw new Error(j.error ?? 'session init failed');
    return j.data;
  }

  private handle(data: string): void {
    let m;
    try {
      m = JSON.parse(data);
    } catch {
      return;
    }
    if (m.event === 'media' && typeof m.data === 'string') {
      const bytes = base64ToBytes(m.data);
      const rate = m.sampleRate ?? 8000;
      const pcm = (m.format ?? 'mulaw') === 'mulaw' ? mulawToPcm16(bytes) : leBytesToInt16(bytes);
      if (!pcm.length) return;
      const d = this.jitter.schedule(this.clock, pcm.length / rate, this.clock);
      this.clock = Math.max(this.clock, d.startAt);
      // Track how long the queued agent audio will keep playing (halfDuplex gate).
      const durMs = (pcm.length / rate) * 1000;
      this.playUntil = Math.max(this.playUntil, Date.now()) + durMs;
      const voice = rate === PLAY_RATE ? pcm : float32ToInt16(resampleFloat32(int16ToFloat32(pcm), rate, PLAY_RATE));
      Native.playPcm(bytesToBase64(int16ToLEBytes(voice)), PLAY_RATE);
    } else if (m.event === 'clear') {
      // Barge-in: drop queued agent audio immediately.
      this.clock = 0;
      this.playUntil = 0;
      this.jitter.reset();
      Native.clearPlayback?.();
    } else if (m.event === 'ping') {
      // Echo for server-measured RTT (latency breakdown).
      this.socket?.send(JSON.stringify({ event: 'pong', t: m.t }));
    } else if (m.event === 'transcript') {
      this.onTranscript?.(String(m.role), String(m.text));
    } else if (m.event === 'connected') {
      this.serverListens();
    } else if (m.event === 'page_may' || m.event === 'page_act') {
      this.help?.hear(m);
    } else if (m.event === 'session_end') {
      this.stop();
    } else {
      this.settleReply(m);
    }
  }

  /** A reply to a note or an activity ping (either transport): it settles the one it answers (`takeOwed`). */
  private settleReply(m: any): void {
    if (m.event === 'context_ack' || m.event === 'context_rejected') {
      const p = this.takeOwed(this.pendingContext, m);
      if (m.event === 'context_ack') {
        const d = m.delivery;
        p?.resolve(d === 'held' || d === 'speaking_now' ? d : 'next_turn');
      } else {
        const max = typeof m.maxChars === 'number' ? m.maxChars : undefined;
        p?.reject(new TelenowContextError(String(m.reason ?? 'rejected'), max));
      }
    } else if (m.event === 'activity_ack' || m.event === 'activity_rejected') {
      const p = this.takeOwed(this.pendingActivity, m);
      if (m.event === 'activity_ack') p?.resolve(typeof m.nextCheckinInMs === 'number' ? m.nextCheckinInMs : null);
      else p?.reject(new TelenowContextError(String(m.reason ?? 'rejected')));
    }
  }
}
