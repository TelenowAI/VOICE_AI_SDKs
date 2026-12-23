// ai.telenow.sdk — Android voice client.
//
// The session, the web socket and its return after a lost line, the transcript. The sound is in `Sound.kt`, the help on the
// screen in `help/`.
package ai.telenow.sdk

import ai.telenow.sdk.help.HelpOnCall
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.Executor
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit

enum class CallState { IDLE, CONNECTING, LIVE, RECONNECTING, ENDED, ERROR }

data class TelenowCallOptions(
    val token: String? = null,
    val publicSlug: String? = null,
    val baseUrl: String = "https://api.telenow.ai",
    val variables: Map<String, String>? = null,
    /** "mulaw" (8 kHz, works with the current server) or "pcm16" (16 kHz HD). */
    val uplinkEncoding: String = "mulaw",
    /**
     * Pre-initialized session (from your backend calling init-web-call with an
     * org API key). When both are set, the SDK skips session init entirely —
     * no token/publicSlug needed on the device.
     */
    val sessionId: String? = null,
    val websocketUrl: String? = null,
    /**
     * The app has an `AgentHelp`, and the agent may help on its screens: as far as its owner allows it, in the agent's Publish
     * settings under "Help in your mobile app". For a call this SDK starts with a `token`; when your backend starts it, it says
     * so there (`appHelp: true`, and `app` with [TelenowCall.thisApp]). Never on a public link (`publicSlug`).
     */
    val appHelp: Boolean = false,
)

/** Why a call could not begin. [message] is for you, not for the user. */
class TelenowException(val reason: Reason, message: String) : Exception(message) {
    enum class Reason {
        /** The call was given no session, no token and no public link. */
        NO_CREDENTIALS,

        /** The server did not start the call, or was not reached. */
        NO_SESSION,

        /** The app may not use the microphone, or another one has it. */
        NO_MICROPHONE,
    }
}

/** How long to wait before each new try, up to about half a minute in all. */
private class Reconnector(
    val maxAttempts: Int = 6,
    val baseMs: Double = 500.0,
    val maxMs: Double = 10000.0,
    val jitter: Double = 0.3,
) {
    var attempt = 0
    fun reset() { attempt = 0 }
    fun next(rand: Double): Double? {
        if (attempt >= maxAttempts) return null
        val exp = minOf(maxMs, baseMs * Math.pow(2.0, attempt.toDouble()))
        val factor = 1 - jitter + rand * 2 * jitter
        attempt++
        return exp * factor
    }
}

/** The web socket of a call; in a test, what stands in for it. */
internal interface Line {
    fun send(text: String)

    /** Says this last, and hangs up. */
    fun close(saying: String?)
}

/** Who hears a [Line]: each message, and `null` when it is lost. */
internal typealias Ear = (String?) -> Unit

private class Socket(http: OkHttpClient, url: String, ear: Ear) : Line {
    private val socket = http.newWebSocket(
        Request.Builder().url(url).build(),
        object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) = ear(text)
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = ear(null)
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(1000, null)
                ear(null)
            }
        },
    )

    // What is sent before the line stands waits for it.
    override fun send(text: String) { socket.send(text) }
    override fun close(saying: String?) {
        if (saying == null) return socket.cancel()
        socket.send(saying)
        socket.close(1000, null)
    }
}

/** All of the agent's voice is played at this rate. */
private const val PLAYBACK_RATE = 24000

private const val STOP = """{"event":"stop"}"""
private val JSON = "application/json".toMediaType()

/**
 * One call. Its methods may be called from any thread; [onState], [onTranscript] and [onError] are called on the main one.
 *
 * The app asks the user for the microphone (`RECORD_AUDIO`) before [start].
 */
class TelenowCall internal constructor(
    private val options: TelenowCallOptions,
    private val sound: Sound?,
    private val main: Executor,
    private val app: Map<String, String>? = null,
    connect: ((String, Ear) -> Line)?,
) {
    constructor(context: Context, options: TelenowCallOptions) :
        this(
            options,
            Sound(context.applicationContext),
            Handler(Looper.getMainLooper()).let { main -> Executor { main.post(it) } },
            if (options.appHelp) thisApp(context) else null,
            null,
        )

    companion object {
        /**
         * Which app this is, as its owner sees it among the agent's connected apps: for `app` when your own backend starts
         * the call. One that this SDK starts with `appHelp` says it by itself.
         */
        @JvmStatic
        fun thisApp(context: Context): Map<String, String>? = ai.telenow.sdk.thisApp(context)
    }

    var onState: ((CallState) -> Unit)? = null
    var onTranscript: ((role: String, text: String) -> Unit)? = null

    /** Why the call could not begin; [onState] hears `ERROR` with it. */
    var onError: ((TelenowException) -> Unit)? = null

    /** The pings notice a line that is lost without a word, as when a phone leaves the Wi-Fi. */
    private val http by lazy { OkHttpClient.Builder().pingInterval(5, TimeUnit.SECONDS).build() }
    private val connect = connect ?: { url, ear -> Socket(http, url, ear) }

    /** What the line says is dealt with in here, one after the other. Without a call it needs no thread. */
    private val queue = ScheduledThreadPoolExecutor(1) { work -> Thread(work, "telenow-call").apply { isDaemon = true } }.apply {
        setKeepAliveTime(5, TimeUnit.SECONDS)
        allowCoreThreadTimeOut(true)
        executeExistingDelayedTasksAfterShutdownPolicy = false
    }

    /** Only in the queue. */
    private val recon = Reconnector()
    private var sessionId = ""
    private var wsUrl = ""
    private var liveAnnounced = false

    /** This call has had a line before: the next one takes the same call up again. */
    private var begun = false

    /** From any thread, with [lock]. */
    private val lock = Any()
    private var line: Line? = null
    private var stopped = true

    /** Counts the calls: what is left of one that is over does not touch the next. */
    private var turn = 0

    /** The server hears what is said to it. */
    private var heard = false

    /** Only on the main thread. */
    private var help: HelpOnCall? = null
    private var maker: (() -> HelpOnCall)? = null

    fun start() {
        val turn = synchronized(lock) {
            if (!stopped) return
            stopped = false
            ++turn
        }
        tell(CallState.CONNECTING)
        queue.execute {
            try {
                val (id, url) = initSession()
                if (!isOn(turn)) return@execute
                startSound()
                // The user may have hung up meanwhile: the microphone must not stay on.
                if (!isOn(turn)) return@execute sound?.stop() ?: Unit
                sessionId = id
                wsUrl = url
                begun = false
                recon.reset()
                openSocket()
            } catch (why: TelenowException) {
                sound?.stop()
                if (!take(turn)) return@execute
                main.execute { onError?.invoke(why) }
                tell(CallState.ERROR)
            }
        }
    }

    /** The agent does not hear the user for now. */
    fun setMuted(m: Boolean) { sound?.muted = m }

    fun stop() {
        if (!take(null)) return
        // Without it the server would take this for a lost line, and wait for us.
        hangUp(STOP)
        main.execute {
            help?.ended()
            help = null
        }
        // Not here: it waits for its threads, and one of them may be the caller's.
        queue.execute { if (isStopped) sound?.stop() }
        tell(CallState.ENDED)
    }

    fun sendText(text: String) {
        send(JSONObject().put("event", "text").put("text", text).put("chat", true))
    }

    // Help on the screen (`AgentHelp`), on the main thread

    /** [make]: for each call anew. Gives back what takes it off again. */
    internal fun attach(make: () -> HelpOnCall): () -> Unit {
        help?.ended()
        help = null
        maker = make
        listens()
        return {
            if (maker === make) {
                maker = null
                help?.ended()
                help = null
            }
        }
    }

    private fun listens() {
        if (!synchronized(lock) { heard }) return
        if (help == null) help = maker?.invoke()
        help?.listens()
    }

    /** About the screen, to the server. What cannot be sent now is lost. */
    internal fun sendHelp(message: JSONObject) {
        if (synchronized(lock) { heard }) send(message)
    }

    // The session

    private fun initSession(): Pair<String, String> {
        if (options.sessionId != null && options.websocketUrl != null) return options.sessionId to options.websocketUrl
        val base = options.baseUrl.trimEnd('/')
        val body = JSONObject().put("variables", JSONObject(options.variables ?: emptyMap<String, String>()))
        val request = Request.Builder()
        if (options.publicSlug != null) {
            request.url("$base/api/public/widget/${options.publicSlug}/session")
        } else if (options.token != null) {
            request.url("$base/api/sessions/init-web-call").header("Authorization", "Bearer ${options.token}")
            if (options.appHelp) body.put("appHelp", true).putOpt("app", app?.let { JSONObject(it) })
        } else {
            throw TelenowException(TelenowException.Reason.NO_CREDENTIALS, "Give the call a sessionId and a websocketUrl, a token or a publicSlug.")
        }
        fun no(why: String): Nothing = throw TelenowException(TelenowException.Reason.NO_SESSION, "The call could not be started: $why")
        val answer = try {
            val text = http.newCall(request.post(body.toString().toRequestBody(JSON)).build()).execute().use { it.body?.string() }
            JSONObject(text ?: "")
        } catch (why: IOException) {
            no("the server was not reached (${why.message}).")
        } catch (_: JSONException) {
            no("the server gave no answer that can be read. Is baseUrl right?")
        }
        val data = answer.optJSONObject("data")
        if (!answer.optBoolean("success") || data == null) no(answer.optString("error", "the server gave no reason."))
        if (data.isNull("websocketUrl")) no("this agent is set to WebRTC, which this SDK cannot do yet. Set it to WebSocket in its settings.")
        return data.getString("sessionId") to data.getString("websocketUrl")
    }

    private fun startSound() {
        val sound = sound ?: return
        val wide = options.uplinkEncoding == "pcm16"
        try {
            sound.play(PLAYBACK_RATE)
            sound.listen(if (wide) 16000 else 8000) { pcm ->
                val data = if (wide) pcm else Dsp.le16ToShorts(pcm).let { all -> ByteArray(all.size) { Dsp.linear16ToMulawByte(all[it]) } }
                send(JSONObject().put("event", "media").put("data", Base64.encodeToString(data, Base64.NO_WRAP)))
            }
        } catch (why: NoMicrophone) {
            throw TelenowException(TelenowException.Reason.NO_MICROPHONE, why.message ?: "")
        }
    }

    // The line, and a new one when it is lost

    private fun openSocket() {
        if (isStopped) return
        liveAnnounced = false
        lateinit var opened: Line
        val new = connect(wsUrl) { text -> queue.execute { hear(opened, text) } }
        opened = new
        // The server ends a call when its line is lost, unless the app says that it comes back.
        val start = JSONObject().put("event", "start").put("sessionId", sessionId).put("reconnectable", true)
        if (begun) start.put("resume", true)
        begun = true
        // Before anyone else may speak on it.
        new.send(start.toString())
        synchronized(lock) { line = new }
        if (isStopped) hangUp(STOP)
    }

    private fun hear(from: Line, text: String?) {
        if (synchronized(lock) { stopped || line !== from }) return
        if (text == null) return handleDrop()
        if (!liveAnnounced) {
            liveAnnounced = true
            recon.reset()
            tell(CallState.LIVE)
        }
        handle(try { JSONObject(text) } catch (_: JSONException) { return })
    }

    private fun handleDrop() {
        hangUp(null)
        val turn = synchronized(lock) { turn }
        val delay = recon.next(Math.random()) ?: return stop()
        tell(CallState.RECONNECTING)
        queue.schedule({ if (isOn(turn)) openSocket() }, delay.toLong(), TimeUnit.MILLISECONDS)
    }

    private fun hangUp(last: String?) {
        val was = synchronized(lock) {
            heard = false
            line.also { line = null }
        }
        was?.close(last)
    }

    private fun send(message: JSONObject) {
        synchronized(lock) { line }?.send(message.toString())
    }

    private fun handle(m: JSONObject) {
        when (m.optString("event")) {
            "media" -> {
                val bytes = try { Base64.decode(m.optString("data"), Base64.DEFAULT) } catch (_: IllegalArgumentException) { return }
                if (bytes.isEmpty()) return
                val pcm = if (m.optString("format", "mulaw") == "mulaw") {
                    ShortArray(bytes.size) { Dsp.mulawByteToPcm16(bytes[it].toInt() and 0xff) }
                } else {
                    Dsp.le16ToShorts(bytes)
                }
                sound?.say(Dsp.shortsToLe16(Dsp.resample(pcm, m.optInt("sampleRate", 8000), PLAYBACK_RATE)))
            }
            "clear" -> sound?.hush() // barge-in: drop queued agent audio immediately
            "ping" -> send(JSONObject().put("event", "pong").put("t", m.opt("t")))
            "transcript" -> main.execute { onTranscript?.invoke(m.optString("role"), m.optString("text")) }
            "connected" -> {
                synchronized(lock) { heard = line != null }
                main.execute(::listens)
            }
            "page_may", "page_act" -> main.execute { help?.hear(m) }
            "session_end" -> stop()
        }
    }

    // Small things

    private val isStopped get() = synchronized(lock) { stopped }

    private fun isOn(turn: Int) = synchronized(lock) { !stopped && this.turn == turn }

    /** Ends this call, or the one that is on. `false`: it was over already. */
    private fun take(turn: Int?) = synchronized(lock) {
        if (stopped || (turn != null && turn != this.turn)) return@synchronized false
        stopped = true
        true
    }

    private fun tell(state: CallState) = main.execute { onState?.invoke(state) }
}
