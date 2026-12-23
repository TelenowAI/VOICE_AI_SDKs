// What the agent may ask of the screen, and what is answered. The Telenow server speaks in the same words, and so do the
// other SDKs. An app runs no code that comes from outside, so these are all.
package ai.telenow.sdk.help

internal val HELPS = listOf("show", "scroll", "fill", "select", "click", "open")

/** [message], for the agent: what happened, or why not and what to do instead. */
internal data class Outcome(val ok: Boolean, val message: String)

/** Said to the agent. */
internal class Refused(override val message: String) : Exception(message)

private val SPACES = Regex("[\\s\\p{Z}]+")
private val MARKS = Regex("[\"\\[\\]]")

/** One line, and nothing in it that looks like a line of our own list: the words are the app's, not ours. */
internal fun plain(text: CharSequence?, longest: Int = 80): String {
    val line = (text ?: "").replace(SPACES, " ").trim().replace(MARKS, "'")
    return if (line.length > longest) line.take(longest - 1).trimEnd { it.isHighSurrogate() } + "…" else line
}

/**
 * What a field says after the agent has written [wanted] into it, for the agent. `null`: it kept what it said [before], and
 * what the user typed there is not told.
 */
internal fun taken(before: String, now: String, wanted: String): String? {
    fun core(text: String) = text.filter { it.isLetterOrDigit() }.lowercase()
    val asked = core(wanted)
    return if (now == before && now != wanted && (asked.isEmpty() || asked !in core(now))) null else now
}
