// Reads what Compose draws, in one of its views: from the same tree a screen reader reads.
//
// Not merged: what is private inside a button must not be told as a part of the button's name.
// Who calls it: `ViewReader.kt`.
package ai.telenow.sdk.help

import android.view.View
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.AnnotatedString
import kotlinx.coroutines.delay
import kotlin.math.abs

/** [isQuestion]: it is in a dialog, whose words the agent has to know. */
internal class ComposeReader(private val view: View, private val frame: Box, private val labels: List<Label>, private val density: Float, private val isQuestion: Boolean) {
    /** All that is drawn, in the order it is drawn in. [last]: where that what is in it ends. */
    private class Drawn(val box: Box, val isPressed: Boolean) { var last = 0 }
    private class Found(val part: Part, val at: Int)

    private val left = boxOf(view).left
    private val top = boxOf(view).top
    private val drawn = mutableListOf<Drawn>()
    private val found = mutableListOf<Found>()
    private var asked = 0

    fun read(areas: List<Area>, add: (Part, () -> Box?) -> Unit) {
        walk(rootOf(view), areas, false)
        for (one in found) {
            if (isCovered(one)) continue
            val id = one.part.key.substringAfter('.').substringBefore('/').toInt()
            add(one.part) { if (view.isAttachedToWindow) nodeOf(view, id)?.let(::place) else null }
        }
    }

    private fun walk(node: SemanticsNode, areas: List<Area>, within: Boolean) {
        val says = node.config
        if (isHidden(node)) return
        val at = drawn.size
        drawn += Drawn(place(node), SemanticsActions.OnClick in says)
        val told = tell(node, areas, within)
        if (!told.all) {
            val area = areaOf(node)
            for (one in node.children) walk(one, if (area == null) areas else areas + area, within || told.words)
        }
        drawn[at].last = drawn.lastIndex
    }

    /** [all]: nothing in it is a part of its own. [words]: its words are told already. */
    private class Told(val all: Boolean, val words: Boolean)

    private fun tell(node: SemanticsNode, areas: List<Area>, within: Boolean): Told {
        val says = node.config
        val press = says.getOrNull(SemanticsActions.OnClick)?.action
        val isOff = SemanticsProperties.Disabled in says
        val choice = says.getOrNull(CHOICE)
        when {
            choice != null -> {
                val own = isPrivate(names = listOf(choice.label))
                add(
                    node, areas, Kind.CHOICE, choice.label, state = if (own) emptyList() else listOf(if (choice.value().isNullOrEmpty()) "empty" else "filled"),
                    options = choice.options, isPrivate = own, isOff = isOff || choice.onChoose == null,
                ) { option ->
                    choice.onChoose?.invoke(option)
                    // What an app hands over is as it was when it was drawn: the new one comes with the next picture.
                    fun now() = nodeOf(view, node.id)?.config?.getOrNull(CHOICE)?.value?.invoke() ?: ""
                    until { now() == option }
                    now()
                }
                return Told(all = true, words = true)
            }
            SemanticsProperties.EditableText in says -> readField(node, areas)
            SemanticsProperties.ToggleableState in says && press != null -> {
                fun isOn() = nodeOf(view, node.id)?.config?.getOrNull(SemanticsProperties.ToggleableState) == ToggleableState.On
                add(node, areas, Kind.BOX, labelOf(node) ?: besideOf(node), state = listOf(if (isOn()) "ticked" else "not ticked"), isOff = isOff) { text ->
                    if (isOn() != (text == "on")) press()
                    until { isOn() == (text == "on") }
                    if (isOn()) "on" else "off"
                }
            }
            SemanticsActions.SetProgress in says -> readNumber(node, areas, isOff)
            press != null -> {
                // One of several that stands beside its words.
                val label = labelOf(node) ?: if (says.getOrNull(SemanticsProperties.Role) == Role.RadioButton) besideOf(node) else return Told(all = false, words = within)
                add(node, areas, Kind.BUTTON, label, state = if (says.getOrNull(SemanticsProperties.Selected) == true) listOf("chosen") else emptyList(), isOff = isOff, press = {
                    if (!press()) throw Refused("That can only be pressed by the user. Ask them to do it.")
                })
            }
            within -> return Told(all = false, words = true)
            MESSAGE in says || SemanticsProperties.LiveRegion in says -> {
                val text = says.getOrNull(MESSAGE) ?: wordsIn(node).joinToString(" ")
                if (text.isNotBlank()) add(node, areas, Kind.MESSAGE, text)
            }
            SemanticsProperties.Heading in says -> labelOf(node)?.let { add(node, areas, Kind.HEADING, it) }
            // What a dialog asks: first its title, then what it says.
            isQuestion && asked < 2 && SemanticsProperties.Text in says -> labelOf(node)?.let { add(node, areas, if (asked++ == 0) Kind.HEADING else Kind.MESSAGE, it) }
            else -> return Told(all = false, words = false)
        }
        return Told(all = false, words = true)
    }

    private fun add(
        node: SemanticsNode,
        areas: List<Area>,
        kind: Kind,
        label: String,
        state: List<String> = emptyList(),
        options: List<String>? = null,
        isPrivate: Boolean = false,
        isOff: Boolean = false,
        press: (() -> Unit)? = null,
        fill: (suspend (String) -> String?)? = null,
    ) {
        val box = place(node)
        if (!box.isThere || !(areas.firstOrNull()?.box ?: box).and(frame).isThere) return
        val key = "c${view.says.number}.${node.id}/${kind.word}/${plain(label)}"
        found += Found(Part(key, kind, label, box, state, options, isPrivate, isOff, areas, press, fill), drawn.lastIndex)
    }

    /** Behind something else that takes the finger, for example what lies over the screen while a menu is open at its side. */
    private fun isCovered(one: Found): Boolean {
        val free = one.part.areas.fold(one.part.box.and(frame)) { free, area -> free.and(area.box) }
        if (!free.isThere) return false
        val middle = (free.left + free.right) / 2
        return drawn.subList(drawn[one.at].last + 1, drawn.size).any {
            // From behind a bar it can be scrolled away.
            it.isPressed && it.box.holds(middle, free.middle) && (one.part.areas.isEmpty() || it.box.height > frame.height / 2)
        }
    }

    private fun readField(node: SemanticsNode, areas: List<Area>) {
        val says = node.config
        val label = labelOf(node) ?: besideOf(node)
        val own = isPrivate(obscured = SemanticsProperties.Password in says, names = listOf(label, says.getOrNull(SemanticsProperties.TestTag)))
        val wrong = says.getOrNull(SemanticsProperties.Error)
        fun now() = nodeOf(view, node.id)?.config?.getOrNull(SemanticsProperties.EditableText)?.text ?: ""
        val state = (if (own) emptyList() else listOf(if (now().isEmpty()) "empty" else "filled")) + (if (wrong != null) listOf("marked as wrong") else emptyList())
        val isOff = SemanticsProperties.Disabled in says
        val write = says.getOrNull(SemanticsActions.SetText)?.action
        val press = says.getOrNull(SemanticsActions.OnClick)?.action
        if (write == null && press != null && !isOff && !own) {
            // Nothing is typed in here: it opens a list or a calendar.
            add(node, areas, Kind.BUTTON, label, state, press = { press() })
        } else {
            add(node, areas, Kind.FIELD, label, state, isPrivate = own, isOff = isOff) { text ->
                val before = now()
                write?.invoke(AnnotatedString(text))
                until { now() != before || before == text }
                taken(before, now(), text)
            }
        }
        if (wrong != null) add(node, areas, Kind.MESSAGE, wrong)
    }

    private fun readNumber(node: SemanticsNode, areas: List<Area>, isOff: Boolean) {
        val set = node.config[SemanticsActions.SetProgress].action ?: return
        val range = node.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo) ?: return
        val from = range.range.start.toDouble()
        val to = range.range.endInclusive.toDouble()
        fun now() = nodeOf(view, node.id)?.config?.getOrNull(SemanticsProperties.ProgressBarRangeInfo)?.current?.toDouble() ?: from
        add(node, areas, Kind.FIELD, labelOf(node) ?: besideOf(node), listOf("a number from ${words(from)} to ${words(to)}, now ${words(range.current.toDouble())}"), isOff = isOff) { text ->
            val number = text.trim().toDoubleOrNull()?.takeIf { it in from..to } ?: throw Refused("It takes a number from ${words(from)} to ${words(to)}.")
            val before = now()
            set(number.toFloat())
            until { now() != before || before == number }
            if (abs(now() - number) < 0.001 * maxOf(1.0, abs(number))) text else words(now())
        }
    }

    /** Compose draws anew with the next picture, and the app may take one more. */
    private suspend fun until(ok: () -> Boolean) {
        delay(TAKES)
        repeat(5) { if (ok()) return else delay(TAKES) }
    }

    // Words

    private fun labelOf(node: SemanticsNode): String? = node.config.getOrNull(LABEL)
        ?: node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString(", ")?.ifBlank { null }
        ?: wordsIn(node).take(3).joinToString(", ").ifBlank { null }

    private fun besideOf(node: SemanticsNode) = beside(place(node), labels, density) ?: node.config.getOrNull(SemanticsProperties.TestTag) ?: ""

    private fun wordsIn(node: SemanticsNode) = listOfNotNull(textOf(node)).plus(node.children.flatMap(::wordsOf)).distinct()

    private fun wordsOf(node: SemanticsNode): List<String> {
        if (isHidden(node) || SemanticsActions.OnClick in node.config) return emptyList()
        val picture = node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString(", ")?.ifBlank { null }
        return listOfNotNull(picture ?: textOf(node)) + node.children.flatMap(::wordsOf)
    }

    private fun place(node: SemanticsNode) = placeIn(view, node, left, top)

    private fun areaOf(node: SemanticsNode): Area? {
        val down = node.config.getOrNull(SemanticsProperties.VerticalScrollAxisRange)
        val range = down ?: node.config.getOrNull(SemanticsProperties.HorizontalScrollAxisRange) ?: return null
        if (range.maxValue() <= 0f || SemanticsActions.ScrollBy !in node.config) return null
        return DrawnList("list c${view.says.number}.${node.id}", place(node), down == null, node, range)
    }

    companion object {
        private fun rootOf(view: View) = (view as RootForTest).semanticsOwner.unmergedRootSemanticsNode

        /** As it is now: what was read before does not change any more. */
        private fun nodeOf(view: View, id: Int): SemanticsNode? {
            fun find(node: SemanticsNode): SemanticsNode? = if (node.id == id) node else node.children.firstNotNullOfOrNull(::find)
            return find(rootOf(view))
        }

        /** Also of what is out of sight: Compose itself would say that it is nowhere. */
        private fun placeIn(view: View, node: SemanticsNode, left: Float = boxOf(view).left, top: Float = boxOf(view).top): Box {
            val at = node.positionInRoot
            return Box(left + at.x, top + at.y, left + at.x + node.size.width, top + at.y + node.size.height)
        }

        /** For a screen reader it is not there. The name of this has changed, and an app may have the older or the newer one. */
        private fun isHidden(node: SemanticsNode) = PRIVATE in node.config || node.config.any { (key, _) -> key.name == "HideFromAccessibility" || key.name == "InvisibleToUser" }

        private fun textOf(node: SemanticsNode) = node.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }?.ifBlank { null }

        fun labelsIn(view: View): List<Label> {
            val all = mutableListOf<Label>()
            fun walk(node: SemanticsNode) {
                val says = node.config
                if (isHidden(node) || SemanticsActions.OnClick in says || SemanticsProperties.EditableText in says) return
                if (SemanticsProperties.Heading !in says) textOf(node)?.let { all += Label(it, placeIn(view, node), null, true) }
                node.children.forEach(::walk)
            }
            walk(rootOf(view))
            return all
        }

        fun screenIn(view: View): String? {
            fun find(node: SemanticsNode): String? = node.children.asReversed().firstNotNullOfOrNull(::find) ?: node.config.getOrNull(SCREEN)
            return find(rootOf(view))
        }
    }
}

private class DrawnList(override val key: String, override val box: Box, override val sideways: Boolean, private val node: SemanticsNode, private val range: ScrollAxisRange) : Area {
    private val toIndex = node.config.getOrNull(SemanticsActions.ScrollToIndex)?.action
    override val lazy get() = toIndex != null

    override fun more(ahead: Boolean) = if (ahead != range.reverseScrolling) range.value() < range.maxValue() else range.value() > 0

    override fun scroll(by: Float) {
        val far = if (range.reverseScrolling) -by else by
        node.config.getOrNull(SemanticsActions.ScrollBy)?.action?.invoke(if (sideways) far else 0f, if (sideways) 0f else far)
    }

    override fun scrollToEnd(ahead: Boolean) {
        val last = ahead != range.reverseScrolling
        val toIndex = toIndex ?: return scroll(if (ahead) FAR else -FAR)
        if (!last) return Unit.also { toIndex(0) }
        // How many there are it does not say, only that there is no such one.
        var there = 0
        var beyond = 1 shl 20
        while (beyond - there > 1) {
            val at = (there + beyond) / 2
            try { toIndex(at); there = at } catch (_: IllegalArgumentException) { beyond = at }
        }
        toIndex(there)
    }

    private companion object { const val FAR = 1_000_000f }
}
