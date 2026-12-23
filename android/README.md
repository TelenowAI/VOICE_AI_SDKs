# ai.telenow:sdk (Android)

Voice calls with your [Telenow](https://telenow.ai) agent in an Android app, and the agent's
[help on the screen](#help-on-the-screen). For Android 7 (API 24) or later, with Compose or with views.

## Start

```kotlin
dependencies { implementation("ai.telenow:sdk:0.2.0") }
```

Your backend starts the call with your API key and hands `sessionId` and `websocketUrl` to the app. So the key is never in
the app. In Node this is `calls.createWeb({ agentId })` of `@telenow/server`, in Python `init_web_call(agent_id)`.

Ask the user for `RECORD_AUDIO` when they want to talk (the package has it in its manifest), then:

```kotlin
val call = TelenowCall(context, TelenowCallOptions(sessionId = session.sessionId, websocketUrl = session.websocketUrl))
call.onState = { state -> … }              // CONNECTING, LIVE, RECONNECTING, ENDED, ERROR
call.onTranscript = { role, text -> … }    // role: "user" or "assistant"
call.onError = { why -> … }                // TelenowException, for example without the microphone
call.start()
…
call.setMuted(true)
call.stop()
```

Keep `call` for as long as it runs, for example in a `ViewModel`, so that it goes on when the phone is turned. All of these
are called on the main thread.

Without a backend: `TelenowCallOptions(publicSlug = "your-link")` for a public agent, or `token =` with a client token.

### What the package does for you

- The phone takes the agent's own voice out of what the microphone hears, so the user can interrupt it at any time.
- The agent is heard from the loudspeaker, or from headphones when there are some.
- When the line is lost, it comes back by itself: `RECONNECTING`, then `LIVE`. The same call goes on when it is back within
  20 seconds, with all that was said.

It works with agents on WebSocket, which is the default. An agent set to WebRTC does not work with it yet.

Android takes the microphone away from an app that is not on the screen. A call that is to go on there needs a
[foreground service](https://developer.android.com/develop/background-work/services/fgs/service-types#microphone) of yours.

## Help on the screen

During a call the agent can see the screen the user is on and help there: it puts a ring around the right button, fills
in a form while the user speaks, and opens another screen. It needs three things.

**1. The owner of the agent turns it on:** agent → **Publish** → **Help in your mobile app**. There you also choose what
the agent may do: highlight, scroll, fill in, select, press, open a screen.

**2. Start the call as one of your app:** your backend calls `calls.createWeb({ agentId, appHelp: true })` (Python:
`init_web_call(agent_id, app_help=True)`). With a client token, pass `appHelp = true` to `TelenowCallOptions` instead. It
does not work with a `publicSlug`: anyone can start such a call.

The agent's owner sees which apps have connected. With a client token the SDK says by itself which app this is. When your
backend starts the call, send it `TelenowCall.thisApp(context)` from the app, and pass that on as `app` beside `appHelp`.

**3. Tell it of your app.** With Compose, once beside the content of your app:

```kotlin
AgentHelpEffect(
    call = call,                                 // the TelenowCall, or null
    screens = listOf(
        AppScreen("Home"),
        AppScreen("Book a visit", about = "choose a doctor and a time"),
        AppScreen("My bookings", about = "your visits, and how to cancel one", login = user == null),
    ),
    open = { name -> nav.navigate(name) },       // as your own menu does
)
```

and say the name of each screen, because Compose has none:

```kotlin
composable("Book a visit") { Column(Modifier.agentScreen("Book a visit")) { … } }
```

With views, one `AgentHelp` for the whole app, and your screens stay as they are:

```kotlin
val help = AgentHelp()                           // for example in your Application
help.screens = listOf(AppScreen("Home"), AppScreen("My bookings", login = user == null))
help.open = { name -> … }
help.call = call                                 // before call.start()
```

With `login = true` the agent knows that the user has to log in first, and says so. Leave out what the agent must not open.

To see it work first: [`example/`](https://github.com/TelenowAI/VOICE_AI_SDKs/tree/main/android/example) is a small clinic app
for your own phone, with a list of what to try.

### What the agent sees

Fields, buttons, switches, choices, sliders, lists, tabs, menus and dialogs: by itself, by the words the user reads or a screen
reader says. A word from you is needed for this:

| | Compose | Views |
|---|---|---|
| The name of the screen | `Modifier.agentScreen("…")` | the title in its bar, or `view.agentScreen = "…"` |
| A button with only an icon | a `contentDescription`, or `Modifier.agentLabel("…")` | a `contentDescription`, or `view.agentLabel = "…"` |
| Something to choose from that you have built yourself | `Modifier.agentChoice("Doctor", options, value) { … }` | `view.agentChoice("Doctor", options, { value }) { … }` |
| Pressed with a gesture, without a click listener | `Modifier.clickable` or `semantics { onClick … }` | `view.agentPress = { … }` |
| Messages, for example "Booked" | a `liveRegion`, or `Modifier.agentMessage("Booked")` | a live region, or `view.agentRole = AgentRole.MESSAGE` |
| Headings | `semantics { heading() }` | `accessibilityHeading`, or `view.agentRole = AgentRole.HEADING` |

### What the user sees

A line under the app says "I can see this screen and help you on it.", with a **Stop** button. After Stop the agent no
longer sees the screen for the rest of the call. Give the line your user's language with `NoteWords(on, off, stop)`. To show it
your own way, make an `AgentHelp` with `note = false` (Compose: `AgentHelpEffect(…, help = help)`), and use its `state`,
`onState` and `stop()`. Please keep a way to stop it.

### What the agent never gets

- **Passwords, card numbers and one-time codes**: it can point at the field, and the user types. A field is private when it
  hides what is typed, has a matching autofill hint, or a name that says so.
- **What the user has typed**: it only knows whether a field is empty or filled.
- **What is private to you**: `Modifier.agentPrivate()`, or `view.agentPrivate = true`. Use it for data the agent has no need to
  know, for example a balance.
- No code of the agent's runs in your app.

### Good to know

- Of a long list the agent sees the rows that are there now, and scrolls to see more.
- While the app is in the background, the agent does nothing on it.
- A website inside your app (`WebView`), a map and a game are not seen.

## More

- Guide: [telenow.ai/docs/sdk-native](https://telenow.ai/docs/sdk-native)
- What is new: [CHANGELOG.md](CHANGELOG.md)

To build it: `./gradlew :assembleRelease :testDebugUnitTest :example:testDebugUnitTest`, with JDK 17 or later and Android's SDK 35.
