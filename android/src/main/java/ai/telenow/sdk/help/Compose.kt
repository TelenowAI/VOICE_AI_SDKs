// The help on the screen for Compose. Fields, buttons, switches, lists and headings are seen without a word from you, as a
// screen reader sees them. Say the name of each screen, and what the agent must not know.
//
//     AgentHelpEffect(call, screens = listOf(AppScreen("Home"), AppScreen("My bookings")), open = { nav.navigate(it) })
//
//     Column(Modifier.agentScreen("Book a visit")) { … }
//
// How it is read: `ComposeReader.kt`.
package ai.telenow.sdk.help

import ai.telenow.sdk.TelenowCall
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.semantics

/**
 * Once in the app, beside its content: during [call] its agent sees the screen the user is on and helps there.
 *
 * @param call The call that is on, or about to start; `null` when there is none.
 * @param screens The screens the agent may open, by the names users know them by. Leave out what it must not open.
 * @param open Opens one of them, as your own menu does.
 * @param color Of the ring and the Stop button.
 * @param words The note in the user's language.
 * @param help Your own, when you want to show the note yourself: `AgentHelp` with `note = false`, its `onState` and `stop()`.
 */
@Composable
fun AgentHelpEffect(
    call: TelenowCall?,
    screens: List<AppScreen> = emptyList(),
    open: ((String) -> Unit)? = null,
    color: Color? = null,
    words: NoteWords = NoteWords(),
    help: AgentHelp? = null,
) {
    val used = help ?: remember { AgentHelp() }
    SideEffect {
        used.screens = screens
        used.open = open
        used.words = words
        if (color != null) used.color = color.toArgb()
    }
    DisposableEffect(used, call) {
        used.call = call
        onDispose { used.call = null }
    }
}

/** The name of this screen, as users know it. */
fun Modifier.agentScreen(name: String): Modifier = semantics { this[SCREEN] = name }

/** What the agent calls it. Without it: what a screen reader would say, or the words on it. */
fun Modifier.agentLabel(name: String): Modifier = semantics { this[LABEL] = name }

/** A message the agent should hear of, for example "Booked". */
fun Modifier.agentMessage(text: String): Modifier = semantics { this[MESSAGE] = text }

/** The agent does not know what is in here: another person's data, a balance, a chat. */
fun Modifier.agentPrivate(): Modifier = semantics { this[PRIVATE] = true }

/** For something to choose from that you have built yourself: the agent sees what there is, and chooses. */
fun Modifier.agentChoice(label: String, options: List<String>, value: String?, onChoose: ((String) -> Unit)?): Modifier =
    semantics { this[CHOICE] = Choice(label, options, { value }, onChoose) }

internal val SCREEN = SemanticsPropertyKey<String>("AgentScreen")
internal val LABEL = SemanticsPropertyKey<String>("AgentLabel")
internal val MESSAGE = SemanticsPropertyKey<String>("AgentMessage")
internal val PRIVATE = SemanticsPropertyKey<Boolean>("AgentPrivate")
internal val CHOICE = SemanticsPropertyKey<Choice>("AgentChoice")
