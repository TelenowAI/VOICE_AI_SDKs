// The help on the screen in the real app on a simulated phone, over a real web socket: the agent's wishes come from a stand-in
// for the server. `SHOTS`: a folder for pictures of what the user sees.
package ai.telenow.example

import android.Manifest
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inspector.WindowInspector
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowAudioRecord
import java.io.File
import java.time.Duration
import java.util.concurrent.CopyOnWriteArrayList

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w411dp-h820dp-xhdpi")
class ClinicTest {
    private val server = MockWebServer()
    private val said = CopyOnWriteArrayList<JSONObject>()
    @Volatile private var socket: WebSocket? = null
    private var asked = 0
    private lateinit var clinic: Clinic

    private val pages get() = said.filter { it.optString("event") == "page" }.map { it.getString("page") }
    private val page get() = pages.lastOrNull() ?: ""

    private val nothing = Canvas(Bitmap.createBitmap(822, 1640, Bitmap.Config.ARGB_8888))

    /** A frame. The simulated phone draws a window only once, and lists move and are laid out again as they are drawn. */
    private fun passes() {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(20))
        WindowInspector.getGlobalWindowViews().filter { it.isDirty }.forEach { it.draw(nothing) }
        Thread.sleep(3)
    }

    private fun until(what: String, ok: () -> Boolean) {
        val end = System.nanoTime() + 15_000_000_000
        while (System.nanoTime() < end) {
            if (ok()) return
            passes()
        }
        throw AssertionError("never: $what\n$page")
    }

    private fun says(message: String) { socket!!.send(message) }
    private fun has(vararg lines: String) = lines.forEach { line -> assertTrue("$line\n$page", page.lines().any { it.substringAfter(' ') == line || it == line }) }
    private fun id(words: String) = page.lines().firstOrNull { words in it }?.substringBefore(' ') ?: throw AssertionError("no $words in\n$page")

    private fun ask(action: String): JSONObject {
        val n = ++asked
        says("""{"event":"page_act","n":$n,"action":$action}""")
        fun outcome() = said.firstOrNull { it.optString("event") == "page_outcome" && it.optInt("n") == n }
        until("an answer to $action") { outcome() != null }
        return outcome()!!
    }

    private fun open(name: String) = ask("""{"do":"open","page":"$name"}""").getString("message")
    private fun press(words: String) = ask("""{"do":"click","id":"${id(words)}"}""").getString("message")

    /** All windows of the app, one over the other, as the user sees them. */
    private fun shot(name: String) {
        println("----- $name\n$page")
        val folder = System.getenv("SHOTS") ?: return
        val picture = Bitmap.createBitmap(822, 1640, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        for (window in WindowInspector.getGlobalWindowViews().filter { it.isShown }) {
            val params = window.layoutParams as WindowManager.LayoutParams
            if (params.flags and WindowManager.LayoutParams.FLAG_DIM_BEHIND != 0) canvas.drawColor(0x99000000.toInt())
            // Where a real phone puts it: this one leaves every window in the corner.
            val at = Rect()
            Gravity.apply(if (params.gravity == 0) Gravity.CENTER else params.gravity, window.width, window.height, Rect(0, 0, 822, 1640), at)
            canvas.save()
            canvas.translate(at.left.toFloat(), at.top.toFloat())
            window.draw(canvas)
            canvas.restore()
        }
        File(folder, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Before fun begin() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse =
                if (request.path != "/ws") MockResponse().setBody("""{"sessionId":"s1","websocketUrl":"ws://${server.hostName}:${server.port}/ws"}""")
                else MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) { socket = webSocket }
                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null) }
                    override fun onMessage(webSocket: WebSocket, text: String) {
                        val message = JSONObject(text)
                        said += message
                        when (message.getString("event")) {
                            "start" -> webSocket.send("""{"event":"connected"}""")
                            "page_can" -> webSocket.send("""{"event":"page_may","may":["show","scroll","fill","select","click","open"]}""")
                        }
                    }
                })
        }
        server.start()
        backend = "http://${server.hostName}:${server.port}/"
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.RECORD_AUDIO)
        // As quick as a real microphone, and silent.
        ShadowAudioRecord.setSource(object : ShadowAudioRecord.AudioRecordSource {
            override fun readInShortArray(samples: ShortArray, from: Int, count: Int, waits: Boolean): Int {
                Thread.sleep(20)
                return count
            }
        })
        val activity = Robolectric.buildActivity(ClinicActivity::class.java).setup().get()
        clinic = androidx.lifecycle.ViewModelProvider(activity)[Clinic::class.java]
        clinic.talk()
        until("the list") { "End the call" in page }
    }

    @After fun end() {
        clinic.call?.stop()
        until("the end") { clinic.call == null }
        server.shutdown()
    }

    /** ★ One call from the start to the end. (One test: Compose's clock runs once in a process without its own test rule.) */
    @Test fun wholeCall() {
        form()
        list()
        lostLineAndStop()
    }

    /** Compose: what is seen of a form, what is filled in, and what the app makes of it. */
    private fun form() {
        assertEquals("Screen: Home", page.lines()[0])
        has("# Lotus Clinic", "button \"End the call\"", "button \"Home\" chosen", "- \"My bookings\" (only after logging in): your visits, and how to cancel one")
        shot("1-home")
        assertEquals("\"Book a visit\" is open.", open("Book a visit"))
        until("the form") { "field \"Full name\" empty" in page }
        shot("2-form")
        has(
            "field \"Phone\" empty", "field \"Anything we should know?\" empty", "choice \"Doctor\" empty: Dr Rao | Dr Iyer | Dr Khan", "box \"Remind me by SMS\" not ticked",
            "field \"Card number\" only the user fills this in", "button \"Book\"", "button \"Book a visit\" chosen",
        )
        val fields = listOf("Full name" to "Asha Rao", "Phone" to "9876543210", "Doctor" to "Dr Iyer", "Remind me" to "on").joinToString(",") { """{"id":"${id("\"${it.first}")}","text":"${it.second}"}""" }
        assertEquals(
            "\"Full name\" is filled in. \"Phone\" now says '98765 43210'. \"Doctor\" is now 'Dr Iyer'. \"Remind me by SMS\" is ticked.",
            ask("""{"do":"fill","fields":[$fields]}""").getString("message"),
        )
        shot("3-filled")
        assertTrue("is private" in ask("""{"do":"fill","fields":[{"id":"${id("Card number")}","text":"4111"}]}""").getString("message"))

        // Far below: it scrolls there first. Then the app asks.
        assertEquals("\"Book\" was pressed.", press("button \"Book\""))
        until("the question") { "# Book with Dr Iyer?" in page }
        shot("4-question")
        assertFalse("what is behind the question is not for the user now", "Full name" in page)
        press("Yes, book it")
        until("the login") { page.startsWith("Screen: Log in") }
        assertEquals("Dr Iyer", clinic.booked)
        has("field \"Password\" only the user fills this in")
    }

    /** An ordinary list of views in the same app. What is private is not told. */
    private fun list() {
        assertEquals("\"Home\" is open.", open("Home"))
        assertEquals("The app has opened \"Log in\" instead.", open("My bookings"))
        press("button \"Log in\"")
        until("the visits") { "button \"Cancel Visit 3\"" in page }
        shot("5-visits")
        assertFalse(page, "Blood group" in page)
        has("(there may be more further down: scroll to see it)")
        press("Cancel Visit 3\"")
        until("one visit less") { "Cancel Visit 4\"" in page && "Cancel Visit 3\"" !in page }
        assertEquals("Scrolled to the bottom.", ask("""{"do":"scroll","to":"bottom"}""").getString("message"))
        until("the last visit") { "Cancel Visit 60\"" in page }
    }

    /** A line that is lost comes back; the user stops the help, and the call goes on. */
    private fun lostLineAndStop() {
        assertEquals("\"Home\" is open.", open("Home"))
        val lists = pages.size
        socket!!.close(1011, "gone")
        until("the way back") { clinic.state == "reconnecting" }
        until("the same call again") { said.count { it.optString("event") == "start" } == 2 && said.count { it.optString("event") == "page_can" } == 2 }
        assertTrue(said.last { it.optString("event") == "start" }.getBoolean("resume"))
        until("the list again") { pages.size > lists }
        ask("""{"do":"show","id":"${id("End the call")}"}""")
        shot("6-ring")
        fun words(view: View): List<View> = if (view is android.view.ViewGroup) (0 until view.childCount).flatMap { words(view.getChildAt(it)) } else listOf(view)
        val note = WindowInspector.getGlobalWindowViews().flatMap(::words).filterIsInstance<android.widget.TextView>()
        assertTrue(note.any { "${it.text}" == "I can see this screen and help you on it." })
        note.first { "${it.text}" == "Stop" }.performClick()
        until("the stop") { said.any { it.optString("event") == "page_off" } }
        shot("7-stopped")
        val before = pages.size
        clinic.tab = "Book a visit"
        repeat(100) { passes() }
        assertEquals("nothing more of the screen is sent", before, pages.size)
        assertEquals("live", clinic.state)
    }
}
