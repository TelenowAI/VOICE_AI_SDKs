// TelenowSDK — iOS/macOS voice client, with auto-reconnect.
//
// The session, the web socket and its return after a lost line, the transcript. It compiles everywhere, so that it is
// tested without a phone. The sound is in `Sound.swift`, for iPhones only.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum CallState: String { case idle, connecting, live, reconnecting, ended, error }

public struct TelenowCallOptions {
    public var token: String?
    public var publicSlug: String?
    public var baseURL: String
    public var variables: [String: String]?
    public var uplinkEncoding: String
    /// Pre-initialized session (your backend called init-web-call with an org
    /// API key). When both are set the SDK skips session init — no token or
    /// publicSlug needed on the device.
    public var sessionId: String?
    public var websocketUrl: String?
    /// Route the mic through Apple's Voice-Processing I/O unit (AEC + NS + AGC).
    /// On by default: without it a speakerphone call feeds the agent's own TTS
    /// back into the tap and the agent transcribes and interrupts itself. Turn it
    /// off only when you are doing your own echo cancellation upstream.
    public var voiceProcessing: Bool
    /// The app has an `AgentHelp`, and the agent may help on its screens: as far as its owner allows it, in the agent's Publish
    /// settings under "Help in your mobile app". For a call this SDK starts with a `token`; when your backend starts it, it says
    /// so there (`appHelp: true`, and `app` with `TelenowCall.thisApp`). Never on a public link (`publicSlug`).
    public var appHelp: Bool
    public init(
        token: String? = nil,
        publicSlug: String? = nil,
        baseURL: String = "https://api.telenow.ai",
        variables: [String: String]? = nil,
        uplinkEncoding: String = "mulaw",
        sessionId: String? = nil,
        websocketUrl: String? = nil,
        voiceProcessing: Bool = true,
        appHelp: Bool = false
    ) {
        self.appHelp = appHelp
        self.voiceProcessing = voiceProcessing
        self.token = token
        self.publicSlug = publicSlug
        self.baseURL = baseURL
        self.variables = variables
        self.uplinkEncoding = uplinkEncoding
        self.sessionId = sessionId
        self.websocketUrl = websocketUrl
    }
}

public enum TelenowError: LocalizedError {
    case missingCredentials, sessionInit(String), badURL
    /// The user does not let the app use the microphone. They can change it in the settings of the iPhone.
    case microphone

    public var errorDescription: String? {
        switch self {
        case .missingCredentials: return "Give the call a sessionId and a websocketUrl, a token or a publicSlug."
        case .sessionInit(let why): return "The call could not be started: \(why)"
        case .badURL: return "The address of the server is not right."
        case .microphone: return "The app may not use the microphone. The user can allow it in the settings of the phone."
        }
    }
}

struct SessionInfo { let sessionId: String; let websocketUrl: String }
private struct Envelope: Decodable {
    struct Session: Decodable { let sessionId: String; let websocketUrl: String? }
    let success: Bool?, data: Session?, error: String?
}

/// Exponential backoff with jitter (port of @telenow/client's Reconnector).
struct Reconnector {
    var attempt = 0
    var maxAttempts = 6
    var baseMs = 500.0
    var maxMs = 10000.0
    var jitter = 0.3
    mutating func reset() { attempt = 0 }
    mutating func next(rand: Double) -> Double? {
        if attempt >= maxAttempts { return nil }
        let exp = min(maxMs, baseMs * pow(2.0, Double(attempt)))
        let factor = 1 - jitter + rand * 2 * jitter
        attempt += 1
        return exp * factor
    }
}

/// The web socket of a call; in a test, what stands in for it.
protocol Line: AnyObject {
    func send(_ text: String)
    /// The next message; `nil`: the line is lost.
    func receive(_ then: @escaping (String?) -> Void)
    /// Says this last, and hangs up.
    func close(saying: String?)
}

#if canImport(Darwin)
private final class Socket: Line {
    private let task: URLSessionWebSocketTask
    init(_ session: URLSession, _ url: URL) {
        task = session.webSocketTask(with: url)
        task.resume()
    }
    func send(_ text: String) { task.send(.string(text)) { _ in } }
    func receive(_ then: @escaping (String?) -> Void) {
        task.receive { result in
            switch result {
            case .success(.string(let text)): then(text)
            case .success: then("")
            case .failure: then(nil)
            }
        }
    }
    func close(saying text: String?) {
        guard let text else { return task.cancel(with: .normalClosure, reason: nil) }
        task.send(.string(text)) { [task] _ in task.cancel(with: .normalClosure, reason: nil) }
    }
}

#else
/// Linux is for the tests only, and they bring their own.
private final class Socket: Line {
    init(_ session: URLSession, _ url: URL) {}
    func send(_ text: String) {}
    func receive(_ then: @escaping (String?) -> Void) { then(nil) }
    func close(saying: String?) {}
}
#endif

/// All of the agent's voice is played at this rate.
private let playRate = 24_000

/// One call. Its methods may be called from any thread; `onState` and `onTranscript` are called on the main one.
public final class TelenowCall {
    /// Which app this is, as its owner sees it among the agent's connected apps: for `app` when your own backend starts the
    /// call. One that this SDK starts with `appHelp` says it by itself.
    public static var thisApp: [String: String]? { TelenowSDK.thisApp }

    public var onState: ((CallState) -> Void)?
    public var onTranscript: ((_ role: String, _ text: String) -> Void)?

    private let options: TelenowCallOptions
    /// What the line says is dealt with in here, one after the other.
    private let queue: DispatchQueue
    private let urlSession: URLSession
    private let connect: (URL) -> Line

    /// Only in the queue.
    private var session: SessionInfo?
    private var recon = Reconnector()
    private var liveAnnounced = false
    /// This call has had a line before: the next one takes the same call up again.
    private var begun = false
    private let jitter = AdaptiveJitterBuffer()
    private var clock = 0.0

    /// From any thread, with the lock.
    private let lock = NSLock()
    private var line: Line?
    private var stopped = true
    /// The server hears what is said to it.
    private var heard = false

    /// Live context notes: the replies `sendContext` / `sendActivity` still owe (`LiveContext.swift`).
    private let replies = ContextReplies()
    @MainActor private var help: HelpOnCall?
    #if os(iOS)
    private let sound = Sound()
    #endif

    public convenience init(_ options: TelenowCallOptions) { self.init(options, connect: nil) }

    init(_ options: TelenowCallOptions, connect: ((URL) -> Line)?) {
        self.options = options
        let queue = DispatchQueue(label: "ai.telenow.call"), line = OperationQueue()
        line.underlyingQueue = queue
        line.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .default, delegate: nil, delegateQueue: line)
        self.queue = queue
        self.urlSession = session
        self.connect = connect ?? { Socket(session, $0) }
    }

    deinit { urlSession.finishTasksAndInvalidate() }

    /// Asks the user for the microphone, when the app has not done so yet. Throws when the call cannot begin.
    public func start() async throws {
        guard take(from: true, to: false) else { return }
        replies.restart()
        tell(.connecting)
        do {
            let info = try await initSession()
            #if os(iOS)
            guard await withCheckedContinuation({ done in Sound.mayListen { done.resume(returning: $0) } }) else { throw TelenowError.microphone }
            let wide = options.uplinkEncoding == "pcm16"
            try sound.start(playRate: Double(playRate), listenRate: wide ? 16_000 : 8_000, cleans: options.voiceProcessing) { [weak self] samples in
                let data = wide ? PCM.toLE16(samples) : Data(samples.map { PCM.linear16ToMulawByte($0) })
                self?.sendJSON(["event": "media", "data": data.base64EncodedString()])
            }
            // The user may have hung up while they were asked: the microphone must not stay on.
            if isStopped { return sound.stop() }
            #endif
            begin(info)
        } catch {
            #if os(iOS)
            sound.stop()
            #endif
            if take(from: false, to: true) { tell(.error) }
            throw error
        }
    }

    private func begin(_ info: SessionInfo) {
        queue.async {
            self.session = info
            self.begun = false
            self.recon.reset()
            self.openSocket()
        }
    }

    /// For a test on a simulator, which has nobody to allow the microphone.
    func startWithoutSound() {
        guard take(from: true, to: false), let id = options.sessionId, let url = options.websocketUrl else { return }
        replies.restart()
        begin(SessionInfo(sessionId: id, websocketUrl: url))
    }

    public func stop() {
        guard take(from: false, to: true) else { return }
        replies.stop()
        replies.failAll("call_ended")
        #if os(iOS)
        sound.stop()
        #endif
        onMain { self.help?.ended() }
        // Without it the server would take this for a lost line, and wait for us.
        hangUp(saying: "{\"event\":\"stop\"}")
        tell(.ended)
    }

    /// The agent does not hear the user for now.
    public func setMuted(_ muted: Bool) {
        #if os(iOS)
        sound.muted = muted
        #endif
    }

    public func send(text: String) {
        sendJSON(["event": "text", "text": text, "chat": true])
    }

    /// Tell the agent something it can't hear — what the user is looking at, what is in their
    /// cart — without it counting as something the user said. Silent unless `respond: .whenIdle`:
    /// the agent uses it from its next reply. The agent must accept notes from the caller's app (its
    /// `liveContext.acceptClientNotes` setting), and it is always told such notes are unverified.
    /// Returns when the agent will see it; throws a `TelenowContextError`.
    @discardableResult
    public func sendContext(_ text: String, key: String? = nil, respond: ContextRespond? = nil) async throws -> ContextDelivery {
        let frame = ContextReplies.noteFrame(text: text, key: key, respond: respond)
        return try await withCheckedThrowingContinuation { cont in
            // Sent inside the queue's lock: the wire's order is the replies' order.
            guard replies.awaitNote({ cont.resume(with: $0.mapError { $0 as Error }) }, send: { sendJSON(frame) }) else {
                cont.resume(throwing: TelenowContextError(reason: "not_connected"))
                return
            }
        }
    }

    /// "The user is still here, just busy": restarts the agent's silence check-in (or the clock of a
    /// wait the caller asked for), so it doesn't ask "are you still there?". Returns how long until
    /// the agent would speak up unprompted (ms), or nil when nothing is armed; throws a
    /// `TelenowContextError`. Call it from your own input handlers, at most about once per the
    /// interval it last returned.
    @discardableResult
    public func sendActivity() async throws -> Int? {
        try await withCheckedThrowingContinuation { cont in
            guard replies.awaitPing({ cont.resume(with: $0.mapError { $0 as Error }) }, send: { sendJSON(ContextReplies.activityFrame) }) else {
                cont.resume(throwing: TelenowContextError(reason: "not_connected"))
                return
            }
        }
    }

    // MARK: - Help on the screen (`AgentHelp`)

    /// Gives back what takes it off again.
    @MainActor
    func attach(_ help: HelpOnCall) -> () -> Void {
        self.help?.ended()
        self.help = help
        if isHeard { help.listens() }
        return { [weak self] in
            if self?.help === help { self?.help = nil }
            help.ended()
        }
    }

    /// About the screen, to the server. What cannot be sent now is lost.
    func sendHelp(_ message: [String: Any]) {
        if isHeard { sendJSON(message) }
    }

    // MARK: - Session init

    private func initSession() async throws -> SessionInfo {
        if let sid = options.sessionId, let wsUrl = options.websocketUrl {
            return SessionInfo(sessionId: sid, websocketUrl: wsUrl)
        }
        let base = options.baseURL.hasSuffix("/") ? String(options.baseURL.dropLast()) : options.baseURL
        var body: [String: Any] = ["variables": options.variables ?? [:]]
        let path: String
        if let slug = options.publicSlug {
            path = "/api/public/widget/\(slug)/session"
        } else if options.token != nil {
            path = "/api/sessions/init-web-call"
            if options.appHelp {
                body["appHelp"] = true
                body["app"] = TelenowCall.thisApp
            }
        } else {
            throw TelenowError.missingCredentials
        }
        guard let url = URL(string: base + path) else { throw TelenowError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if options.publicSlug == nil, let token = options.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, _) = try await urlSession.data(for: request)
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard env.success == true, let info = env.data else { throw TelenowError.sessionInit(env.error ?? "the server gave no reason") }
        guard let wsUrl = info.websocketUrl else {
            throw TelenowError.sessionInit("this agent is set to WebRTC, which this SDK cannot do yet. Set it to WebSocket in its settings.")
        }
        return SessionInfo(sessionId: info.sessionId, websocketUrl: wsUrl)
    }

    // MARK: - The line, and a new one when it is lost

    private func openSocket() {
        guard !isStopped, let info = session else { return }
        guard let url = URL(string: info.websocketUrl) else { return stop() }
        liveAnnounced = false
        let line = connect(url)
        lock.lock()
        self.line = line
        lock.unlock()
        // The server ends a call when its line is lost, unless the app says that it comes back.
        var start: [String: Any] = ["event": "start", "sessionId": info.sessionId, "reconnectable": true]
        if begun { start["resume"] = true }
        begun = true
        sendJSON(start)
        receive(line)
    }

    private func receive(_ line: Line) {
        line.receive { [weak self, queue] text in
            queue.async { [weak self] in
                guard let self, self.isOn(line) else { return }
                guard let text else { return self.handleDrop() }
                if !self.liveAnnounced {
                    self.liveAnnounced = true
                    self.recon.reset()
                    // The socket answered: live-context frames may go (always after `start`).
                    self.replies.setReady(true)
                    self.tell(.live)
                }
                if let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { self.handle(message) }
                self.receive(line)
            }
        }
    }

    private func handleDrop() {
        hangUp(saying: nil)
        // A reply to a frame sent on the dropped socket can no longer arrive.
        replies.setReady(false)
        replies.failAll("connection_lost")
        guard let delayMs = recon.next(rand: Double.random(in: 0...1)) else { return stop() }
        tell(.reconnecting)
        queue.asyncAfter(deadline: .now() + delayMs / 1000) { [weak self] in self?.openSocket() }
    }

    private func hangUp(saying last: String?) {
        lock.lock()
        let line = self.line
        self.line = nil
        heard = false
        lock.unlock()
        line?.close(saying: last)
    }

    /// Sends `obj` on the socket; `false` when there is none (or it does not serialise).
    @discardableResult
    private func sendJSON(_ obj: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: obj), let text = String(data: data, encoding: .utf8) else { return false }
        lock.lock()
        defer { lock.unlock() }
        line?.send(text)
        return line != nil
    }

    private func handle(_ m: [String: Any]) {
        if replies.handle(m) { return } // context_ack / context_rejected / activity_ack / activity_rejected
        switch m["event"] as? String {
        case "media":
            guard let b64 = m["data"] as? String, let bytes = Data(base64Encoded: b64) else { return }
            let fmt = (m["format"] as? String) ?? "mulaw"
            let rate = (m["sampleRate"] as? Int) ?? 8000
            let pcm = fmt == "mulaw" ? PCM.mulawToPCM16(bytes) : PCM.le16(bytes)
            if pcm.isEmpty { return }
            let decision = jitter.schedule(now: clock, frameDur: Double(pcm.count) / Double(rate), arrival: clock)
            clock = max(clock, decision.startAt)
            #if os(iOS)
            sound.say(PCM.resampleInt16(pcm, rate, playRate))
            #endif
        case "clear": // barge-in: drop queued agent audio immediately
            clock = 0
            jitter.reset()
            #if os(iOS)
            sound.hush()
            #endif
        case "ping": // echo for server-measured RTT (latency breakdown)
            sendJSON(["event": "pong", "t": m["t"] ?? 0])
        case "transcript":
            let role = (m["role"] as? String) ?? "", text = (m["text"] as? String) ?? ""
            onMain { self.onTranscript?(role, text) }
        case "connected":
            lock.lock()
            heard = true
            lock.unlock()
            onMain { if self.isHeard { self.help?.listens() } }
        case "page_may", "page_act":
            onMain { self.help?.hear(m) }
        case "session_end":
            stop()
        default:
            break
        }
    }

    // MARK: - Small things

    private var isStopped: Bool { with { stopped } }
    private var isHeard: Bool { with { heard } }
    private func isOn(_ line: Line) -> Bool { with { !stopped && self.line === line } }

    private func with<T>(_ read: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }

    /// `stopped`, from one to the other. `false`: it was that already.
    private func take(from: Bool, to: Bool) -> Bool {
        with {
            guard stopped == from else { return false }
            stopped = to
            return true
        }
    }

    private func tell(_ state: CallState) { onMain { self.onState?(state) } }

    private func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}
