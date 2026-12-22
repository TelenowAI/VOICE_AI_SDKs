// What an app says of its own views: for what the agent cannot know from the outside. Everything here is optional.
// With Compose: `Compose.kt`.
@file:JvmName("AgentViews")

package ai.telenow.sdk.help

import ai.telenow.sdk.R
import android.view.View

enum class AgentRole { HEADING, MESSAGE }

/** What the agent calls it. Without it: what a screen reader would say, or the words on it. */
var View.agentLabel: String?
    get() = said?.label
    set(value) { says.label = value }

/** The agent does not know what is in here: another person's data, a balance, a chat. */
var View.agentPrivate: Boolean
    get() = said?.isPrivate ?: false
    set(value) { says.isPrivate = value }

/** A heading, or a message the agent should hear of, for example "Booked". */
var View.agentRole: AgentRole?
    get() = said?.role
    set(value) { says.role = value }

/** The name of the screen in here, as users know it: of a fragment's view, or of what an activity shows. Without it: the title in its bar. */
var View.agentScreen: String?
    get() = said?.screen
    set(value) { says.screen = value }

/** For a view of your own making that is pressed without a click listener: what happens then. */
var View.agentPress: (() -> Unit)?
    get() = said?.press
    set(value) { says.press = value }

/** For something to choose from that you have built yourself: the agent sees what there is, and chooses. */
fun View.agentChoice(label: String, options: List<String>, value: () -> String?, onChoose: (String) -> Unit) {
    says.choice = Choice(label, options, value, onChoose)
}

/** [onChoose]: `null` when it cannot be changed now. */
internal class Choice(val label: String, val options: List<String>, val value: () -> String?, val onChoose: ((String) -> Unit)?)

internal class Says {
    var label: String? = null
    var isPrivate = false
    var role: AgentRole? = null
    var screen: String? = null
    var press: (() -> Unit)? = null
    var choice: Choice? = null

    /** The words of a list that has to draw them to tell them, and the list they are of. */
    var options: Pair<Any, List<String>>? = null

    /** Of a view this is the name for as long as it lives. */
    val number = ++last

    private companion object { var last = 0 }
}

internal val View.said get() = getTag(R.id.telenow_says) as? Says
internal val View.says get() = said ?: Says().also { setTag(R.id.telenow_says, it) }

/** Our own: never read. */
internal interface Ours
