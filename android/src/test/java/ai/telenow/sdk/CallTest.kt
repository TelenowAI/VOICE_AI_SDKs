package ai.telenow.sdk

import ai.telenow.sdk.help.FakeApp
import ai.telenow.sdk.help.HelpOnCall
import ai.telenow.sdk.help.HelpState
import ai.telenow.sdk.help.Screen
import ai.telenow.sdk.help.button
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.net.ServerSocket
import java.util.concurrent.Callable
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/** A server that is a list of what was said to it. */
private class FakeLine(val says: Ear) : Line {
    val heard = CopyOnWriteArrayList<JSONObject>()
    val events get() = heard.map { it.getString("event") }
    override fun send(text: String) { heard += JSONObject(text) }
    override fun close(saying: String?) { if (saying != null) send(saying) }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class CallTest {
    private val main = Executors.newSingleThreadExecutor()
    private val scope = CoroutineScope(SupervisorJob() + main.asCoroutineDispatcher())
    private val lines = CopyOnWriteArrayList<FakeLine>()
    private val states = CopyOnWriteArrayList<CallState>()

    @After fun over() { main.shutdownNow() }

    private fun until(what: String, ok: () -> Boolean) {
        repeat(400) { if (ok()) return else Thread.sleep(10) }
        throw AssertionError("never: $what\n$states ${lines.map { it.heard }}")
    }

    private fun <T> onMain(work: () -> T): T = main.submit(Callable(work)).get()

    private fun call(options: TelenowCallOptions = TelenowCallOptions(sessionId = "s1", websocketUrl = "ws://here/ws")) =
        TelenowCall(options, null, main) { _, ear -> FakeLine(ear).also { lines += it } }.apply { onState = { states += it } }

    private fun started() = call().apply {
        start()
        until("a line") { lines.size == 1 && lines[0].heard.isNotEmpty() }
    }

    private fun same(expected: String, is_: JSONObject) = assertEquals(JSONObject(expected).toMap(), is_.toMap())
    private fun JSONObject.toMap() = keys().asSequence().associateWith { get(it).toString() }

    /** ★ A lost line does not end the call: the app says that it comes back, and then that it is back; the help with it. */
    @Test fun lostLine() {
        val app = FakeApp().apply { parts = { listOf(button("Book", 10f)) } }
        val it = started()
        var made: HelpOnCall? = null
        val off = onMain { it.attach { HelpOnCall(Screen(app, scope), scope, it::sendHelp, {}).also { made = it } } }
        same("""{"event":"start","sessionId":"s1","reconnectable":true}""", lines[0].heard[0])
        lines[0].says("""{"event":"connected"}""")
        until("what the app can do") { "page_can" in lines[0].events }
        assertTrue(lines[0].heard[1].getBoolean("app"))
        lines[0].says("""{"event":"page_may","may":["show","click"]}""")
        until("the list") { "page" in lines[0].events }
        assertEquals("Screen: Home\ne1 button \"Book\"", lines[0].heard[2].getString("page"))
        lines[0].says("""{"event":"page_act","n":7,"action":{"do":"click","id":"e1"}}""")
        until("the outcome") { "page_outcome" in lines[0].events }
        same("""{"event":"page_outcome","n":7,"ok":true,"message":"\"Book\" was pressed."}""", lines[0].heard.last())

        lines[0].says(null)
        until("a new line") { lines.size == 2 && lines[1].heard.isNotEmpty() }
        same("""{"event":"start","sessionId":"s1","reconnectable":true,"resume":true}""", lines[1].heard[0])
        lines[1].says("""{"event":"connected","resumed":true}""")
        until("what the app can do, again") { "page_can" in lines[1].events }
        lines[1].says("""{"event":"page_may","may":["show"]}""")
        until("the list, again") { "page" in lines[1].events }
        onMain { made!!.stop() }
        it.stop()
        it.stop()
        until("the end") { states.lastOrNull() == CallState.ENDED }
        assertEquals("a hang-up is no lost line: the server does not wait", listOf("start", "page_can", "page", "page_off", "stop"), lines[1].events)
        assertEquals(listOf(CallState.CONNECTING, CallState.LIVE, CallState.RECONNECTING, CallState.LIVE, CallState.ENDED), states.toList())
        assertFalse(onMain { app.begun })
        assertEquals(HelpState.OFF, onMain { made!!.state })
        onMain { off() }
    }

    /** The owner does not allow it: nothing is read. Then the server ends the call, and a new one begins anew. */
    @Test fun notAllowedAndAgain() {
        val app = FakeApp()
        val it = started()
        var warned = ""
        onMain { it.attach { HelpOnCall(Screen(app, scope), scope, it::sendHelp, {}, { why -> warned = why }) } }
        lines[0].says("""{"event":"connected"}""")
        lines[0].says("""{"event":"page_may","may":[]}""")
        until("why") { "Help in your mobile app" in warned }
        assertEquals(0, onMain { app.looks })
        lines[0].says("""{"event":"session_end"}""")
        until("the end") { states.lastOrNull() == CallState.ENDED }
        it.start()
        until("a new call") { lines.size == 2 && lines[1].heard.isNotEmpty() }
        assertFalse(lines[1].heard[0].has("resume"))
        // The first call's line has nothing to say here any more.
        lines[0].says("""{"event":"session_end"}""")
        lines[1].says("""{"event":"ping","t":5}""")
        until("the answer to a ping") { "pong" in lines[1].events }
        until("the second call") { states.last() == CallState.LIVE }
        lines[1].says("""{"event":"connected"}""")
        until("the help in the second call too") { "page_can" in lines[1].events }
        it.stop()
    }

    @Test fun noSession() {
        val why = CopyOnWriteArrayList<TelenowException>()
        val it = call(TelenowCallOptions())
        it.onError = { why += it }
        it.start()
        until("the error") { states.toList() == listOf(CallState.CONNECTING, CallState.ERROR) }
        assertEquals(TelenowException.Reason.NO_CREDENTIALS, why.single().reason)
        val far = call(TelenowCallOptions(token = "t", baseUrl = "http://127.0.0.1:1"))
        far.onError = { why += it }
        far.start()
        until("the second error") { why.size == 2 }
        assertEquals(TelenowException.Reason.NO_SESSION, why[1].reason)
    }

    /** What the server is asked when a call begins. It answers with nothing that can be used. */
    private fun asked(options: (String) -> TelenowCallOptions, app: Map<String, String>?): JSONObject = ServerSocket(0).use { server ->
        server.soTimeout = 5000
        TelenowCall(options("http://127.0.0.1:${server.localPort}"), null, main, app) { _, ear -> FakeLine(ear) }.start()
        server.accept().use { visitor ->
            val said = visitor.getInputStream().bufferedReader()
            val length = generateSequence { said.readLine() }.takeWhile { it.isNotEmpty() }
                .first { it.startsWith("content-length:", ignoreCase = true) }.substringAfter(':').trim().toInt()
            generateSequence { said.readLine() }.takeWhile { it.isNotEmpty() }.count()
            val body = String(CharArray(length) { said.read().toChar() })
            visitor.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".toByteArray())
            JSONObject(body)
        }
    }

    /** ★ A call the SDK starts says that the app has the help, and which app it is, never on a public link. */
    @Test fun whichApp() {
        val app = TelenowCall.thisApp(RuntimeEnvironment.getApplication())!!
        assertEquals(listOf("android", RuntimeEnvironment.getApplication().packageName), listOf(app["platform"], app["id"]))
        same("""{"variables":{},"appHelp":true,"app":${JSONObject(app)}}""", asked({ TelenowCallOptions(token = "t", baseUrl = it, appHelp = true) }, app))
        same("""{"variables":{},"appHelp":true}""", asked({ TelenowCallOptions(token = "t", baseUrl = it, appHelp = true) }, null))
        same("""{"variables":{}}""", asked({ TelenowCallOptions(token = "t", baseUrl = it) }, app))
        same("""{"variables":{}}""", asked({ TelenowCallOptions(publicSlug = "clinic", baseUrl = it, appHelp = true) }, app))
    }

    /** Hung up before it began: no line, and no error. */
    @Test fun hungUpAtOnce() {
        val it = call()
        it.start()
        it.stop()
        until("the end") { states.lastOrNull() == CallState.ENDED }
        Thread.sleep(100)
        assertTrue(lines.all { line -> line.events == listOf("start", "stop") })
        assertEquals(listOf(CallState.CONNECTING, CallState.ENDED), states.toList())
    }
}
