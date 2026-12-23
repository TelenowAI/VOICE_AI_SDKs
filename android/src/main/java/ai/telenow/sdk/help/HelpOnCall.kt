// The help on the screen, during one call: what is on the screen goes to the server, and the agent's wishes go to it.
//
//     to the server    page_can · page, in parts when it is long · page_outcome, after the list it changed · page_off
//     from it          page_may · page_act
//
// The server says first what the agent's owner allows (`page_may`). Before that nothing is read, and when it is nothing,
// the call is one like any other.
// Who makes it: `AgentHelp.kt`. Who calls it: `TelenowCall`, on its web socket.
package ai.telenow.sdk.help

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

/** `OFF`: this call has none of it, or not yet. `STOPPED`: by the user, until the call is over. */
enum class HelpState { OFF, ON, STOPPED }

/** More than this in one message is cut in two. */
private const val PART = 3500

/** No answer to `page_can` within this: say it again. */
private const val ANSWERS = 3000L // ms
private const val TRIES = 5

private const val NOT_ALLOWED = "The agent does not help on the screen in this call. Turn on \"Help in your mobile app\" in its Publish settings, and start the call with `appHelp: true`."
private const val NO_ANSWER = "The server does not answer about help on the screen. The call goes on without it."

/** Whole lines, so that the server puts them together with a line break. */
internal fun inParts(list: String): List<String> {
    val parts = mutableListOf<String>()
    for (line in list.split("\n")) {
        val last = parts.lastOrNull()
        if (last != null && last.length + line.length < PART) parts[parts.lastIndex] = "$last\n$line" else parts += line
    }
    return parts
}

internal class HelpOnCall(
    private val screen: Screen,
    private val scope: CoroutineScope,
    /** To the server. What cannot be sent is lost: [listens] says it again. */
    private val send: (JSONObject) -> Unit,
    private val onState: (HelpState) -> Unit,
    private val warn: (String) -> Unit = {},
) {
    var state = HelpState.OFF
        private set
    private var asking: Job? = null
    private var over = false

    /** The server listens now, or again after the line was lost: it may not have heard what was said before. */
    fun listens() {
        if (over) return
        if (state == HelpState.STOPPED) return send(said("page_off"))
        asking?.cancel()
        asking = scope.launch {
            repeat(TRIES) {
                send(said("page_can").put("can", JSONArray(screen.can)).put("stays", true).put("app", true))
                delay(ANSWERS)
            }
            warn(NO_ANSWER)
        }
    }

    fun hear(message: JSONObject) {
        if (over) return
        when (message.optString("event")) {
            "page_may" -> {
                asking?.cancel()
                if (state == HelpState.STOPPED) return
                val said = message.optJSONArray("may")?.let { all -> (0 until all.length()).map(all::opt) } ?: emptyList()
                val may = HELPS.filter { it in said }
                if (may.isEmpty()) {
                    warn(NOT_ALLOWED)
                    screen.end()
                    return becomes(HelpState.OFF)
                }
                screen.begin(may, ::tell)
                becomes(HelpState.ON)
            }
            "page_act" -> screen.act(message.optJSONObject("action") ?: return) { outcome ->
                if (!over) send(said("page_outcome").put("n", message.opt("n")).put("ok", outcome.ok).put("message", outcome.message))
            }
        }
    }

    private fun tell(list: String) {
        val parts = inParts(list)
        parts.forEachIndexed { at, part ->
            val page = said("page").put("page", part)
            send(if (at < parts.lastIndex) page.put("more", true) else page)
        }
    }

    /** By the user. It holds until the call is over. */
    fun stop() {
        if (over || state != HelpState.ON) return
        screen.end()
        becomes(HelpState.STOPPED)
        send(said("page_off"))
    }

    fun ended() {
        if (over) return
        over = true
        asking?.cancel()
        screen.end()
        becomes(HelpState.OFF)
    }

    private fun becomes(next: HelpState) {
        if (state == next) return
        state = next
        onState(next)
    }
}

private fun said(event: String) = JSONObject().put("event", event)
