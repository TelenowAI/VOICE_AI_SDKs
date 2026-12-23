# TelenowSDK (Swift)

Voice calls with your [Telenow](https://telenow.ai) agent in an iPhone app, and the agent's
[help on the screen](#help-on-the-screen). For iOS 14 or later, with UIKit or SwiftUI.

## Start

Add the package in Xcode (**File → Add Package Dependencies**), and in `Info.plist` say what the microphone is for, as
`NSMicrophoneUsageDescription`.

Your backend starts the call with your API key and hands `sessionId` and `websocketUrl` to the app. So the key is never in
the app. In Node this is `calls.createWeb({ agentId })` of `@telenow/server`, in Python `init_web_call(agent_id)`.

```swift
import TelenowSDK

let call = TelenowCall(TelenowCallOptions(sessionId: session.sessionId, websocketUrl: session.websocketUrl))
call.onState = { state in … }              // connecting, live, reconnecting, ended, error
call.onTranscript = { role, text in … }    // role: "user" or "assistant"
try await call.start()
…
call.setMuted(true)
call.stop()
```

Keep `call` for as long as it runs. `onState` and `onTranscript` are called on the main thread. `start()` asks the user for the
microphone when the app has not done so yet, and throws when the call cannot begin: `TelenowError.microphone` means that the
user said no.

Without a backend: `TelenowCallOptions(publicSlug: "your-link")` for a public agent, or `token:` with a client token.

### What the package does for you

- The agent's own voice is taken out of what the microphone hears, so the user can interrupt it at any time.
- The agent is heard from the loudspeaker, or from headphones when there are some.
- When the line is lost, it comes back by itself: `reconnecting`, then `live`. The same call goes on when it is back within
  20 seconds, with all that was said.
- After a phone call in between, or when headphones come or go, the sound goes on.

It works with agents on WebSocket, which is the default. An agent set to WebRTC does not work with it yet.

## Help on the screen

During a call the agent can see the screen the user is on and help there: it puts a ring around the right button, fills
in a form while the user speaks, and opens another screen. It needs three things.

**1. The owner of the agent turns it on:** agent → **Publish** → **Help in your mobile app**. There you also choose what
the agent may do: highlight, scroll, fill in, select, press, open a screen.

**2. Start the call as one of your app:** your backend calls `calls.createWeb({ agentId, appHelp: true })` (Python:
`init_web_call(agent_id, app_help=True)`). With a client token, pass `appHelp: true` to `TelenowCallOptions` instead. It
does not work with a `publicSlug`: anyone can start such a call.

The agent's owner sees which apps have connected. With a client token the SDK says by itself which app this is. When your
backend starts the call, send it `TelenowCall.thisApp` from the app, and pass that on as `app` beside `appHelp`.

**3. Tell it of your app.** With UIKit, one `AgentHelp` for the whole app, and your screens stay as they are:

```swift
let help = AgentHelp()                       // keep it, for example in your SceneDelegate
help.screens = [
    AppScreen("Home"),
    AppScreen("Book a visit", about: "choose a doctor and a time"),
    AppScreen("My bookings", about: "your visits, and how to cancel one", login: user == nil),
]
help.open = { name in tabs.selectedIndex = … }
help.call = call                             // before call.start()
```

With SwiftUI, around the whole app:

```swift
TabView(selection: $tab) { … }
    .agentHelp(
        call: call,                          // the TelenowCall, or nil
        screens: [AppScreen("Home"), AppScreen("My bookings", login: user == nil)],
        open: { tab = $0 }
    )
```

With `login: true` the agent knows that the user has to log in first, and says so. Leave out what the agent must not open.

To see it work first: [`example/`](https://github.com/TelenowAI/VOICE_AI_SDKs/tree/main/swift/example) is a small clinic app
for your own iPhone, with a list of what to try.

### What the agent sees

| | UIKit | SwiftUI |
|---|---|---|
| Fields, switches, sliders, date pickers | by itself | by itself; a `Toggle` needs `.agentLabel("Remind me")` |
| Tabs, titles, the way back | by itself | by itself |
| Lists | by itself, with their rows | rows that have a part with a name |
| Buttons | by itself | `AgentButton("Book") { … }` in place of `Button`, or `.agentButton("Book") { … }` on anything that is pressed |
| Headings | by itself when a screen reader knows them as such | `.agentHeading("Your details")` |
| Messages, for example "Booked" | `label.agentRole = .message` | `.agentMessage("Booked")` |
| Something to choose from | segments, wheels, buttons with a menu; your own with `view.agentChoice(…)` | `.agentChoice("Doctor", options:, value:) { … }`, also for a `Picker` |
| The name of the screen | its title, or `controller.agentScreen = "…"` | its `navigationTitle`, or `.agentScreen("…")` |

SwiftUI keeps to itself what its own buttons and texts are, so these need a word from you. You can begin with one screen.
With UIKit, a view of your own that is pressed with a gesture needs `view.agentPress = { … }`, and a button with only an icon
an `accessibilityLabel` or `agentLabel`.

### What the user sees

A line under the app says "I can see this screen and help you on it.", with a **Stop** button. After Stop the agent no
longer sees the screen for the rest of the call. Give the line your user's language with `NoteWords(on:off:stop:)`. To show it
your own way, make an `AgentHelp` with `note = false` (SwiftUI: `.agentHelp(call:…, help: help)`), and use its `state` and
`stop()`. Please keep a way to stop it.

### What the agent never gets

- **Passwords, card numbers and one-time codes**: it can point at the field, and the user types. A field is private when it
  has `isSecureTextEntry` (`SecureField`), a matching `textContentType`, or a name that says so.
- **What the user has typed**: it only knows whether a field is empty or filled.
- **What is private to you**: `view.agentPrivate = true`, in SwiftUI `.agentPrivate()`. Use it for data the agent has no need to
  know, for example a balance.
- No code of the agent's runs in your app.

### Good to know

- A question of the phone (`UIAlertController`, `.alert`) is seen, and only the user answers it. The agent says which button it is.
- Of a long list the agent sees the rows that are there now, and scrolls to see more.
- While the app is in the background, the agent does nothing on it.
- A website inside your app (`WKWebView`) and a map are not seen.

## Live context notes

Tell the agent something it can't hear — what is on screen, what is in the
basket — without it counting as something the caller said. The agent must have
**Notes from the caller's app** on (off by default); it treats such notes as
unverified.

```swift
let delivery = try await call.sendContext("Basket: 2 items", key: "basket")   // .nextTurn / .held / .speakingNow
try await call.sendContext("Payment confirmed in the app", respond: .whenIdle) // speaks up once the line is free
let nextCheckinMs = try await call.sendActivity()                              // "still here, just busy"
```

Both throw `TelenowContextError` (`reason`; `maxChars` for `too_large` — Unicode code points:
`String(text.unicodeScalars.prefix(maxChars))`). Safe to call from any task: each reply pairs with
its own call. See [Live context notes](https://telenow.ai/docs/live-context-notes).

## More

- Guide: [telenow.ai/docs/sdk-native](https://telenow.ai/docs/sdk-native)
- What is new: [CHANGELOG.md](CHANGELOG.md)
