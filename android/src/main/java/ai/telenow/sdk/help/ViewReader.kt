// Reads the screen the user is on: from the views themselves, so that an app stays as it is. Only what is really in front of
// the user counts: not what another view covers, nor what is behind a dialog.
//
// What Compose draws is one view. What is in it: `ComposeReader.kt`.
// Who calls it: `AgentHelp.kt`. What becomes of it: `Screen.kt`.
package ai.telenow.sdk.help

import android.graphics.PixelFormat
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.text.method.PasswordTransformationMethod
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.webkit.WebView
import android.widget.AbsListView
import android.widget.AbsSeekBar
import android.widget.Adapter
import android.widget.AutoCompleteTextView
import android.widget.Button
import android.widget.Checkable
import android.widget.CompoundButton
import android.widget.DatePicker
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ImageButton
import android.widget.ListView
import android.widget.NumberPicker
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.RatingBar
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import android.widget.TimePicker
import android.widget.ToggleButton
import android.widget.Toolbar
import kotlinx.coroutines.delay
import java.util.Calendar
import java.util.GregorianCalendar
import kotlin.math.abs
import kotlin.math.roundToInt

/** Long enough for an app to take a word, and to say what it made of it. */
internal const val TAKES = 50L // ms

/** Words on the screen: they name what they are on, or what is beside them. */
internal class Label(val text: String, val box: Box, val view: View?, val names: Boolean)

/** Where a part is now: in which window, and where on the screen of the phone. */
internal class Place(val window: View, val box: () -> Box?)

private val ONLY_BY_FINGER get() = Refused("That can only be pressed by the user. Ask them to do it.")

internal class ViewReader {
    private lateinit var window: View
    private var frame = Box(0f, 0f, 0f, 0f)
    private var bottom = 0f
    private var density = 1f
    private val parts = mutableListOf<Part>()
    private val labels = mutableListOf<Label>()
    private val places = HashMap<String, Place>()

    fun placeOf(key: String) = places[key]

    /** [bottom]: the lowest line that the keyboard leaves free. */
    fun look(windows: List<View>, bottom: Float): Seen {
        this.bottom = bottom
        parts.clear()
        places.clear()
        for (one in Windows.open(windows)) {
            window = one
            frame = boxOf(one)
            density = one.resources.displayMetrics.density
            labels.clear()
            gather(one)
            visit(one, emptyList(), false)
        }
        return Seen(windows.asReversed().firstNotNullOfOrNull(::nameOf), parts.toList())
    }

    // From view to view

    private fun isSeen(view: View) =
        view.visibility == View.VISIBLE && view.alpha > 0.01f && view !is Ours && view.importantForAccessibility != View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS

    private fun childrenOf(view: View) = if (view is ViewGroup) (0 until view.childCount).map(view::getChildAt) else emptyList()

    /** The words, which name the fields beside them: needed before the first part is read. */
    private fun gather(view: View, inBar: Boolean = false) {
        if (!isSeen(view) || view.said?.isPrivate == true) return
        if (Androidx.isCompose(view)) labels += ComposeReader.labelsIn(view)
        if (view is TextView && view !is EditText && !view.text.isNullOrBlank()) {
            labels += Label(view.text.toString(), boxOf(view), view, !inBar && view !is Button && !isPressed(view) && !isHeading(view))
        }
        // The title of the screen may stand right above a field, and does not name it.
        val bar = inBar || view is Toolbar || Androidx.isToolbar(view)
        childrenOf(view).forEach { gather(it, bar) }
    }

    /** [within]: it is a piece of something that is pressed as a whole, and its words are told already. */
    private fun visit(view: View, areas: List<Area>, within: Boolean) {
        if (!isSeen(view)) return
        val said = view.said
        if (said?.isPrivate == true) return
        said?.choice?.let { return add(it, view, areas) }
        val press = said?.press
        val label = if (press != null) labelOf(view) else null
        if (press != null && label != null) return add(Kind.BUTTON, label, view, areas, press = press)

        if (Androidx.isCompose(view)) {
            ComposeReader(view, frame, labels, density, isQuestion = Windows.isDialog(window)).read(areas, ::add)
            return visitAll(view, areas, within)
        }
        when (view) {
            is WebView -> return
            is EditText -> return read(view, areas)
            is CompoundButton -> return read(view, areas)
            is Spinner -> return read(view, areas)
            is DatePicker -> return readDate(view, areas)
            is TimePicker -> return readTime(view, areas)
            is NumberPicker -> return read(view, areas)
            is AbsSeekBar -> return read(view, areas)
            is RadioGroup -> if (readChoice(view, areas)) return
            // Material's arrow that opens the list of the field before it: the list is told already.
            is ImageButton -> if (parts.lastOrNull()?.kind == Kind.CHOICE && idOf(view) == "text_input_end_icon") return
        }
        val pressed = readRow(view, areas) || readButton(view, areas)
        if (!pressed && !within) readText(view, areas)
        visitAll(view, areas, within || pressed)
    }

    private fun visitAll(view: View, areas: List<Area>, within: Boolean) {
        if (view !is ViewGroup) return
        val area = Scrolling.of(view, density)
        for (child in childrenOf(view)) {
            // A page beside this one is another screen, though it is there already.
            if (area != null && area.sideways && child.width > 0.9 * area.box.width && !boxOf(child).and(area.box).isThere) continue
            visit(child, if (area == null) areas else areas + area, within)
        }
    }

    // What is there

    private fun add(
        kind: Kind,
        label: String,
        view: View,
        areas: List<Area>,
        state: List<String> = emptyList(),
        options: List<String>? = null,
        isPrivate: Boolean = false,
        isDisabled: Boolean = !view.isEnabled,
        press: (() -> Unit)? = null,
        fill: (suspend (String) -> String?)? = null,
    ) {
        val box = boxOf(view)
        if (!box.isThere || !isInFront(view, box, areas)) return
        val key = "${view.says.number}/${kind.word}/${plain(label)}"
        add(Part(key, kind, label, box, state, options, isPrivate, isDisabled && kind != Kind.HEADING && kind != Kind.MESSAGE, areas, press, fill)) {
            if (view.isAttachedToWindow) boxOf(view) else null
        }
    }

    private fun add(part: Part, place: () -> Box?) {
        places[part.key] = Place(window, place)
        parts += part
    }

    /** The user can get to it: it is in the window or can be scrolled to, and nothing lies over it. */
    private fun isInFront(view: View, box: Box, areas: List<Area>): Boolean {
        if (!(areas.firstOrNull()?.box ?: box).and(frame).isThere) return false
        val free = areas.fold(box.and(frame).and(frame.copy(bottom = bottom))) { free, area -> free.and(area.box) }
        // Out of sight now: whether something lies over it is seen once it is there.
        if (!free.isThere) return true
        return listOf(0.5f, 0.2f, 0.8f).any { at ->
            val found = solid(window, free.left + free.width * at, free.middle)
            // From behind a bar it can be scrolled away, from behind another screen it cannot.
            found == null || isIn(found, view) || isIn(view, found) || (areas.isNotEmpty() && boxOf(found).height < frame.height / 2)
        }
    }

    /** What a finger would meet there, or what hides all behind it. */
    private fun solid(view: View, x: Float, y: Float): View? {
        if (view.visibility != View.VISIBLE || view.alpha <= 0.01f || view is Ours || !boxOf(view).holds(x, y)) return null
        val children = childrenOf(view)
        // What is higher is drawn over the others.
        for (child in if (children.all { it.z == 0f }) children.asReversed() else children.sortedBy { it.z }.asReversed()) solid(child, x, y)?.let { return it }
        val back = view.background
        val hides = back != null && (back.opacity == PixelFormat.OPAQUE && back.alpha == 255 || view.z > 0 && back.opacity != PixelFormat.TRANSPARENT)
        return if (view.isClickable || hides) view else null
    }

    private fun add(choice: Choice, view: View, areas: List<Area>) {
        val own = isPrivate(names = listOf(choice.label))
        add(
            Kind.CHOICE, choice.label, view, areas, state = if (own) emptyList() else listOf(if (choice.value().isNullOrEmpty()) "empty" else "filled"),
            options = choice.options, isPrivate = own, isDisabled = choice.onChoose == null || !view.isEnabled,
        ) { option ->
            choice.onChoose?.invoke(option)
            delay(TAKES)
            choice.value() ?: ""
        }
    }

    private fun read(field: EditText, areas: List<Area>) {
        val hint = hintOf(field)
        val label = nameOfField(field, hint)
        val own = isPrivate(
            obscured = field.transformationMethod is PasswordTransformationMethod || isPassword(field.inputType),
            hints = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) field.autofillHints?.toList() ?: emptyList() else emptyList(),
            names = listOf(label, hint, idOf(field)),
        )
        val wrong = field.error?.toString()
        val state = (if (own) emptyList() else listOf(if (field.text.isNullOrEmpty()) "empty" else "filled")) +
            (if (field.inputType and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_NUMBER) listOf("a number") else emptyList()) +
            (if (wrong != null) listOf("marked as wrong") else emptyList())
        val isTyped = field.keyListener != null && field.inputType != InputType.TYPE_NULL && field.isFocusable
        val list = (field as? AutoCompleteTextView)?.adapter
        when {
            isTyped || own -> add(Kind.FIELD, label, field, areas, state, isPrivate = own) { text ->
                val before = field.text.toString()
                field.setText(text)
                field.setSelection(field.text.length)
                delay(TAKES)
                taken(before, field.text.toString(), text)
            }
            // A list that opens under a field, where nothing is typed.
            field is AutoCompleteTextView && list != null -> {
                val options = optionsOf(list, field)
                add(Kind.CHOICE, label, field, areas, state, options) { option ->
                    val at = options.indexOf(option)
                    field.setText(option, false)
                    // An app may ask the list what was chosen, and there is none now that is open.
                    field.onItemClickListener?.onItemClick(ListView(field.context).apply { adapter = list }, View(field.context), at, list.getItemId(at))
                    delay(TAKES)
                    if (field.text.toString() == option) option else ""
                }
            }
            isPressed(field) -> add(Kind.BUTTON, label, field, areas, state, press = pressing(field))
            else -> add(Kind.FIELD, label, field, areas, state + "read only") { throw Refused("\"${plain(label)}\" cannot be written in.") }
        }
        if (wrong != null) add(Kind.MESSAGE, wrong, field, areas)
    }

    private fun isPassword(type: Int): Boolean {
        val variation = type and InputType.TYPE_MASK_VARIATION
        return when (type and InputType.TYPE_MASK_CLASS) {
            InputType.TYPE_CLASS_TEXT ->
                variation == InputType.TYPE_TEXT_VARIATION_PASSWORD || variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD || variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
            InputType.TYPE_CLASS_NUMBER -> variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
            else -> false
        }
    }

    /** [row]: what is pressed, when the box itself only shows how it is. */
    private fun read(box: CompoundButton, areas: List<Area>, row: View? = null) {
        val shown = row ?: box
        // A chip is one of these, whatever it does; it tells a screen reader which.
        val what = box.accessibilityClassName
        val words = if (box is ToggleButton) null else box.text?.toString()
        val label = if (row != null) labelOf(row) ?: "" else words?.ifBlank { null }?.let { box.said?.label ?: it } ?: nameOfField(box, null)
        fun press() { if (row != null) pressing(row)() else box.performClick() }
        if (what == "android.widget.Button") return add(Kind.BUTTON, label, shown, areas, press = ::press)
        // One of several: it is pressed, and never pressed away.
        if (box is RadioButton || what == "android.widget.RadioButton") {
            return add(Kind.BUTTON, label, shown, areas, state = if (box.isChecked) listOf("chosen") else emptyList(), press = ::press)
        }
        add(Kind.BOX, label, shown, areas, state = listOf(if (box.isChecked) "ticked" else "not ticked"), isDisabled = !box.isEnabled || !shown.isEnabled) { text ->
            if (box.isChecked != (text == "on")) press()
            delay(TAKES)
            if (box.isChecked) "on" else "off"
        }
    }

    /** `false`: it is not simply one of several. */
    private fun readChoice(group: RadioGroup, areas: List<Area>): Boolean {
        val all = childrenOf(group).filterIsInstance<RadioButton>().filter { isSeen(it) && !it.text.isNullOrBlank() }
        val label = nameOfField(group, null)
        if (all.size < 2 || label.isEmpty()) return false
        val now = all.firstOrNull { it.isChecked }
        add(
            Kind.CHOICE, label, group, areas, state = listOf(now?.let { "now '${plain(it.text, 40)}'" } ?: "empty"), options = all.map { it.text.toString() },
            isDisabled = all.none { it.isEnabled },
        ) { option ->
            val wanted = all.firstOrNull { it.text.toString() == option && it.isEnabled } ?: throw Refused("'${plain(option, 40)}' cannot be chosen now.")
            wanted.performClick()
            delay(TAKES)
            if (wanted.isChecked) option else ""
        }
        return true
    }

    private fun read(list: Spinner, areas: List<Area>) {
        val options = list.adapter?.let { optionsOf(it, list) } ?: return
        val label = nameOfField(list, list.prompt?.toString())
        val own = isPrivate(names = listOf(label, idOf(list)))
        val now = options.getOrNull(list.selectedItemPosition)
        add(Kind.CHOICE, label, list, areas, state = listOf(if (now.isNullOrBlank()) "empty" else "now '${plain(now, 40)}'"), options = options, isPrivate = own) { option ->
            val at = options.indexOf(option)
            list.setSelection(at)
            delay(TAKES)
            if (list.selectedItemPosition == at) option else ""
        }
    }

    /** The words of a list as the user reads them. */
    private fun optionsOf(adapter: Adapter, list: ViewGroup?, of: View): List<String> {
        val all = (0 until minOf(adapter.count, 500)).map(adapter::getItem)
        if (all.all { it is CharSequence }) return all.map { it.toString() }
        // An app's own things say nothing of themselves. What is drawn of them does, and is asked for once.
        of.says.options?.let { (known, words) -> if (known == adapter to adapter.count) return words }
        val words = all.indices.take(50).map { at ->
            val drawn = adapter.getView(at, null, list)
            fun texts(view: View): List<String> = if (view is TextView) listOf(view.text.toString()) else childrenOf(view).flatMap(::texts)
            texts(drawn).filter { it.isNotBlank() }.joinToString(", ")
        }
        of.says.options = (adapter to adapter.count) to words
        return words
    }

    private fun optionsOf(adapter: Adapter, of: View) = optionsOf(adapter, of as? ViewGroup, of)

    private fun read(bar: AbsSeekBar, areas: List<Area>) {
        if (bar is RatingBar && bar.isIndicator) return
        // Stars are counted in halves or less.
        val step = if (bar is RatingBar && bar.numStars > 0) bar.max.toDouble() / bar.numStars else 1.0
        val from = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) bar.min else 0) / step
        val to = bar.max / step
        fun now() = bar.progress / step
        addNumber(nameOfField(bar, null), bar, areas, from, to, now()) { number ->
            // As a finger would: an app listens to that only.
            val wanted = Bundle().apply { putFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE, (number * step).toFloat()) }
            bar.performAccessibilityAction(android.R.id.accessibilityActionSetProgress, wanted)
            delay(TAKES)
            now()
        }
    }

    private fun addNumber(label: String, view: View, areas: List<Area>, from: Double, to: Double, now: Double, set: suspend (Double) -> Double) {
        add(Kind.FIELD, label, view, areas, state = listOf("a number from ${words(from)} to ${words(to)}, now ${words(now)}")) { text ->
            val number = text.trim().toDoubleOrNull()?.takeIf { it in from..to } ?: throw Refused("It takes a number from ${words(from)} to ${words(to)}.")
            val is_ = set(number)
            if (abs(is_ - number) < 0.001) text else words(is_)
        }
    }

    private fun read(wheel: NumberPicker, areas: List<Area>) {
        val label = nameOfField(wheel, null)
        val field = childrenOf(wheel).firstNotNullOfOrNull { it as? EditText }
        // It tells the app only of what was typed in or turned to.
        suspend fun set(text: String) {
            if (field == null) throw ONLY_BY_FINGER
            field.setText(text)
            field.onFocusChangeListener?.onFocusChange(field, false)
            delay(TAKES)
        }
        val words = wheel.displayedValues?.toList() ?: return addNumber(label, wheel, areas, wheel.minValue.toDouble(), wheel.maxValue.toDouble(), wheel.value.toDouble()) {
            set(it.roundToInt().toString())
            wheel.value.toDouble()
        }
        fun now() = words.getOrNull(wheel.value - wheel.minValue) ?: ""
        add(Kind.CHOICE, label, wheel, areas, state = listOf("now '${plain(now(), 40)}'"), options = words) { option ->
            set(option)
            now()
        }
    }

    /** A calendar takes one way to write a day, whatever the phone's language is. */
    private fun readDate(calendar: DatePicker, areas: List<Area>) {
        add(Kind.FIELD, nameOfField(calendar, null), calendar, areas, state = listOf("a date: write YYYY-MM-DD")) { text ->
            val (year, month, day) = numbers("(\\d{4})-(\\d{1,2})-(\\d{1,2})", text) ?: throw Refused("It takes a date: write YYYY-MM-DD.")
            fun words(time: Long) = GregorianCalendar().run { timeInMillis = time; "%04d-%02d-%02d".format(get(Calendar.YEAR), get(Calendar.MONTH) + 1, get(Calendar.DAY_OF_MONTH)) }
            val wanted = "%04d-%02d-%02d".format(year, month, day)
            val real = GregorianCalendar(year, month - 1, day).timeInMillis
            if (words(real) != wanted) throw Refused("There is no such day.")
            if (wanted < words(calendar.minDate)) throw Refused("The earliest it takes is ${words(calendar.minDate)}.")
            if (wanted > words(calendar.maxDate)) throw Refused("The latest it takes is ${words(calendar.maxDate)}.")
            calendar.updateDate(year, month - 1, day)
            delay(TAKES)
            "%04d-%02d-%02d".format(calendar.year, calendar.month + 1, calendar.dayOfMonth).let { if (it == wanted) text else it }
        }
    }

    private fun readTime(clock: TimePicker, areas: List<Area>) {
        add(Kind.FIELD, nameOfField(clock, null), clock, areas, state = listOf("a time: write HH:MM")) { text ->
            val (hour, minute) = numbers("(\\d{1,2}):(\\d{2})", text)?.takeIf { (hour, minute) -> hour < 24 && minute < 60 } ?: throw Refused("It takes a time: write HH:MM.")
            clock.hour = hour
            clock.minute = minute
            delay(TAKES)
            if (clock.hour == hour && clock.minute == minute) text else "%02d:%02d".format(clock.hour, clock.minute)
        }
    }

    private fun numbers(way: String, text: String) = Regex(way).matchEntire(text.trim())?.groupValues?.drop(1)?.map(String::toInt)

    // What is pressed

    /** It does something when it is pressed. Many a view takes a touch only so that nothing behind it gets it. */
    private fun isPressed(view: View) = view.isClickable && (view.hasOnClickListeners() || hasOwnClick(view))

    private fun hasOwnClick(view: View) = ownClicks.getOrPut(view.javaClass) {
        view.javaClass.getMethod("performClick").declaringClass.name.let { !it.startsWith("android.view.") && !it.startsWith("android.widget.") }
    }
    private val ownClicks = HashMap<Class<*>, Boolean>()

    private fun pressing(view: View): () -> Unit = { if (!view.performClick() && !hasOwnClick(view)) throw ONLY_BY_FINGER }

    private fun readButton(view: View, areas: List<Area>): Boolean {
        if (!isPressed(view) && !(view is Button && view.isClickable)) return false
        val label = labelOf(view) ?: return false
        if (!readBoxIn(view, areas)) add(Kind.BUTTON, label, view, areas, state = chosen(view), press = pressing(view))
        return true
    }

    /** A row that is pressed as a whole, with a switch on it that only shows how it is. */
    private fun readBoxIn(row: View, areas: List<Area>): Boolean {
        fun find(view: View): CompoundButton? = if (view is CompoundButton) view.takeIf { !it.isClickable && isSeen(it) } else childrenOf(view).firstNotNullOfOrNull(::find)
        if (row !is ViewGroup) return false
        read(find(row) ?: return false, areas, row)
        return true
    }

    private fun chosen(view: View) = if (view.isSelected || view.isActivated || (view as? Checkable)?.isChecked == true) listOf("chosen") else emptyList()

    /** A row of a list whose rows are pressed: of a menu, too. */
    private fun readRow(row: View, areas: List<Area>): Boolean {
        val list = row.parent as? AbsListView ?: return false
        if (list.onItemClickListener == null) return false
        val at = list.getPositionForView(row)
        val label = labelOf(row)
        if (at < 0 || label == null || list.adapter?.isEnabled(at) != true) return false
        val state = if (list.isItemChecked(at)) listOf("chosen") else chosen(row)
        add(Kind.BUTTON, label, row, areas, state, press = {
            val now = list.getPositionForView(row)
            if (now >= 0) list.performItemClick(row, now, list.getItemIdAtPosition(now))
        })
        return true
    }

    // Words

    private fun readText(view: View, areas: List<Area>) {
        val said = view.said
        val isMessage = said?.role == AgentRole.MESSAGE || view.accessibilityLiveRegion != View.ACCESSIBILITY_LIVE_REGION_NONE || view.id == android.R.id.message
        if (said?.role != AgentRole.HEADING && isMessage) {
            // Not the button beside them.
            val text = said?.label ?: (view as? TextView)?.text?.toString() ?: labels.filter { it.names && it.view != null && isIn(it.view, view) }.joinToString(" ") { it.text }
            if (text.isNotBlank()) add(Kind.MESSAGE, text, view, areas)
        } else if (isHeading(view)) {
            labelOf(view)?.let { add(Kind.HEADING, it, view, areas) }
        }
    }

    private fun isHeading(view: View) = view.said?.role == AgentRole.HEADING ||
        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && view.isAccessibilityHeading) ||
        // The title of a question.
        (view is TextView && idOf(view) == "alertTitle")

    private fun labelOf(view: View): String? = listOf(
        { view.said?.label },
        { view.contentDescription },
        { (view as? TextView)?.text },
        { wordsOn(view) },
        // A picture alone. How the app calls it is better than nothing.
        { if (view is TextView || view is ViewGroup) null else idOf(view)?.replace('_', ' ') },
    ).firstNotNullOfOrNull { word -> word()?.toString()?.takeIf { it.isNotBlank() } }

    /** The first words on it, without those of what is pressed on its own. */
    private fun wordsOn(view: View): String? {
        val all = labels.filter { it.view != null && it.view !== view && isIn(it.view, view) && (it.names || isHeading(it.view)) }.map { it.text.trim() }.distinct()
        return all.take(3).joinToString(", ").ifEmpty { null }
    }

    private fun hintOf(field: EditText): String? = field.hint?.toString()?.ifBlank { null }
        // One in a frame leaves its name to that.
        ?: if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) field.createAccessibilityNodeInfo()?.hintText?.toString()?.ifBlank { null } else null

    private fun nameOfField(view: View, hint: String?): String {
        view.said?.label?.let { return it }
        if (view.id != View.NO_ID) labels.firstOrNull { it.view?.labelFor == view.id }?.let { return it.text }
        view.contentDescription?.toString()?.ifBlank { null }?.let { return it }
        // The example in a field ("Asha Rao") may not say what it is for, and the words beside it may belong to another one: both.
        val both = listOfNotNull(beside(boxOf(view), labels, density), hint).distinct()
        return if (both.isEmpty()) idOf(view)?.replace('_', ' ') ?: "" else both.joinToString(", ")
    }

    private fun idOf(view: View): String? = try {
        if (view.id == View.NO_ID) null else view.resources.getResourceEntryName(view.id)
    } catch (_: android.content.res.Resources.NotFoundException) {
        null
    }

    // The name of the screen

    private fun nameOf(window: View): String? {
        val frame = boxOf(window)
        var hasCompose = false
        fun find(view: View, name: (View) -> String?): String? {
            if (view.visibility != View.VISIBLE || view is Ours || !boxOf(view).and(frame).isThere) return null
            // What is in it says more than what is around it, and what lies over the others comes first.
            return childrenOf(view).asReversed().firstNotNullOfOrNull { find(it, name) } ?: name(view)?.ifBlank { null }
        }
        return find(window) { view ->
            if (Androidx.isCompose(view)) {
                hasCompose = true
                ComposeReader.screenIn(view) ?: view.said?.screen
            } else {
                view.said?.screen
            }
        } ?: find(window) { ((it as? Toolbar)?.title ?: Androidx.titleOf(it))?.toString() }
            // An app that draws itself has one activity, and its title says nothing of the screen; nor does the name of the app.
            ?: if (hasCompose) null else Windows.activityOf(window)?.let { one -> one.title?.toString()?.takeIf { it.isNotBlank() && it != one.applicationInfo.loadLabel(one.packageManager).toString() } }
    }
}

internal fun words(number: Double): String = if (number == Math.rint(number)) number.toLong().toString() else "%.2f".format(java.util.Locale.ROOT, number).trimEnd('0')

/** The words before it in its line, or right above it. */
internal fun beside(box: Box, labels: List<Label>, density: Float): String? {
    val near = 4 * density
    return labels.filter { it.names }.mapNotNull { label ->
        val its = label.box
        val before = its.right <= box.left + near && its.middle > box.top - near && its.middle < box.bottom + near
        val above = its.bottom <= box.top + near && box.top - its.bottom < 4 * near && its.left < (box.left + box.right) / 2 && its.right > box.left
        if (before || above) (if (before) (box.left - its.right) / 4 else box.top - its.bottom) to label.text else null
    }.minByOrNull { it.first }?.second
}

/** A view that scrolls, and has more than it shows. */
private class Scrolling(private val view: ViewGroup, override val box: Box, override val sideways: Boolean) : Area {
    override val key = "list ${view.says.number}"
    override val lazy get() = view is AbsListView || Androidx.isLazy(view)

    override fun more(ahead: Boolean): Boolean = (if (ahead) 1 else -1).let { if (sideways) view.canScrollHorizontally(it) else view.canScrollVertically(it) }

    override fun scroll(by: Float) = go(by.roundToInt())

    override fun scrollToEnd(ahead: Boolean) {
        when {
            view is AbsListView -> view.setSelection(if (ahead) view.count - 1 else 0)
            Androidx.scrollToEnd(view, ahead) -> Unit
            else -> go(if (ahead) FAR else -FAR)
        }
    }

    private fun go(by: Int) {
        val x = if (sideways) by else 0
        val y = if (sideways) 0 else by
        when {
            view is ScrollView -> view.smoothScrollBy(x, y)
            view is HorizontalScrollView -> view.smoothScrollBy(x, y)
            view is AbsListView -> view.smoothScrollBy(y, 250)
            !Androidx.glide(view, x, y) -> view.scrollBy(x, y)
        }
    }

    companion object {
        /** Further than any screen is long, and still a number that can be added to. */
        private const val FAR = 1_000_000

        fun of(view: ViewGroup, density: Float): Area? {
            val down = view.canScrollVertically(1) || view.canScrollVertically(-1)
            if (!down && !view.canScrollHorizontally(1) && !view.canScrollHorizontally(-1)) return null
            val all = boxOf(view)
            // What lies over its edges, for example a bar, it knows by its padding.
            val inner = Box(all.left + view.paddingLeft, all.top + view.paddingTop, all.right - view.paddingRight, all.bottom - view.paddingBottom)
            return Scrolling(view, if (inner.height > 40 * density) inner else all, !down)
        }
    }
}
