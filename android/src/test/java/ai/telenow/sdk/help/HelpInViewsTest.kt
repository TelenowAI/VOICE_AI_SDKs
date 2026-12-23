package ai.telenow.sdk.help

import ai.telenow.sdk.Ear
import ai.telenow.sdk.Line
import ai.telenow.sdk.TelenowCall
import ai.telenow.sdk.TelenowCallOptions
import android.app.AlertDialog
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.text.InputFilter
import android.text.InputType
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.DatePicker
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.NumberPicker
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView
import android.widget.TimePicker
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.widget.Toolbar
import com.google.android.material.bottomnavigation.BottomNavigationView
import com.google.android.material.textfield.MaterialAutoCompleteTextView
import com.google.android.material.textfield.TextInputEditText
import com.google.android.material.textfield.TextInputLayout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.Duration
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executor

/** On a phone that is simulated: real views of Android and of Material. Android 9 too: it has no list of the windows. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [28, 35], qualifiers = "w400dp-h800dp")
class HelpInViewsTest {
    private val heard = CopyOnWriteArrayList<JSONObject>()
    private lateinit var ear: Ear
    private lateinit var activity: AppCompatActivity
    private val help = AgentHelp()
    private var asked = 0
    private lateinit var call: TelenowCall

    private val pages get() = heard.filter { it.optString("event") == "page" }.map { it.getString("page") }
    private val page get() = pages.last()

    private val nothing = Canvas(Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888))

    /** The simulated phone draws a window only once, and lists move as they are drawn. */
    private fun pass(ms: Long) {
        for (frame in 0 until ms step 20) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(20))
            Windows.seen().filter { it.isDirty }.forEach { it.draw(nothing) }
        }
    }

    private fun until(what: String, ok: () -> Boolean) {
        repeat(300) {
            if (ok()) return
            pass(20)
            Thread.sleep(1)
        }
        throw AssertionError("never: $what\n${pages.lastOrNull()}")
    }

    private fun show(fill: LinearLayout.() -> Unit): LinearLayout {
        activity = Robolectric.buildActivity(AppCompatActivity::class.java).also { it.get().setTheme(com.google.android.material.R.style.Theme_Material3_Light_NoActionBar) }.setup().get()
        val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        activity.setContentView(column)
        column.fill()
        val main = Handler(Looper.getMainLooper())
        call = TelenowCall(TelenowCallOptions(sessionId = "s", websocketUrl = "ws://here"), null, Executor { main.post(it) }) { _, it ->
            ear = it
            object : Line {
                override fun send(text: String) { heard += JSONObject(text) }
                override fun close(saying: String?) {}
            }
        }
        help.call = call
        call.start()
        until("the start") { heard.isNotEmpty() }
        ear("""{"event":"connected"}""")
        until("what the app can do") { heard.any { it.optString("event") == "page_can" } }
        ear(JSONObject().put("event", "page_may").put("may", JSONArray(HELPS)).toString())
        until("the list") { pages.isNotEmpty() }
        return column
    }

    private fun ask(action: String): JSONObject {
        val n = ++asked
        ear("""{"event":"page_act","n":$n,"action":$action}""")
        fun outcome() = heard.firstOrNull { it.optString("event") == "page_outcome" && it.optInt("n") == n }
        until("an answer to $action") { outcome() != null }
        return outcome()!!
    }

    private fun id(words: String) = page.lines().firstOrNull { words in it }?.substringBefore(' ') ?: throw AssertionError("no $words in\n$page")
    private fun fill(words: String, text: String) = ask("""{"do":"fill","fields":[{"id":"${id(words)}","text":"$text"}]}""").getString("message")
    private fun press(words: String) = ask("""{"do":"click","id":"${id(words)}"}""").getString("message")
    private fun has(vararg lines: String) = lines.forEach { line -> assertTrue("$line\n$page", page.lines().any { it.substringAfter(' ') == line || it == line }) }

    @After fun over() {
        call.stop()
        help.call = null
        pass(100)
    }

    /** ★ Fields: what they are called, what is typed into them, and what is never typed into them. */
    @Test fun fields() {
        var opened = 0
        val typed = mutableListOf<String>()
        show {
            addView(TextInputLayout(activity).apply { hint = "Full name"; addView(TextInputEditText(context)) })
            addView(TextView(activity).apply { text = "City" })
            addView(EditText(activity).apply { addTextChangedListener(onText { typed += it }); inputType = InputType.TYPE_CLASS_TEXT })
            addView(EditText(activity).apply { hint = "Age"; inputType = InputType.TYPE_CLASS_NUMBER; error = "Too young"; setText("5"); error = "Too young" })
            addView(TextInputLayout(activity).apply { hint = "Secret word"; addView(TextInputEditText(context).apply { inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD; setText("abc") }) })
            addView(EditText(activity).apply { hint = "Card number"; setText("4111") })
            addView(EditText(activity).apply { hint = "Day of the visit"; isFocusable = false; setOnClickListener { opened++ } })
            // It takes letters only, and keeps what it has.
            addView(EditText(activity).apply { hint = "Code word"; setText("Marigold"); filters = arrayOf(InputFilter { new, _, _, _, _, _ -> if (new.any(Char::isDigit)) "Marigold" else null }) })
            addView(TextInputLayout(activity, null, com.google.android.material.R.attr.textInputOutlinedExposedDropdownMenuStyle).apply {
                hint = "Doctor"
                addView(MaterialAutoCompleteTextView(context).apply {
                    inputType = InputType.TYPE_NULL
                    setSimpleItems(arrayOf("Dr Rao", "Dr Iyer"))
                    setOnItemClickListener { list, _, at, _ -> typed += "chose ${list.getItemAtPosition(at)}" }
                })
            })
        }
        has(
            "field \"Full name\" empty", "field \"City\" empty", "field \"Age\" filled, a number, marked as wrong", "! Too young", "field \"Secret word\" only the user fills this in",
            "field \"Card number\" only the user fills this in", "button \"Day of the visit\" empty", "choice \"Doctor\" empty: Dr Rao | Dr Iyer",
        )
        typed.clear()
        assertEquals("\"Full name\" is filled in.", fill("Full name", "Asha Rao"))
        assertEquals("\"City\" is filled in.", fill("City", "Pune"))
        assertEquals("\"Doctor\" is now 'Dr Iyer'.", fill("Doctor", "dr iyer"))
        assertEquals(listOf("Pune", "chose Dr Iyer"), typed)
        assertEquals("\"Code word\" did not take that. It may need another format.", fill("Code word", "1234"))
        assertTrue(fill("Card number", "1").contains("is private"))
        assertTrue(fill("Secret", "1").contains("is private"))
        press("Day of the visit")
        assertEquals(1, opened)
        // What the user has typed is never told.
        for (own in listOf("4111", "abc", "Marigold")) assertFalse(heard.any { own in it.toString() })
    }

    /** ★ What is ticked, chosen, turned and slid: the app hears of it as from a finger. */
    @Test @Suppress("UseSwitchCompatOrMaterialCode") fun choices() {
        val said = mutableListOf<String>()
        show {
            addView(CheckBox(activity).apply { text = "I agree"; setOnCheckedChangeListener { _, on -> said += "agree $on" } })
            addView(LinearLayout(activity).apply {
                val shows = Switch(activity).apply { isClickable = false; isFocusable = false }
                addView(TextView(activity).apply { text = "Remind me" })
                addView(shows)
                setOnClickListener { shows.isChecked = !shows.isChecked; said += "remind ${shows.isChecked}" }
            })
            addView(TextView(activity).apply { text = "Time of day" })
            addView(RadioGroup(activity).apply {
                for (one in listOf("Morning", "Evening")) addView(RadioButton(activity).apply { text = one; id = View.generateViewId() })
                setOnCheckedChangeListener { group, id -> said += "${group.findViewById<RadioButton>(id).text}" }
            })
            class Clinic(val name: String)
            addView(Spinner(activity).apply {
                contentDescription = "Clinic"
                adapter = object : ArrayAdapter<Clinic>(activity, android.R.layout.simple_spinner_item, listOf(Clinic("North"), Clinic("South"))) {
                    override fun getView(at: Int, old: View?, list: ViewGroup) = (super.getView(at, old, list) as TextView).apply { text = getItem(at)?.name }
                }
            })
            addView(TextView(activity).apply { text = "Pain" })
            addView(SeekBar(activity).apply { max = 10; setOnSeekBarChangeListener(onSlide { n, finger -> said += "pain $n $finger" }) })
            addView(TextView(activity).apply { text = "Guests" })
            addView(NumberPicker(activity).apply { minValue = 1; maxValue = 4; setOnValueChangedListener { _, _, now -> said += "guests $now" } }, LinearLayout.LayoutParams(200, 150))
        }
        has(
            "box \"I agree\" not ticked", "box \"Remind me\" not ticked", "choice \"Time of day\" empty: Morning | Evening", "choice \"Clinic\" now 'North': North | South",
            "field \"Pain\" a number from 0 to 10, now 0", "field \"Guests\" a number from 1 to 4, now 1",
        )
        assertEquals("\"I agree\" is ticked.", fill("I agree", "yes"))
        assertEquals("\"Remind me\" is ticked.", fill("Remind me", "on"))
        assertEquals("\"Time of day\" is now 'Evening'.", fill("Time of day", "evening"))
        assertEquals("\"Clinic\" is now 'South'.", fill("Clinic", "South"))
        assertEquals("\"Pain\" is filled in.", fill("Pain", "7"))
        assertEquals("It takes a number from 0 to 10.", fill("Pain", "11"))
        assertEquals("\"Guests\" is filled in.", fill("Guests", "3"))
        assertEquals(listOf("agree true", "remind true", "Evening", "pain 7 true", "guests 3"), said)
    }

    /** ★ A field right under the title of the screen keeps its own name. */
    @Test fun underTheTitle() {
        show {
            addView(Toolbar(context).apply { title = "Your details"; minimumHeight = 0 })
            addView(EditText(context).apply { hint = "Full name" })
        }
        has("Screen: Your details", "field \"Full name\" empty")
    }

    @Test fun dayAndTime() {
        lateinit var day: DatePicker
        lateinit var time: TimePicker
        show {
            val small = android.view.ContextThemeWrapper(activity, android.R.style.Theme_Holo_Light)
            addView(TextView(activity).apply { text = "Day" })
            addView(DatePicker(small).apply { day = this; updateDate(2027, 0, 5); minDate = java.util.GregorianCalendar(2027, 0, 2).timeInMillis }, LinearLayout.LayoutParams(390, 250))
            addView(TextView(activity).apply { text = "Time" })
            addView(TimePicker(small).apply { time = this }, LinearLayout.LayoutParams(390, 250))
        }
        has("field \"Day\" a date: write YYYY-MM-DD", "field \"Time\" a time: write HH:MM")
        assertEquals("\"Day\" is filled in.", fill("\"Day\"", "2027-02-14"))
        assertEquals("2027-1-14", "${day.year}-${day.month}-${day.dayOfMonth}")
        assertEquals("There is no such day.", fill("\"Day\"", "2027-02-30"))
        assertEquals("The earliest it takes is 2027-01-02.", fill("\"Day\"", "2027-01-01"))
        assertEquals("\"Time\" is filled in.", fill("\"Time\"", "17:30"))
        assertEquals("17:30", "${time.hour}:${time.minute}")
    }

    /** ★ Buttons, bars and headings by the names the user reads; and nothing that is hidden, covered, private or only there for looks. */
    @Test fun buttons() {
        var pressed = ""
        val column = show {
            addView(Toolbar(activity).apply { title = "Book a visit" })
            addView(TextView(activity).apply { text = "Your details"; agentRole = AgentRole.HEADING })
            addView(ImageButton(activity).apply { contentDescription = "Search"; setImageResource(android.R.drawable.ic_menu_search); setOnClickListener { pressed = "search" } })
            addView(Button(activity).apply { text = "Pay"; isEnabled = false })
            addView(Button(activity).apply { text = "Gone"; visibility = View.INVISIBLE })
            addView(LinearLayout(activity).apply { agentPrivate = true; addView(Button(activity).apply { text = "Blood group: B+"; setOnClickListener {} }) })
            addView(LinearLayout(activity).apply { isClickable = true; addView(TextView(activity).apply { text = "Only words" }) })
            addView(TextView(activity).apply { text = "Saved"; accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE })
            addView(BottomNavigationView(activity).apply {
                menu.add(0, 1, 0, "Home").setIcon(android.R.drawable.ic_menu_view)
                menu.add(0, 2, 1, "Visits").setIcon(android.R.drawable.ic_menu_view)
                setOnItemSelectedListener { pressed = "${it.title}"; true }
            })
        }
        assertEquals("Screen: Book a visit", page.lines()[0])
        has("# Your details", "button \"Search\"", "button \"Pay\" disabled", "! Saved", "button \"Home\" chosen", "button \"Visits\"")
        for (no in listOf("Gone", "Blood", "Only words")) assertFalse(page, no in page)
        assertEquals("\"Pay\" is disabled now. Something else may have to be done first.", press("Pay"))
        press("Search")
        assertEquals("search", pressed)
        press("Visits")
        assertEquals("Visits", pressed)

        // Another screen over it, as fragments do it.
        val before = pages.size
        (column.parent as ViewGroup).addView(FrameLayout(activity).apply { setBackgroundColor(Color.WHITE); agentScreen = "Details"; addView(Button(activity).apply { text = "Back"; setOnClickListener {} }, 300, 100) })
        until("the other screen") { pages.size > before && "Back" in page }
        assertEquals("Screen: Details\ne", page.take(17))
        assertFalse(page, "Search" in page)
    }

    /** ★ A question of the app: all that counts now, with its words; and a list in one. */
    @Test fun questions() {
        var said = ""
        show { addView(Button(activity).apply { text = "Behind"; setOnClickListener {} }) }
        AlertDialog.Builder(activity).setTitle("Book with Dr Iyer?").setMessage("On Monday at 10.").setPositiveButton("Yes, book it") { _, _ -> said = "yes" }.setNegativeButton("Not yet", null).show()
        until("the question") { "# Book with Dr Iyer?" in page }
        has("! On Monday at 10.", "button \"Yes, book it\"", "button \"Not yet\"")
        assertFalse(page, "Behind" in page)
        press("Yes, book it")
        until("the end of it") { "Behind" in page }
        assertEquals("yes", said)
        AlertDialog.Builder(activity).setTitle("Which one?").setItems(arrayOf("North", "South")) { _, at -> said = "$at" }.show()
        until("the list") { "button \"South\"" in page }
        press("South")
        assertEquals("1", said)
    }

    /** ★ What is far down is scrolled to first, and the user sees the ring there; the note leaves the app its room. */
    @Test fun scrollsAndRings() {
        var pressed = 0
        lateinit var book: Button
        lateinit var scroll: ScrollView
        show {
            scroll = ScrollView(activity).apply {
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(TextView(activity).apply { text = "Long"; height = 3000 })
                    addView(Button(activity).apply { book = this; text = "Book"; setOnClickListener { pressed++ } })
                })
            }
            addView(scroll, LinearLayout.LayoutParams(-1, -1))
        }
        assertEquals("\"Book\" was pressed.", press("Book"))
        assertEquals(1, pressed)
        assertTrue("${boxOf(book)}", boxOf(book).bottom <= 800)
        assertEquals("Already at the bottom.", ask("""{"do":"scroll","to":"bottom"}""").getString("message"))
        assertEquals("Scrolled to the top.", ask("""{"do":"scroll","to":"top"}""").getString("message"))

        val content = activity.findViewById<View>(android.R.id.content)
        assertTrue("room for the note", content.paddingBottom >= 48)
        help.stop()
        assertEquals("page_off", heard.last().getString("event"))
        val before = pages.size
        scroll.scrollTo(0, 500)
        pass(2000)
        assertEquals("nothing more is sent", before, pages.size)
        call.stop()
        pass(100)
        assertEquals("the app has its room back", 0, content.paddingBottom)
    }

    /** Rows of a list, and of one that is longer than the screen. */
    @Test fun rows() {
        var chose = -1
        show {
            addView(ListView(activity).apply {
                adapter = ArrayAdapter(activity, android.R.layout.simple_list_item_1, (1..60).map { "Visit $it" })
                setOnItemClickListener { _, _, at, _ -> chose = at }
            }, LinearLayout.LayoutParams(-1, 700))
        }
        has("button \"Visit 1\"", "(there may be more further down: scroll to see it)")
        press("\"Visit 3\"")
        assertEquals(2, chose)
        assertEquals("Scrolled to the bottom.", ask("""{"do":"scroll","to":"bottom"}""").getString("message"))
        until("the last one") { "\"Visit 60\"" in page }
        press("\"Visit 60\"")
        assertEquals(59, chose)
    }

    private fun onText(then: (String) -> Unit) = object : android.text.TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
        override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
        override fun afterTextChanged(s: android.text.Editable?) = then("$s")
    }

    private fun onSlide(then: (Int, Boolean) -> Unit) = object : SeekBar.OnSeekBarChangeListener {
        override fun onProgressChanged(bar: SeekBar, now: Int, finger: Boolean) = then(now, finger)
        override fun onStartTrackingTouch(bar: SeekBar) {}
        override fun onStopTrackingTouch(bar: SeekBar) {}
    }
}
