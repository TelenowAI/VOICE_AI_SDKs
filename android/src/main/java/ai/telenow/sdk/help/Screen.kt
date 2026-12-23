// The screen as the agent knows it: what is on it, as a short list, and what may be done there.
//
//     Screen: Book a visit
//     # Your details
//     e1 field "Full name" empty
//     e2 choice "Doctor" empty: Dr Rao | Dr Iyer
//     e3 button "Book"
//     Other screens:
//     - "My bookings" (only after logging in): your visits, and how to cancel one
//
// A name stays with its part as long as that is there and says the same, and is never given to another one: an answer that
// comes late cannot hit the wrong thing. What the user typed is never in the list, only whether a field is empty.
//
// No views in here, so that it runs in a plain test. Not in here: how a screen is read (`ViewReader.kt`, `ComposeReader.kt`),
// the call (`HelpOnCall.kt`), the ring (`AgentHelp.kt`). All of it runs on the main thread.
package ai.telenow.sdk.help

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** A place on the screen of the phone, in pixels. */
internal data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    val width get() = right - left
    val height get() = bottom - top
    val middle get() = (top + bottom) / 2

    fun holds(x: Float, y: Float) = x >= left && x < right && y >= top && y < bottom
    fun and(other: Box) = Box(max(left, other.left), max(top, other.top), min(right, other.right), min(bottom, other.bottom))
    val isThere get() = width > 1 && height > 1
}

/** A part of the app that scrolls. */
internal interface Area {
    /** The same as long as it is there. */
    val key: String
    val box: Box

    /** It goes from side to side. */
    val sideways: Boolean

    /** It draws what is far away only when that comes near: the list cannot tell of it. */
    val lazy: Boolean

    /** There is more this way. */
    fun more(ahead: Boolean): Boolean
    fun scroll(by: Float)
    fun scrollToEnd(ahead: Boolean)
}

internal enum class Kind(val word: String) { HEADING("heading"), MESSAGE("message"), FIELD("field"), BOX("box"), CHOICE("choice"), BUTTON("button") }

internal class Part(
    /** The same as long as it is there. */
    val key: String,
    val kind: Kind,
    val label: String,
    val box: Box,
    /** `required`, `empty`, `ticked` …: what the agent is told of it. */
    val state: List<String> = emptyList(),
    val options: List<String>? = null,
    /** Only the user fills this in. */
    val isPrivate: Boolean = false,
    val isDisabled: Boolean = false,
    /** What it scrolls in, from the outside in. */
    val areas: List<Area> = emptyList(),
    val press: (() -> Unit)? = null,
    /** Takes it over and gives back what it says then, or refuses. */
    val fill: (suspend (String) -> String?)? = null,
) {
    /** As the agent calls it. */
    val name get() = "\"${plain(label)}\""
}

/** Another screen the agent may open. */
data class AppScreen(
    /** As users know it. */
    val name: String,
    /** What it is for. */
    val about: String? = null,
    /** Only after the user has logged in. */
    val login: Boolean = false,
)

/** [here]: the screen the user is on, if it has a name. */
internal class Seen(val here: String? = null, val parts: List<Part> = emptyList())

/** The app around the screen. */
internal interface AroundScreen {
    /** The help begins, and [look] is called from now on. */
    fun begins()
    fun ends()

    val screens: List<AppScreen>
    val open: ((String) -> Unit)?

    /** The app is in front of the user now. */
    val inFront: Boolean

    /** The lowest line that the keyboard leaves free. */
    val bottom: Float

    /** How many pixels a `dp` has. */
    val density: Float
    fun hideKeyboard()

    /** What is to be seen or could be scrolled to now. */
    fun look(): Seen

    /** Around this part for a while; `null`: away with it. */
    fun ring(part: Part?)
}

/** More than this no agent needs at once, and every line is read again at every answer. */
private const val MOST = 100
private const val MOST_OPTIONS = 15

/** The app is left to finish: this long without a change … */
private const val QUIET = 250L // ms

/** … but one that never rests is read all the same. */
private const val AT_LATEST = 1500L // ms

/** Long enough for the app to take something and draw itself anew. */
private const val SETTLED = 150L // ms
/** A long list glides this long until its end at most. */
private const val GLIDES = 1500L // ms

/** A new screen has come within this, or it did not open. */
private const val OPENS = 2500L // ms

/** Another screen than the wanted one that stays this long is where the app leads. */
private const val ELSEWHERE = 500L // ms
private const val EDGE = 60f // dp

private val NO = Regex("^(no|false|off|0|untick|uncheck)$", RegexOption.IGNORE_CASE)

private fun same(text: String) = plain(text, 200).lowercase()
private fun isIt(here: String?, screen: AppScreen) = here != null && same(here) == same(screen.name)

internal class Screen(private val app: AroundScreen, private val scope: CoroutineScope) {
    private val names = HashMap<String, String>()
    private val listed = HashMap<String, String>()
    private var last = 0
    private var told = ""
    private var onChange: ((String) -> Unit)? = null
    private var may = emptyList<String>()
    private var resting: Job? = null
    private var latest: Job? = null

    /** One after the other: two answers at once would get into each other's way. */
    private var busy: Job? = null

    /** What this app can do, whatever the agent's owner allows. */
    val can get() = HELPS.filter { it != "open" || (app.open != null && app.screens.isNotEmpty()) }

    /** From now on it is read, and [onChange] hears of every other list. Before, and after [end], nobody reads it. */
    fun begin(may: List<String>, onChange: (String) -> Unit) {
        this.may = may
        this.onChange = onChange
        told = ""
        app.begins()
        next { tell() }
    }

    fun end() {
        if (onChange == null) return
        may = emptyList()
        onChange = null
        rested()
        app.ring(null)
        app.ends()
    }

    private fun next(work: suspend () -> Unit): Job {
        val before = busy
        return scope.launch {
            before?.join()
            work()
        }.also { busy = it }
    }

    /** Something on the screen is new, gone, or says something else. */
    fun changed() {
        if (onChange == null) return
        resting?.cancel()
        resting = after(QUIET)
        if (latest == null) latest = after(AT_LATEST)
    }

    private fun after(ms: Long) = scope.launch {
        delay(ms)
        // Not while an action is under way: it says itself how the screen is afterwards.
        next { tell() }
        rested()
    }

    private fun rested() {
        resting?.cancel()
        latest?.cancel()
        resting = null
        latest = null
    }

    private fun tell() {
        if (onChange == null) return
        val before = told
        val now = read()
        if (now != before) onChange?.invoke(now)
    }

    /** [then]: with the outcome, after the list if that is another one now. */
    fun act(action: JSONObject, then: (Outcome) -> Unit): Job = next {
        val outcome = try {
            if (onChange == null) throw Refused("The user has turned help on the screen off.")
            if (!app.inFront) throw Refused("The app is in the background now, and the user does not see it. Ask them to open it again.")
            if (told.isEmpty()) tell()
            carryOut(action)
        } catch (why: Refused) {
            Outcome(false, why.message)
        } catch (over: CancellationException) {
            throw over
        } catch (oops: Throwable) { oops.printStackTrace(System.out)
            Outcome(false, "The app did not allow that.")
        }
        tell()
        then(outcome)
    }

    // The list

    /** Looks at the screen anew. */
    fun read(): String {
        val seen = app.look()
        val all = inOrder(seen.parts, 0)
        val shown = if (all.size > MOST) nearest(all, app.bottom) else all
        listed.clear()
        val lines = mutableListOf("Screen: ${plain(seen.here ?: "of the app", 120)}")
        for (part in shown) {
            lines += when (part.kind) {
                Kind.HEADING -> "# ${plain(part.label)}"
                Kind.MESSAGE -> "! ${plain(part.label, 160)}"
                else -> "${nameOf(part)} ${part.kind.word} ${part.name}${stateOf(part)}"
            }
        }
        // Of what is gone for good no name is kept.
        if (names.size > 1000) names.values.retainAll(listed.keys)
        val left = all.size - shown.size
        if (left > 0) {
            lines += "($left more further away: scroll to see them)"
        } else if (areasOf(seen.parts).any { it.lazy && !it.sideways && it.more(true) }) {
            lines += "(there may be more further down: scroll to see it)"
        }
        told = (lines + others(seen.here)).joinToString("\n")
        return told
    }

    private fun nameOf(part: Part): String {
        val name = names.getOrPut(part.key) { "e${++last}" }
        listed[name] = part.key
        return name
    }

    private fun others(here: String?): List<String> {
        if ("open" !in may || app.open == null) return emptyList()
        val others = app.screens.filter { !isIt(here, it) }
        if (others.isEmpty()) return emptyList()
        return listOf("Other screens:") + others.map { one ->
            "- \"${plain(one.name)}\"${if (one.login) " (only after logging in)" else ""}${one.about?.let { ": ${plain(it, 200)}" } ?: ""}"
        }
    }

    private fun find(name: Any?): Part {
        val key = listed[name] ?: throw Refused("There is no ${plain(name as? String, 20)} on the screen. Use a name from the latest list.")
        return again(key) ?: throw Refused("$name is no longer on the screen. Use a name from the latest list.")
    }

    /** The same part, as it is and where it is now. */
    private fun again(key: String) = app.look().parts.firstOrNull { it.key == key }

    // The hands

    private fun need(help: String) {
        if (help !in may) throw Refused("This app does not allow '$help'. Tell the user how to do it themself.")
    }

    private suspend fun carryOut(action: JSONObject): Outcome {
        when (action.opt("do")) {
            "show" -> {
                need("show")
                val part = find(action.opt("id"))
                point(part)
                return Outcome(true, "The user sees a ring around ${part.name}.")
            }
            "scroll" -> {
                need("scroll")
                return Outcome(true, scroll(action.optString("to"), if (action.opt("id") is String) find(action.opt("id")) else null))
            }
            "fill" -> {
                need("fill")
                val fields = action.optJSONArray("fields")
                if (fields == null || fields.length() == 0) throw Refused("No field was named.")
                // One that fails does not stop the others: the agent asks again for that one only.
                val said = mutableListOf<String>()
                var ok = true
                for (i in 0 until fields.length()) {
                    try {
                        val field = fields.optJSONObject(i) ?: JSONObject()
                        said += fill(find(field.opt("id")), field.optString("text"))
                    } catch (why: Refused) {
                        ok = false
                        said += why.message
                    }
                }
                return Outcome(ok, said.joinToString(" "))
            }
            "select" -> {
                need("select")
                return Outcome(true, choose(find(action.opt("id")), action.optString("option")))
            }
            "click" -> {
                need("click")
                val part = find(action.opt("id"))
                usable(part)
                if (part.isPrivate) throw Refused("${part.name} is for the user alone.")
                if (part.press == null) throw Refused("${part.name} cannot be pressed.")
                point(part)
                still(part).press?.invoke()
                delay(SETTLED)
                return Outcome(true, "${part.name} was pressed.")
            }
            "open" -> {
                need("open")
                return Outcome(true, open(action.optString("page")))
            }
            else -> throw Refused("There is no such action.")
        }
    }

    /** It has been scrolled to: what was taken hold of before may be another one now. */
    private fun still(part: Part) = again(part.key) ?: throw Refused("${part.name} is no longer on the screen. Use a name from the latest list.")

    private suspend fun fill(part: Part, text: String): String {
        writable(part)
        if (part.kind == Kind.CHOICE) return choose(part, text)
        if (part.fill == null) throw Refused("${part.name} is not a field that can be filled. Try to press it.")
        point(part)
        if (part.kind == Kind.BOX) {
            val on = !NO.matches(text.trim())
            val now = still(part).fill?.invoke(if (on) "on" else "off")
            if ((now == "on") != on) throw Refused("${part.name} did not change.")
            return "${part.name} is ${if (on) "ticked" else "not ticked"}."
        }
        val now = still(part).fill?.invoke(text)
        if (now == null || (now.isEmpty() && text.isNotEmpty())) throw Refused("${part.name} did not take that. It may need another format.")
        // A date or a phone number may be written another way than it was said. That is fine, but the agent should know.
        return if (now == text) "${part.name} is filled in." else "${part.name} now says '${plain(now)}'."
    }

    private suspend fun choose(part: Part, wanted: String): String {
        writable(part)
        val options = part.options
        if (options == null || part.fill == null) throw Refused("${part.name} is no plain list. Press it, then press what is wanted in the new list.")
        val option = options.firstOrNull { same(it) == same(wanted) }
            ?: options.filter { same(wanted).isNotEmpty() && same(it).startsWith(same(wanted)) }.singleOrNull()
            ?: throw Refused("${part.name} has no '${plain(wanted, 40)}'. It has: ${options.take(40).joinToString(" | ") { plain(it, 40) }}")
        point(part)
        if (still(part).fill?.invoke(option) != option) throw Refused("${part.name} did not keep '${plain(option, 40)}'.")
        return "${part.name} is now '${plain(option, 40)}'."
    }

    private suspend fun open(name: String): String {
        val open = app.open
        val wanted = app.screens.firstOrNull { same(it.name) == same(name) }
        if (open == null || wanted == null) throw Refused("The app has no screen '${plain(name, 60)}'. Use a name from \"Other screens\".")
        val from = app.look().here
        if (isIt(from, wanted)) return "\"${plain(wanted.name)}\" is open already."
        open(wanted.name)
        // An app that does not name its screens cannot say when the new one is there.
        var other = 0L
        var gone = 0L
        while (from != null && gone < OPENS) {
            val now = app.look().here
            if (isIt(now, wanted)) {
                delay(SETTLED)
                return "\"${plain(wanted.name)}\" is open."
            }
            // Another one, for example the login: it may only be on the way to the one that is wanted.
            other = if (now == from) 0 else other + 50
            if (other > ELSEWHERE) break
            delay(50)
            gone += 50
        }
        delay(SETTLED)
        val now = app.look().here
        return when {
            isIt(now, wanted) -> "\"${plain(wanted.name)}\" is open."
            now != null -> "The app has opened \"${plain(now)}\" instead."
            else -> "The app was asked to open \"${plain(wanted.name)}\"."
        }
    }

    /** Brings it to where the user sees it, and puts the ring around it. */
    private suspend fun point(part: Part) {
        if ("show" !in may) return
        bringIntoView(part)
        app.ring(again(part.key) ?: part)
    }

    private suspend fun bringIntoView(part: Part) {
        for (level in part.areas.indices.reversed()) {
            val now = again(part.key) ?: return
            val area = now.areas.getOrNull(level) ?: return
            val sideways = area.sideways
            val begins = if (sideways) now.box.left else now.box.top
            val long = if (sideways) now.box.width else now.box.height
            val first = if (sideways) area.box.left else area.box.top
            val end = if (sideways) area.box.right else min(area.box.bottom, app.bottom)
            val free = end - first
            val margin = if (sideways) 0f else min(EDGE * app.density, free / 5)
            if (free <= 0 || (begins >= first + margin && begins + long <= end - margin)) continue
            val by = begins - first - max(0f, (free - long) / 2)
            if (abs(by) < 2 || !area.more(by > 0)) continue
            area.scroll(by)
            rests(part.key)
        }
        again(part.key)?.let { if (it.box.bottom > app.bottom) app.hideKeyboard() }
    }

    /** A list that glides has arrived once it stands still. */
    private suspend fun rests(key: String) {
        var was: Box? = null
        repeat(20) {
            delay(60)
            val now = again(key)?.box
            if (now == null || now == was) return
            was = now
        }
    }

    private suspend fun scroll(to: String, part: Part?): String {
        fun goes(area: Area) = !area.sideways && (area.more(true) || area.more(false))
        // The largest that is seen, if none is named.
        val area = (if (part != null) part.areas.lastOrNull(::goes) else areasOf(app.look().parts).filter(::goes).maxByOrNull { it.box.width * it.box.height })
            ?: throw Refused("Nothing scrolls here: all of it is on the screen.")
        if (to !in listOf("up", "down", "top", "bottom")) throw Refused("Scroll 'up', 'down', 'top' or 'bottom'.")
        val ahead = to == "down" || to == "bottom"
        val end = if (ahead) "bottom" else "top"
        if (!area.more(ahead)) return "Already at the $end."
        if (to == end) area.scrollToEnd(ahead) else area.scroll((if (ahead) 0.8f else -0.8f) * area.box.height)
        // A long list draws the rest only as it comes into view.
        delay(2 * SETTLED)
        var gone = 0L
        while (to == end && area.more(ahead) && gone < GLIDES) {
            delay(50)
            gone += 50
        }
        return if (area.more(ahead)) "Scrolled ${if (ahead) "down" else "up"}." else "Scrolled to the $end."
    }
}

private fun areasOf(parts: List<Part>) = parts.flatMap { it.areas }.distinctBy { it.key }

private fun usable(part: Part) {
    if (part.isDisabled) throw Refused("${part.name} is disabled now. Something else may have to be done first.")
}

private fun writable(part: Part) {
    usable(part)
    if (part.isPrivate) throw Refused("${part.name} is private: ask the user to fill it in themself, and do not ask them to say it.")
}

private fun stateOf(part: Part): String {
    val says = part.state + (if (part.isPrivate) listOf("only the user fills this in") else emptyList()) + (if (part.isDisabled) listOf("disabled") else emptyList())
    val state = if (says.isEmpty()) "" else " " + says.joinToString(", ")
    val options = part.options
    if (options == null || part.isPrivate) return state
    val more = if (options.size > MOST_OPTIONS) " | … ${options.size - MOST_OPTIONS} more" else ""
    return "$state: ${options.take(MOST_OPTIONS).joinToString(" | ") { plain(it, 40) }}$more"
}

/** As one reads: line by line, and what scrolls in one piece, also the end of it that is far below. */
private fun inOrder(all: List<Part>, level: Int): List<Part> {
    class Piece(val box: Box, val scrolls: Boolean) { val all = mutableListOf<Part>() }
    val pieces = mutableListOf<Piece>()
    val places = HashMap<String, Piece>()
    for (one in all) {
        val area = one.areas.getOrNull(level)
        val piece = places[area?.key] ?: Piece(area?.box ?: one.box, area != null).also {
            pieces += it
            if (area != null) places[area.key] = it
        }
        piece.all += one
    }
    val rows = mutableListOf<MutableList<Piece>>()
    for (one in pieces.sortedBy { it.box.top }) {
        val first = rows.lastOrNull()?.first()
        if (first != null && one.box.middle < first.box.bottom) rows.last() += one else rows += mutableListOf(one)
    }
    return rows.flatMap { row -> row.sortedBy { it.box.left } }.flatMap { if (it.scrolls) inOrder(it.all, level + 1) else it.all }
}

/** On a very long screen: what is closest to what the user sees, in its own order. */
private fun nearest(all: List<Part>, bottom: Float): List<Part> {
    val kept = all.indices.sortedBy { abs(all[it].box.middle - bottom / 2) }.take(MOST).toSet()
    return all.filterIndexed { at, _ -> at in kept }
}
