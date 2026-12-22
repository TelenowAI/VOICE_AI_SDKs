// During a call the agent sees the screen the user is on and helps there, as far as its owner allows. The user is told so,
// and can stop it.
//
//     val help = AgentHelp()                              // one for the app
//     help.screens = listOf(AppScreen("Home"), AppScreen("My bookings", login = user == null))
//     help.open = { name -> … }                           // as your own menu does
//     help.call = call                                    // the TelenowCall, before it starts
//
// With Compose: `AgentHelpEffect` (`Compose.kt`).
// In here: the ring, the note with its Stop, and when the screen is looked at. How it is read: `ViewReader.kt`.
package ai.telenow.sdk.help

import ai.telenow.sdk.TelenowCall
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.View.MeasureSpec
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.lang.ref.WeakReference
import kotlin.math.roundToInt

/** The note in the user's language. */
data class NoteWords(
    val on: String = "I can see this screen and help you on it.",
    val off: String = "Help on the screen is off.",
    val stop: String = "Stop",
)

/** So often it is seen whether something has changed. */
private const val LOOKS = 350L // ms

/** How long the ring stays. */
private const val STAYS = 8000L // ms
private const val ROOM = 6f // dp

/** One for the app, for as long as it runs. Use it on the main thread. */
class AgentHelp {
    /** The call that is on, or about to start; `null` when there is none. */
    var call: TelenowCall? = null
        set(value) {
            if (field === value) return
            field = value
            attach()
        }

    /** The screens the agent may open, by the names users know them by. Leave out what it must not open. */
    var screens: List<AppScreen> = emptyList()
        set(value) {
            if (field == value) return
            field = value
            screen.changed()
        }

    /** Opens one of them, as your own menu does. */
    var open: ((String) -> Unit)? = null

    /** Of the ring and the Stop button. */
    var color: Int = 0xFF4F46E5.toInt()

    /** `false`: the app shows itself that the agent helps ([state]), with a way to stop it ([stop]). */
    var note = true
    var words = NoteWords()

    /** Whether the agent of the call helps on the screen now. */
    var state = HelpState.OFF
        private set
    var onState: ((HelpState) -> Unit)? = null

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val reader = ViewReader()
    private val app = App()
    private val screen = Screen(app, scope)
    private var help: HelpOnCall? = null
    private var off: (() -> Unit)? = null
    private var looking: Job? = null
    private var last = ""

    private var ring: Ring? = null
    private var ringing: Job? = null
    private var noteView: Note? = null

    /** The app's screens leave room for the note: how much each was given. */
    private val given = mutableListOf<Pair<WeakReference<View>, Int>>()

    /** By the user, when the app shows the note itself. It holds until the call is over. */
    fun stop() { help?.stop() }

    private fun attach() {
        off?.invoke()
        off = null
        help = null
        val call = call ?: return
        off = call.attach {
            HelpOnCall(screen, scope, call::sendHelp, ::becomes) { Log.w("telenow", it) }.also { help = it }
        }
    }

    private fun becomes(state: HelpState) {
        this.state = state
        placeNote()
        onState?.invoke(state)
    }

    // Looking

    private fun tick() {
        if (!app.inFront) return
        val seen = app.look()
        // Whether it is another list is seen when it is read; this only says that it is worth it.
        val now = "${seen.here}\n" + seen.parts.joinToString("\n") { one -> "${one.key} ${one.state} ${one.isDisabled} ${one.options?.size} ${one.areas.map { it.more(true) }}" }
        if (now != last) {
            last = now
            screen.changed()
        }
        placeNote()
    }

    private inner class App : AroundScreen {
        override val screens get() = this@AgentHelp.screens
        override val open get() = this@AgentHelp.open
        override val inFront get() = Windows.seen().isNotEmpty()
        override val density get() = Windows.seen().lastOrNull()?.resources?.displayMetrics?.density ?: 1f
        override val bottom get() = front()?.let { bottomOf(it) - (noteView?.high ?: 0) } ?: 0f

        override fun begins() {
            if (looking != null) return
            last = ""
            looking = scope.launch {
                while (true) {
                    delay(LOOKS)
                    tick()
                }
            }
        }

        override fun ends() {
            looking?.cancel()
            looking = null
        }

        override fun hideKeyboard() {
            val window = front() ?: return
            (window.context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager)?.hideSoftInputFromWindow(window.windowToken, 0)
        }

        override fun look() = reader.look(Windows.seen(), bottom)

        override fun ring(part: Part?) {
            ringing?.cancel()
            ring?.leave()
            ring = null
            val place = reader.placeOf(part?.key ?: return) ?: return
            val new = Ring(place.window as? ViewGroup ?: return, color)
            ring = new
            ringing = scope.launch {
                val began = System.nanoTime()
                // What it is around may glide on, or go.
                while (System.nanoTime() - began < STAYS * 1_000_000 && place.window.isAttachedToWindow) {
                    new.goTo(place.box() ?: break)
                    delay(16)
                }
                new.leave()
            }
        }
    }

    /** The activity or the dialog that the user is in. */
    private fun front() = Windows.seen().lastOrNull(Windows::isOwn)

    /** The lowest line that the keyboard leaves free. */
    private fun bottomOf(window: View) = boxOf(window).bottom - Windows.keyboard(window)

    // The note

    /** Under the app, over the keyboard, and over what the app opens. */
    private fun placeNote() {
        val window = front()
        if (!note || state == HelpState.OFF || window == null) return dropNote()
        val view = noteView?.takeIf { it.over === window } ?: run {
            dropNote()
            Note(window) { stop() }.also { noteView = it }
        }
        view.show(if (state == HelpState.ON) words.on else words.off, if (state == HelpState.ON) words.stop else null, color)
        if (!view.place(Windows.keyboard(window), Windows.bar(window))) return dropNote()
        makeRoom(view.high)
    }

    private fun dropNote() {
        noteView?.leave()
        noteView = null
        makeRoom(0)
    }

    /** The app's own content ends where the note begins, and gets its place back afterwards. */
    private fun makeRoom(high: Int) {
        val line = front()?.let { bottomOf(it) - high } ?: 0f
        // A dialog in the middle of the screen is not in the way.
        val wanted = if (high == 0) emptyList() else Windows.seen().filter { Windows.isOwn(it) && boxOf(it).bottom > line }.mapNotNull(Windows::contentOf)
        for (one in wanted + given.mapNotNull { it.first.get() }.filter { it !in wanted }) {
            val was = given.firstOrNull { it.first.get() === one }?.second ?: 0
            val by = if (one in wanted) high else 0
            if (was == by) continue
            one.setPadding(one.paddingLeft, one.paddingTop, one.paddingRight, one.paddingBottom - was + by)
            given.removeAll { it.first.get() === one }
            if (by > 0) given += WeakReference<View>(one) to by
        }
        given.removeAll { it.first.get() == null }
    }
}

/** Shows the user what the agent means: takes no touch, and goes by itself. */
private class Ring(private val window: ViewGroup, color: Int) : Drawable() {
    private val density = window.resources.displayMetrics.density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3 * density
        this.color = color
    }
    private var box = RectF()
    private var shown = 1f
    private val appears = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 260
        addUpdateListener {
            shown = it.animatedValue as Float
            invalidateSelf()
        }
    }

    init {
        window.overlay.add(this)
        appears.start()
    }

    fun goTo(place: Box) {
        val all = boxOf(window)
        val room = ROOM * density
        val next = RectF(place.left - all.left - room, place.top - all.top - room, place.right - all.left + room, place.bottom - all.top + room)
        if (next == box) return
        box = next
        setBounds(0, 0, window.width, window.height)
        invalidateSelf()
    }

    fun leave() {
        appears.cancel()
        window.overlay.remove(this)
    }

    override fun draw(canvas: Canvas) {
        val wider = (1 - shown) * 0.06f
        paint.alpha = (255 * shown).roundToInt()
        canvas.drawRoundRect(
            box.left - box.width() * wider, box.top - box.height() * wider, box.right + box.width() * wider, box.bottom + box.height() * wider,
            10 * density, 10 * density, paint,
        )
    }

    override fun setAlpha(alpha: Int) {}
    override fun setColorFilter(filter: ColorFilter?) {}

    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}

/** A window of its own at the lower edge, so that it can be touched while a dialog is open. [over]: the window it hangs on. */
private class Note(val over: View, onStop: () -> Unit) : LinearLayout(over.context), Ours, View.OnAttachStateChangeListener {
    private val density = resources.displayMetrics.density
    private val label = TextView(context)
    private val button = TextView(context)
    private val windows = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var isUp = false

    /** Without what lies behind the phone's own bar. */
    var high = 0
        private set

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER
        setBackgroundColor(Color.rgb(17, 24, 39))
        for (one in listOf(label, button)) {
            one.setTextColor(Color.WHITE)
            one.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
        }
        label.accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        addView(label, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0f))
        button.typeface = android.graphics.Typeface.DEFAULT_BOLD
        button.gravity = Gravity.CENTER
        button.minWidth = px(56)
        button.minHeight = px(48)
        button.setPadding(px(14), 0, px(14), 0)
        button.setOnClickListener { onStop() }
        addView(button, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginStart = px(12) })
        over.addOnAttachStateChangeListener(this)
    }

    private fun px(dp: Int) = (dp * density).roundToInt()

    fun show(text: String, stop: String?, color: Int) {
        if (label.text.toString() != text) label.text = text
        button.visibility = if (stop == null) GONE else VISIBLE
        if (stop == null || (button.text.toString() == stop && button.tag == color)) return
        button.text = stop
        button.tag = color
        // Looks smaller than it is, for a thumb.
        button.background = android.graphics.drawable.InsetDrawable(GradientDrawable().apply { cornerRadius = 16 * density; setColor(color) }, 0, px(8), 0, px(8))
    }

    /** `false`: the window it was to hang on is gone. */
    fun place(keyboard: Int, bar: Int): Boolean {
        val under = if (keyboard > 0) 0 else bar
        setPadding(px(16), 0, px(16), under)
        val width = resources.displayMetrics.widthPixels
        // The words take what the button leaves.
        label.maxWidth = width - px(32) - if (button.visibility == GONE) 0 else button.apply { measure(0, 0) }.measuredWidth + px(12)
        minimumHeight = px(48) + under
        measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.UNSPECIFIED)
        high = measuredHeight - under
        val flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        val params = WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT, measuredHeight, WindowManager.LayoutParams.TYPE_APPLICATION_PANEL, flags, PixelFormat.TRANSLUCENT)
        params.gravity = Gravity.BOTTOM
        params.y = keyboard
        params.token = over.windowToken ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) params.fitInsetsTypes = 0
        val now = layoutParams as? WindowManager.LayoutParams
        try {
            if (!isUp) windows.addView(this, params) else if (now?.y != params.y || now.height != params.height) windows.updateViewLayout(this, params)
            isUp = true
        } catch (_: WindowManager.BadTokenException) {
            return false
        }
        return true
    }

    fun leave() {
        over.removeOnAttachStateChangeListener(this)
        if (isUp) windows.removeViewImmediate(this)
        isUp = false
    }

    override fun onViewAttachedToWindow(v: View) {}

    /** Its window goes, and this one with it. */
    override fun onViewDetachedFromWindow(v: View) = leave()
}
