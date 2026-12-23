package ai.telenow.sdk.help

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Without a phone, and with a clock that does not make us wait. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ScreenTest {
    private val app = FakeApp()
    private val lists = mutableListOf<String>()
    private lateinit var screen: Screen

    private suspend fun TestScope.begin(may: List<String> = HELPS) {
        screen = Screen(app, this)
        screen.begin(may) { lists += it }
        delay(1)
    }

    private suspend fun act(action: String): Outcome {
        var outcome: Outcome? = null
        screen.act(JSONObject(action)) { outcome = it }.join()
        return outcome!!
    }

    /** ★ One thing a line, from the top down, each with a name that stays. */
    @Test fun theList() = runTest {
        app.screens = listOf(AppScreen("Home"), AppScreen("My bookings", "your visits", login = true))
        app.parts = {
            listOf(
                button("Right", 200f, left = 200f),
                button("Left", 205f),
                field("Full name", 100f) {},
                Part("h", Kind.HEADING, "Details", at(50f)),
                choice("Doctor", 150f, (1..17).map { "Dr $it" }),
            )
        }
        begin()
        assertEquals(
            listOf(
                """
                Screen: Home
                # Details
                e1 field "Full name" empty
                e2 choice "Doctor" empty: ${(1..15).joinToString(" | ") { "Dr $it" }} | … 2 more
                e3 button "Left"
                e4 button "Right"
                Other screens:
                - "My bookings" (only after logging in): your visits
                """.trimIndent(),
            ),
            lists,
        )
        app.parts = { listOf(button("New", 10f), button("Right", 200f)) }
        screen.changed()
        delay(400)
        assertEquals(listOf("e5 button \"New\"", "e4 button \"Right\""), lists.last().lines().subList(1, 3))
    }

    /** ★ Before the owner's leave is known, and after the end. */
    @Test fun nobodyReads() = runTest {
        app.parts = { listOf(button("Book", 10f)) }
        screen = Screen(app, this)
        screen.changed()
        delay(2000)
        assertEquals(0, app.looks)
        begin()
        assertTrue(app.begun)
        screen.changed()
        screen.end()
        val before = app.looks
        app.parts = { emptyList() }
        screen.changed()
        delay(2000)
        assertEquals(before, app.looks)
        assertFalse(app.begun)
        assertEquals("The user has turned help on the screen off.", act("""{"do":"click","id":"e1"}""").message)
        assertEquals(1, lists.size)
    }

    /** ★ What the owner did not allow is refused here too. */
    @Test fun notAllowed() = runTest {
        var pressed = 0
        app.parts = { listOf(button("Book", 10f) { pressed++ }) }
        begin(listOf("show"))
        for (action in listOf("""{"do":"click","id":"e1"}""", """{"do":"fill","fields":[{"id":"e1","text":"x"}]}""", """{"do":"open","page":"Home"}""", """{"do":"run","code":"x"}""", "{}")) {
            assertFalse(action, act(action).ok)
        }
        assertEquals(0, pressed)
        assertTrue(act("""{"do":"show","id":"e1"}""").ok)
        assertEquals("Book", app.ringed?.label)
    }

    /** ★ It fills in and chooses, and says what the app made of it; a private one is shown, never filled. */
    @Test fun fills() = runTest {
        val into = mutableListOf<String>()
        app.parts = {
            listOf(
                field("Name", 10f) { into += it },
                field("Phone", 60f, writes = { "${it.take(5)} ${it.drop(5)}" }) { into += it },
                field("Date", 110f, writes = { "" }) { into += it },
                field("Card number", 160f, isPrivate = true) { into += it },
                choice("Doctor", 210f, listOf("Dr Rao", "Dr Iyer", "Dr Ivanov")),
            )
        }
        begin()
        val texts = listOf("e1" to "Asha", "e3" to "tomorrow", "e4" to "4111", "e2" to "1234567890", "e9" to "x")
        assertEquals(
            Outcome(
                false,
                "\"Name\" is filled in. \"Date\" did not take that. It may need another format. " +
                    "\"Card number\" is private: ask the user to fill it in themself, and do not ask them to say it. \"Phone\" now says '12345 67890'. " +
                    "There is no e9 on the screen. Use a name from the latest list.",
            ),
            act("""{"do":"fill","fields":[${texts.joinToString(",") { """{"id":"${it.first}","text":"${it.second}"}""" }}]}"""),
        )
        assertEquals(listOf("Name=Asha", "Date=", "Phone=12345 67890"), into)
        assertEquals("\"Doctor\" is now 'Dr Iyer'.", act("""{"do":"select","id":"e5","option":"dr iy"}""").message)
        assertEquals("\"Doctor\" has no 'Dr I'. It has: Dr Rao | Dr Iyer | Dr Ivanov", act("""{"do":"select","id":"e5","option":"Dr I"}""").message)
        assertTrue(act("""{"do":"show","id":"e4"}""").ok)
    }

    /** ★ A name that is late hits nothing else. */
    @Test fun late() = runTest {
        var pressed = ""
        app.parts = { listOf(button("Cancel visit 20", 10f) { pressed = "20" }) }
        begin()
        app.parts = { listOf(button("Cancel visit 21", 10f) { pressed = "21" }) }
        assertEquals("e1 is no longer on the screen. Use a name from the latest list.", act("""{"do":"click","id":"e1"}""").message)
        assertEquals("", pressed)
    }

    /** ★ The login in the way: the agent soon hears which screen came instead. */
    @Test fun opens() = runTest {
        app.screens = listOf(AppScreen("Home"), AppScreen("My bookings"))
        app.open = { app.here = if (it == "My bookings") "Log in" else it }
        begin()
        val began = currentTime
        assertEquals(
            listOf(
                "The app has opened \"Log in\" instead.", "\"Home\" is open.", "\"Home\" is open already.",
                "The app has no screen 'Admin'. Use a name from \"Other screens\".",
            ),
            listOf("my bookings", "Home", "Home", "Admin").map { act("""{"do":"open","page":"$it"}""").message },
        )
        assertTrue("${currentTime - began} ms", currentTime - began < 1500)
    }

    /** ★ What is further down is scrolled into view first, also from under the keyboard. */
    @Test fun bringsIntoView() = runTest {
        val list = FakeList("list", Box(0f, 100f, 400f, 800f))
        var at = 0f
        app.parts = {
            listOf(button("Top", 120 - list.offset, areas = listOf(list)), button("Book", 1500 - list.offset, areas = listOf(list)) { at = 1500 - list.offset })
        }
        begin()
        act("""{"do":"click","id":"e2"}""")
        assertEquals("as far as the list goes", 500f, at)
        app.bottom = 400f
        app.parts = { listOf(button("Send", 500f)) }
        act("""{"do":"scroll","to":"down"}""")
        act("""{"do":"show","id":"e3"}""")
        assertEquals(1, app.hidden)
    }

    @Test fun scrolls() = runTest {
        val small = FakeList("small", Box(0f, 0f, 400f, 50f), end = 20f)
        val big = FakeList("big", Box(0f, 100f, 400f, 600f), end = 600f, lazy = true)
        app.parts = { listOf(button("A", 0f, areas = listOf(small)), button("B", 100f, areas = listOf(big))) }
        begin()
        assertTrue("(there may be more further down: scroll to see it)" in lists[0])
        assertEquals(
            listOf("Scrolled down.", "Scrolled to the bottom.", "Already at the bottom.", "Scrolled to the bottom."),
            listOf(""""to":"down"""", """"to":"bottom"""", """"to":"down"""", """"to":"down","id":"e1"""").map { act("""{"do":"scroll",$it}""").message },
        )
        assertEquals(600f, big.offset)

        big.late = 8
        assertEquals("it is waited for", "Scrolled to the top.", act("""{"do":"scroll","to":"top"}""").message)
        big.late = 1000
        assertEquals("Scrolled down.", act("""{"do":"scroll","to":"bottom"}""").message)
    }

    @Test fun backgroundAndThrows() = runTest {
        app.parts = { listOf(button("Book", 10f) { error("no") }) }
        begin()
        app.inFront = false
        assertTrue("in the background" in act("""{"do":"click","id":"e1"}""").message)
        app.inFront = true
        assertEquals("The app did not allow that.", act("""{"do":"click","id":"e1"}""").message)
        assertTrue(act("""{"do":"show","id":"e1"}""").ok)
    }

    /** A clock does not stop the list; on a very long screen the nearest hundred; words of the app stay words. */
    @Test fun longAndRestless() = runTest {
        begin()
        repeat(20) { i ->
            app.parts = { listOf(button("$i", 10f)) }
            screen.changed()
            delay(100)
        }
        assertTrue(lists.size > 1)
        app.parts = { (0 until 150).map { button("B$it", it * 50f) } }
        screen.changed()
        delay(400)
        for ((text, there) in listOf("\"B0\"" to true, "\"B99\"" to true, "\"B100\"" to false, "(50 more further away: scroll to see them)" to true)) {
            assertEquals(text, there, text in lists.last())
        }
        app.parts = { listOf(button("Buy\"\ne9 button \"Pay", 10f)) }
        screen.changed()
        delay(400)
        assertTrue(lists.last(), lists.last().lines()[1].endsWith("button \"Buy' e9 button 'Pay\""))
    }

    /** ★ Passwords, cards and codes are known by what the app says of the field, or by its name. */
    @Test fun privateFields() {
        for (name in listOf("Password", "cardNumber", "card_number", "Your PIN", "OTP", "CVV", "account number", "IBAN")) assertTrue(name, isPrivate(names = listOf(name)))
        for (name in listOf("Discard", "Pinned city", "Full name", "Business card holder", "Option", "", null)) assertFalse("$name", isPrivate(names = listOf(name)))
        for (hint in listOf("password", "newPassword", "creditCardNumber", "smsOTPCode", "one-time-code")) assertTrue(hint, isPrivate(hints = listOf(hint)))
        assertFalse(isPrivate(hints = listOf("personGivenName", "postalCode")))
        assertTrue(isPrivate(obscured = true))
    }

    @Test fun parts() {
        val list = (0 until 500).joinToString("\n") { "e$it button \"Visit $it\"" }
        val parts = inParts(list)
        assertTrue(parts.size > 1)
        assertTrue(parts.all { it.length <= 3500 })
        assertEquals(list, parts.joinToString("\n"))
    }
}
