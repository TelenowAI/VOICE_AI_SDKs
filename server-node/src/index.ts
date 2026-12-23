// @telenow/server — Telenow Voice SDK backend client (Node / Bun / Deno / edge).
//
// Zero runtime dependencies: uses the global `fetch` and Web Crypto (both
// available in Node 18+, Bun, Deno, Cloudflare Workers). Mint short-lived client
// tokens for browsers/apps, place + transfer calls, manage agents, verify
// inbound webhook signatures, and build Custom API (custom-LLM) SSE endpoints.

export {
  callEnd,
  customApiFetchHandler,
  customApiNodeHandler,
  customApiStream,
  sseEncode,
  SSE_DONE,
  SSE_HEADERS,
} from './customApi.js';
export type {
  CustomApiEvent,
  CustomApiHandler,
  CustomApiRequest,
  CustomApiYield,
  NodeRequestLike,
  NodeResponseLike,
} from './customApi.js';

export interface TelenowOptions {
  /** Org API key (X-API-Key). Keep this server-side — never ship it to a client. */
  apiKey: string;
  /** API origin. Default https://api.telenow.ai */
  baseUrl?: string;
  /** Override fetch (e.g. for Node < 18 with a polyfill). */
  fetch?: typeof fetch;
}

export interface ClientTokenRequest {
  agentId: string;
  /** Token lifetime; gates *starting* a call, not its duration. Default server-side. */
  ttlSeconds?: number;
  /** Context variables baked into the token (client cannot change them). */
  variables?: Record<string, string>;
  /** Trusted, system-set caller identity injected into tool calls. */
  callerIdentity?: { number?: string; identifier?: string; channel?: string };
  /** Max calls this token may start. Default 1. */
  maxCalls?: number;
}
export interface ClientToken {
  token: string;
  expiresAt?: string;
}

export interface CreateCallRequest {
  agentId: string;
  /** Destination phone number, E.164. */
  to: string;
  variables?: Record<string, string>;
  identifier?: string;
  /** Override the agent's opening line for this call. */
  firstResponse?: string;
  /**
   * Answering-machine detection. `'true'` waits for the greeting and leaves the agent's
   * voicemail message; `'hangup'` drops the call as soon as a machine answers.
   *
   * Omitting this is NOT the same as "off" — the agent's own voicemail message, Call Screen
   * or IVR Hangup settings arm detection by themselves, because none of them is reachable
   * without a machine verdict. Supported on Plivo, Twilio, Vobiz and Vonage; inert on Exotel
   * (needs account-level AnsweredBy detection) and unavailable on SIP trunks.
   */
  machineDetection?: 'true' | 'hangup';
  /**
   * Caller ID by **id** — from `GET /api/v1/numbers`. Prefer {@link fromNumber} unless you
   * already hold an id; ids are stable if a number is re-formatted, but you rarely have one
   * to hand. A number you don't own is rejected with 400 rather than falling back to another.
   *
   * Omit both to use the agent's default: its designated default caller ID, else the number
   * allocated to it for inbound.
   */
  fromNumberId?: string;
  /**
   * Caller ID as the **number itself**, E.164 (e.g. `+14155550123`) — the everyday form, since
   * you know your number but not its UUID. Matched on digits alone, so spacing and formatting
   * don't matter.
   *
   * Not a spoofing vector: the string is looked up among your organization's own live numbers
   * and never passed to the carrier, so another org's number is the same 400 as a foreign id.
   *
   * Send this or {@link fromNumberId}, not both — the API rejects that with 400.
   */
  fromNumber?: string;
  /**
   * Park the dial instead of placing it now.
   *
   * `/initiate-call` places ONE call and refuses the overflow with `429` once your
   * concurrency cap is full, so firing a list at it means handling a burst of retries
   * yourself. With `queue: true` the number is parked in a managed per-agent queue that a
   * worker drains at your organization's concurrency, with automatic retries, DNC
   * suppression and de-duplication — fire 200 numbers in parallel and they all land in one
   * queue, deduped, with no `429` to handle.
   *
   * **This changes the response**: `202` and a {@link QueuedCallResult} (no `sessionId` —
   * there is no live session yet). Narrow on `'queued' in result`.
   *
   * {@link firstResponse} and {@link variables} are honored here too — the opener is stored
   * per number and replayed on every attempt, retries included. Two enqueues of a number
   * already live in the queue dedupe to one, and the FIRST opener wins.
   */
  queue?: boolean;
  /** Queue mode only. Total dial attempts per number incl. the first (1–10, default 3). */
  maxAttempts?: number;
  /**
   * Queue mode only. Base backoff between attempts in seconds; grown exponentially by the
   * worker and capped at 1h (5–3600, default 300).
   */
  retryBackoffSecs?: number;
  /**
   * Queue mode only. Redial an unanswered/busy call (default `true`). Hard failures always
   * retry until {@link maxAttempts} regardless.
   */
  retryOnNoAnswer?: boolean;
  callType?: string;
  userId?: string;
}
export interface CallResult {
  sessionId: string;
  callId?: string;
  status?: string;
  phoneNumber?: string;
}

/** What `calls.create` returns when `queue: true` — the call has not been placed yet. */
export interface QueuedCallResult {
  queued: true;
  /** The managed queue this number joined. Calls sharing a caller ID + retry/AMD policy share one. */
  campaignId: string;
  /**
   * True when the number was ALREADY live in the queue, so nothing new was added — a number
   * is held unique while pending/dialing (a finished number can be re-queued later).
   */
  deduplicated: boolean;
  /** Queue depth after this call. */
  pendingAhead: number;
}

export interface CreateManualCallRequest {
  /** Destination phone number to ring, E.164. */
  to: string;
  /**
   * Caller-ID: an E.164 number your org owns (Numbers page / BYOC / SIP trunk).
   * **Required when authenticating with an API key** (server-to-server, e.g.
   * from a CRM). Omit only on a dashboard-user JWT, where it defaults to the
   * member's allocated number.
   */
  from?: string;
  /** Attribution: the CRM/dashboard user placing the call. Defaults to the key's creator. */
  userId?: string;
}
/**
 * A manual/softphone session. Hand `{ sessionId, websocketUrl }` to a client
 * SDK (`TelenowCall({ session })`) — that browser/app becomes the human leg.
 */
export interface ManualCallSession {
  sessionId: string;
  /** Connect a client SDK to this URL as the human softphone leg. */
  websocketUrl: string;
  callId?: string;
  callMode?: string;
  fromNumber?: string;
  toNumber?: string;
  status?: string;
}

/**
 * Where `calls.play()` gets its audio — exactly one of the two.
 *
 * `trackId` is an org audio-library track: uploaded and normalised once, cached
 * server-side, no network on the call. `url` is fetched per play, so audio your
 * system renders per call is never served stale — at the cost of a fetch each
 * time. HTTPS only, 16-bit PCM WAV, 8 MB cap.
 */
export type PlayAudioSource = { trackId: string; url?: never } | { url: string; trackId?: never };

export interface PlayAudioResult {
  sessionId: string;
  trackId: string | null;
  url: string | null;
  /** How long the recording runs. Playback is queued, not awaited. */
  durationMs: number;
}

export interface InitWebCallRequest {
  agentId: string;
  variables?: Record<string, string>;
  /** Trusted caller identifier, injected into tool calls when the agent opts in. */
  identifier?: string;
  userId?: string;
  /**
   * Override the agent's opening line for THIS session. When set (non-blank),
   * the agent speaks this text first instead of its saved opener — ideal for a
   * personalized greeting (`"Hi {name}!"`). Variables resolve against
   * `variables`.
   */
  firstResponse?: string;
  /**
   * The call is made in your mobile app, which shows the agent the screen the user is on
   * (`<AgentHelp>` of `@telenow/react-native/help`). What the agent may do there is set with
   * "Help in your mobile app" in its Publish settings.
   */
  appHelp?: boolean;
  /**
   * With `appHelp`: which app that is, so that it shows among the agent's connected apps. The app
   * knows it (`thisApp()` of `@telenow/react-native`) and sends it to your backend with its request.
   * It never changes or refuses the call.
   */
  app?: {
    platform: 'ios' | 'android';
    /** The bundle id on iOS, the application id on Android. */
    id: string;
    name?: string;
    version?: string;
  };
}

export interface ChatSendRequest {
  agentId: string;
  /**
   * Your stable id for the end user (1–128 chars). Binds the session to that
   * user, so a leaked `sessionId` can't be reused by anyone else. Must stay the
   * same across the whole conversation.
   */
  identifier: string;
  /** The user's message for this turn. */
  input: string;
  /**
   * Omit on the **first** turn — the server creates a session and returns its
   * id. Pass that id on every follow-up to keep context. On a `410` (session
   * expired), resend WITHOUT `sessionId` to start fresh.
   */
  sessionId?: string;
  /** Context variables — honored on the **first** message of a session only. */
  variables?: Record<string, string>;
}
export interface ChatReply {
  sessionId: string;
  /** The agent's full reply (tool calls already resolved). */
  reply: string;
  /** Running count of user turns this session has seen (1-based). */
  turn: number;
  identifier: string;
}
export interface ChatMessage {
  role: string;
  content: string;
  createdAt: string;
}
export interface ChatTranscript {
  sessionId: string;
  messages: ChatMessage[];
}
/**
 * Hand this to the browser/app: the client SDKs accept it as `session` and
 * connect transparently — no credential ever ships to the client. `transport`
 * is chosen by the AGENT's config; the client SDK connects over WebSocket or
 * WebRTC accordingly, so you just pass this object straight through unchanged.
 */
export interface WebCallSession {
  sessionId: string;
  /** WebSocket transport (default). Absent on a WebRTC session. */
  websocketUrl?: string;
  status?: string;
  /** 'websocket' (default) | 'webrtc'. Absent → websocket. */
  transport?: 'websocket' | 'webrtc';
  /** LiveKit fields — present only when `transport === 'webrtc'`. */
  livekitUrl?: string;
  token?: string;
  room?: string;
}

/** A note for `calls.sendContext` (`LIVE_CONTEXT_NOTES_PLAN.md`). Never counted as something the caller said. */
export interface ContextNote {
  text: string;
  /** A later note with the same key replaces this one (payment status, order state…). */
  key?: string;
  /** `'when_idle'`: let the agent speak up about it once the line is quiet. Default: silent. */
  respond?: 'none' | 'when_idle';
}

/** What `calls.sendContext` returns. */
export interface ContextNoteResult {
  noteId: string;
  key: string | null;
  /** When the agent will see it: from its next reply, or once a human hands the call back. */
  delivery: 'next_turn' | 'held' | 'speaking_now';
}

/** What `calls.sendActivity` returns. */
export interface ActivityResult {
  /** How long until the agent would check in (ms), or `null` when no check-in is armed. */
  nextCheckinInMs: number | null;
}

export class TelenowError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly body?: unknown,
  ) {
    super(message);
    this.name = 'TelenowError';
  }
}

export class Telenow {
  private readonly apiKey: string;
  private readonly baseUrl: string;
  private readonly _fetch: typeof fetch;

  constructor(opts: TelenowOptions) {
    if (!opts.apiKey) throw new Error('Telenow: apiKey is required');
    this.apiKey = opts.apiKey;
    this.baseUrl = (opts.baseUrl ?? 'https://api.telenow.ai').replace(/\/+$/, '');
    const f = opts.fetch ?? globalThis.fetch;
    if (!f) throw new Error('Telenow: no global fetch; pass opts.fetch (Node < 18)');
    this._fetch = f;
  }

  private async req<T>(method: string, path: string, body?: unknown): Promise<T> {
    const res = await this._fetch(`${this.baseUrl}${path}`, {
      method,
      headers: { 'content-type': 'application/json', 'x-api-key': this.apiKey },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    let json: unknown;
    try {
      json = text ? JSON.parse(text) : undefined;
    } catch {
      json = undefined;
    }
    if (!res.ok) {
      const msg = (json as { error?: string } | undefined)?.error ?? `HTTP ${res.status}`;
      throw new TelenowError(msg, res.status, json ?? text);
    }
    // Most endpoints use the { success, data } envelope; unwrap when present.
    const env = json as { success?: boolean; data?: T; error?: string } | undefined;
    if (env && typeof env === 'object' && 'success' in env) {
      if (!env.success) throw new TelenowError(env.error ?? 'request failed', res.status, json);
      return env.data as T;
    }
    return json as T;
  }

  /** Mint a short-lived, scoped client token for a browser/app to start a call. */
  readonly clientTokens = {
    create: (r: ClientTokenRequest): Promise<ClientToken> =>
      this.req<ClientToken>('POST', '/api/client-tokens', r),
  };

  readonly calls = {
    create: (r: CreateCallRequest): Promise<CallResult | QueuedCallResult> =>
      this.req<CallResult | QueuedCallResult>('POST', '/api/sessions/initiate-call', {
        agentId: r.agentId,
        mobileNumber: r.to,
        variables: r.variables,
        identifier: r.identifier,
        firstResponse: r.firstResponse,
        machineDetection: r.machineDetection,
        fromNumberId: r.fromNumberId,
        fromNumber: r.fromNumber,
        queue: r.queue,
        maxAttempts: r.maxAttempts,
        retryBackoffSecs: r.retryBackoffSecs,
        retryOnNoAnswer: r.retryOnNoAnswer,
        callType: r.callType,
        userId: r.userId,
      }),
    /**
     * Init a browser/app voice session server-side (init-web-call) and hand the
     * returned `{ sessionId, websocketUrl }` to your frontend as `session`.
     */
    createWeb: (r: InitWebCallRequest): Promise<WebCallSession> =>
      this.req<WebCallSession>('POST', '/api/sessions/init-web-call', {
        agentId: r.agentId,
        variables: r.variables,
        identifier: r.identifier,
        userId: r.userId,
        firstResponse: r.firstResponse,
        appHelp: r.appHelp,
        app: r.app,
      }),
    /**
     * Place a **manual / softphone telephony call** (no AI in the loop). Telenow
     * rings `to` from your org's `from` caller-ID and bridges the carrier leg to
     * a human on a browser/app **softphone**. Hand the returned `{ sessionId,
     * websocketUrl }` to a client SDK (`TelenowCall({ session })`) — that
     * browser/app is the agent's microphone + speaker. Recordings, call records,
     * and [webhooks](https://telenow.ai/docs/webhook-events) (`call.started`,
     * `call.ended`, `recording.ready`) fire exactly as they do for AI calls.
     *
     * This is the building block for **click-to-call inside a CRM**: your
     * backend mints the session, your frontend connects the softphone.
     */
    createManual: (r: CreateManualCallRequest): Promise<ManualCallSession> =>
      this.req<ManualCallSession>('POST', '/api/sessions/init-web-call', {
        mode: 'manual',
        toNumber: r.to,
        fromNumber: r.from,
        userId: r.userId,
      }),
    /**
     * Tell the agent something mid-call — a payment that went through, an order that shipped, a
     * supervisor's steer — without it counting as something the caller said. Works on any live
     * call (phone, SIP, web) by session id. Silent unless `respond: 'when_idle'`. A refusal
     * throws `TelenowError` with `err.body.error` the code: 404 — no such call in your org; 409
     * `not_live` (the call has ended or not started), `no_agent` (a person has the call for good),
     * `engine_unsupported`; 413 `too_large` (`err.body.maxChars` — how many characters, as Unicode
     * code points, fit right now); 400 `invalid_respond` / `empty`; 503 `owner_unknown` /
     * `owner_unreachable` (retry after `Retry-After`); 429 when you are over the API's rate limit.
     */
    sendContext: (sessionId: string, note: ContextNote): Promise<ContextNoteResult> =>
      this.req<ContextNoteResult>('POST', `/api/sessions/${encodeURIComponent(sessionId)}/context`, note),
    /**
     * "The caller is still here, just busy" (paying, reading, typing): restarts the agent's
     * silence check-in (or, in a wait the caller asked for, that wait's nudges) so it doesn't ask
     * "are you still there?". `nextCheckinInMs`: how long until the agent would speak up
     * unprompted — ping again before it runs out while they stay busy; `null` when nothing is armed
     * right now (a hold, a wait still being acknowledged): try again after the conversation moves
     * on. Refusals as `sendContext` (404, 409 `not_live` / `no_agent`, 503).
     */
    sendActivity: (sessionId: string): Promise<ActivityResult> =>
      this.req<ActivityResult>('POST', `/api/sessions/${encodeURIComponent(sessionId)}/activity`, {}),
    transfer: (sessionId: string, to: string): Promise<unknown> =>
      this.req('POST', `/api/sessions/${encodeURIComponent(sessionId)}/transfer`, { to }),
    /**
     * Play a recording into a LIVE call — your own audio, not TTS.
     *
     * Pass `trackId` for a track uploaded to the org audio library (normalised
     * once, no fetch on the call) or `url` for a 16-bit PCM WAV fetched per play
     * (for audio your system renders per call). Exactly one.
     *
     * Resolves as soon as playback is QUEUED, with `durationMs` — a five-minute
     * recording would otherwise hold the request open for five minutes. Playing
     * again supersedes whatever is currently playing.
     *
     * Works on an agent call and on a manual (softphone) call alike: combined
     * with `createManual` and the `call.dtmf` webhook, that's a fully
     * programmable call — dial, play your recording, collect keypresses — with
     * no browser leg and no AI in the loop.
     */
    play: (sessionId: string, source: PlayAudioSource): Promise<PlayAudioResult> =>
      this.req<PlayAudioResult>(
        'POST',
        `/api/sessions/${encodeURIComponent(sessionId)}/play`,
        source,
      ),
    /** End the session — hangs up the live call. */
    end: (sessionId: string): Promise<unknown> =>
      this.req('DELETE', `/api/sessions/${encodeURIComponent(sessionId)}`),
  };

  /**
   * **Text chat** with an agent over plain REST (`/api/v1/chat`) — same brain,
   * knowledge bases (RAG) and HTTP tools as a voice call, no audio. Build your
   * own chat bot/UI without running your own RAG pipeline. Chats settle as
   * `chat` calls in history and fire the same webhooks as voice.
   *
   * Protocol: omit `sessionId` on the first turn (a session is created), then
   * pass the returned id on every follow-up. A `TelenowError` with
   * `status === 410` means the session expired — resend the SAME message
   * WITHOUT `sessionId` to start fresh. `status === 409` ("turn in progress")
   * means a reply is still generating — wait, then retry. See `chatLoop` below
   * for a ready-made send loop that handles both.
   */
  readonly chat = {
    /** Send one user turn; returns the agent's full reply. */
    send: (r: ChatSendRequest): Promise<ChatReply> =>
      this.req<ChatReply>('POST', '/api/v1/chat', {
        agentId: r.agentId,
        identifier: r.identifier,
        input: r.input,
        sessionId: r.sessionId,
        variables: r.variables,
      }),
    /** Full user/assistant transcript of a chat session. */
    messages: (sessionId: string): Promise<ChatTranscript> =>
      this.req<ChatTranscript>('GET', `/api/v1/chat/${encodeURIComponent(sessionId)}/messages`),
    /** End a chat session (idempotent) — settles billing + triggers analysis now. */
    end: (sessionId: string): Promise<{ sessionId: string; ended: boolean }> =>
      this.req('POST', `/api/v1/chat/${encodeURIComponent(sessionId)}/end`),
  };

  readonly agents = {
    list: (): Promise<unknown> => this.req('GET', '/api/agents'),
    get: (id: string): Promise<unknown> => this.req('GET', `/api/agents/${encodeURIComponent(id)}`),
    create: (data: Record<string, unknown>): Promise<unknown> => this.req('POST', '/api/agents', data),
    update: (id: string, data: Record<string, unknown>): Promise<unknown> =>
      this.req('PUT', `/api/agents/${encodeURIComponent(id)}`, data),
  };

  readonly webhooks = {
    /** Verify the `X-VoiceAI-Signature: sha256=<hex>` header against the raw body. */
    verify: (rawBody: string | Uint8Array, signatureHeader: string, secret: string): Promise<boolean> =>
      verifyWebhook(rawBody, signatureHeader, secret),
  };
}

export interface ChatLoopOptions {
  agentId: string;
  /** Stable end-user id — kept identical for the whole conversation. */
  identifier: string;
  /** Context variables, re-sent each time a (fresh) session is created. */
  variables?: Record<string, string>;
  /** Max attempts per `send` before giving up on repeated 409/410. Default 5. */
  maxRetries?: number;
  /** Backoff before retrying after a 409 "turn in progress". Default 800 ms. */
  conflictDelayMs?: number;
}
/** A stateful chat conversation — holds one `sessionId` and self-heals. */
export interface ChatConversation {
  /** Current server session id, or null before the first reply / after a 410 reset. */
  readonly sessionId: string | null;
  /** Send a user turn. Auto-restarts on 410, waits out 409. Returns the reply. */
  send(input: string): Promise<ChatReply>;
  /** Full transcript so far (empty before the first turn). */
  messages(): Promise<ChatTranscript>;
  /** End the conversation (no-op if it never started). */
  end(): Promise<void>;
}

/**
 * Stateful wrapper over `tn.chat` that implements the chat send-loop for you:
 * it holds one `sessionId`, restarts transparently on `410 SESSION_EXPIRED`
 * (re-sending `variables` on the fresh session), and backs off + retries on
 * `409` "turn in progress". Keep one `ChatConversation` per end user.
 *
 * ```ts
 * const convo = chatLoop(tn, { agentId, identifier: 'user-42', variables: { plan: 'Pro' } });
 * const a = await convo.send('Hello!');          // turn 1
 * const b = await convo.send('What are your hours?'); // turn 2 (or a transparent restart)
 * await convo.end();
 * ```
 */
export function chatLoop(tn: Telenow, opts: ChatLoopOptions): ChatConversation {
  let sessionId: string | null = null;
  const maxRetries = opts.maxRetries ?? 5;
  const conflictDelayMs = opts.conflictDelayMs ?? 800;
  const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
  return {
    get sessionId() {
      return sessionId;
    },
    async send(input: string): Promise<ChatReply> {
      let lastErr: unknown;
      for (let attempt = 0; attempt < maxRetries; attempt++) {
        try {
          const reply = await tn.chat.send({
            agentId: opts.agentId,
            identifier: opts.identifier,
            input,
            sessionId: sessionId ?? undefined,
            // Variables are honored only on a session's first message.
            variables: sessionId ? undefined : opts.variables,
          });
          sessionId = reply.sessionId;
          return reply;
        } catch (e) {
          lastErr = e;
          if (e instanceof TelenowError && e.status === 410) {
            sessionId = null; // expired → recreate on the next attempt
            continue;
          }
          if (e instanceof TelenowError && e.status === 409) {
            await sleep(conflictDelayMs); // turn still generating → wait
            continue;
          }
          throw e; // anything else is a real error
        }
      }
      throw lastErr ?? new TelenowError('chat: gave up after repeated 409/410', 0);
    },
    async messages(): Promise<ChatTranscript> {
      if (!sessionId) return { sessionId: '', messages: [] };
      return tn.chat.messages(sessionId);
    },
    async end(): Promise<void> {
      if (sessionId) {
        await tn.chat.end(sessionId);
        sessionId = null;
      }
    },
  };
}

/** Constant-time compare of two equal-length hex strings. */
function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** Copy a Uint8Array into a fresh ArrayBuffer (satisfies BufferSource cleanly). */
function toArrayBuffer(u: Uint8Array): ArrayBuffer {
  const ab = new ArrayBuffer(u.byteLength);
  new Uint8Array(ab).set(u);
  return ab;
}

/** HMAC-SHA256 of `body` with `secret`, hex-encoded. */
async function hmacSha256Hex(secret: string, body: Uint8Array): Promise<string> {
  const key = await crypto.subtle.importKey(
    'raw',
    toArrayBuffer(new TextEncoder().encode(secret)),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign('HMAC', key, toArrayBuffer(body));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/** Verify a Telenow webhook signature (HMAC-SHA256, `sha256=` prefixed). */
export async function verifyWebhook(
  rawBody: string | Uint8Array,
  signatureHeader: string,
  secret: string,
): Promise<boolean> {
  if (!signatureHeader) return false;
  const provided = signatureHeader.startsWith('sha256=') ? signatureHeader.slice(7) : signatureHeader;
  const bodyBytes = typeof rawBody === 'string' ? new TextEncoder().encode(rawBody) : rawBody;
  const expected = await hmacSha256Hex(secret, bodyBytes);
  return timingSafeEqualHex(provided, expected);
}
