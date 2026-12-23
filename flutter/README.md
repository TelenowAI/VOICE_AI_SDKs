# telenow (Flutter)

Voice calls with your [Telenow](https://telenow.ai) agent in a Flutter app, on iPhone and Android, and the agent's
[help on the screen](#help-on-the-screen).

## Start

```yaml
dependencies:
  telenow: ^0.2.0
```

- **iPhone:** in `ios/Runner/Info.plist` say what the microphone is for, as `NSMicrophoneUsageDescription`. iOS 13 or later.
- **Android:** nothing to add. Android 6 or later.

Your backend starts the call with your API key and hands `sessionId` and `websocketUrl` to the app. So the key is never
in the app. In Node this is `calls.createWeb({ agentId })` of `@telenow/server`, in Python `init_web_call(agent_id)`.

```dart
import 'package:telenow/telenow.dart';

final call = Telenow(TelenowCallOptions(sessionId: session['sessionId'], websocketUrl: session['websocketUrl']));
call.state.listen((state) => …);            // connecting, live, reconnecting, ended, error
call.transcript.listen((line) => …);        // {'role': 'user' or 'assistant', 'text': …}
await call.start();
…
await call.setMuted(true);
await call.stop();
```

`start()` asks the user for the microphone when the app has not done so yet. It throws when the call cannot begin; a
`PlatformException` with the code `microphone` means that the user said no, or that the microphone is in use.

Without a backend: `TelenowCallOptions(publicSlug: 'your-link')` for a public agent, or `token:` with a client token.

### What the package does for you

- The agent's own voice is taken out of what the microphone hears, so the user can interrupt it at any time.
- The agent is heard from the loudspeaker, or from headphones when there are some.
- When the line is lost, it comes back by itself: `reconnecting`, then `live`. The same call goes on when it is back within
  20 seconds, with all that was said.
- Emulators do not take the agent's voice out: there the agent may hear and answer itself. Try calls on a real phone.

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
backend starts the call, send it `await Telenow.thisApp()` from the app, and pass that on as `app` beside `appHelp`.

**3. Put `AgentHelp` around your app.** Your screens stay as they are.

```dart
import 'package:telenow/help.dart';

final navigator = GlobalKey<NavigatorState>();
// The screens the agent may open, by the names your users know them by.
const routes = {'Home': '/', 'Book a visit': '/book', 'My bookings': '/visits'};

MaterialApp(
  navigatorKey: navigator,
  builder: (context, child) => AgentHelp(
    call: call,                       // the Telenow of the call, or null
    screens: [
      const AppScreen('Home'),
      const AppScreen('Book a visit', about: 'choose a doctor and a time'),
      AppScreen('My bookings', about: 'your visits, and how to cancel one', login: user == null),
    ],
    open: (name) => navigator.currentState!.pushNamed(routes[name]!),
    child: child!,
  ),
  …
)
```

With `login: true` the agent knows that the user has to log in first, and says so. With `go_router` it is the same:
`MaterialApp.router(builder: …)` and `open: (name) => router.go(routes[name]!)`. Leave out what the agent must not open.

To see it work first: [`example/`](https://github.com/TelenowAI/VOICE_AI_SDKs/tree/main/flutter/example) is a small clinic
app for your own phone, with a list of what to try.

### What the user sees

A line under the app says "I can see this screen and help you on it.", with a **Stop** button. After Stop the agent no
longer sees the screen for the rest of the call. Give the line your user's language with
`words: NoteWords(on: …, off: …, stop: …)`. To show it your own way, set `note: false` and use `AgentHelp.of(context)`, which
has `state` and `stop()`. Please keep a way to stop it.

### What the agent never gets

- **Passwords, card numbers and one-time codes**: it can point at the field, and the user types. A field is private when
  it has `obscureText`, matching `autofillHints`, or a name that says so.
- **What the user has typed**: it only knows whether a field is empty or filled.
- **What is in `AgentPrivate`**: use it for data the agent has no need to know, for example a balance.
- No code of the agent's runs in your app.

```dart
AgentPrivate(child: BalanceButton())
```

### How it knows your screens

It reads what Flutter tells a screen reader anyway: headings, fields, boxes, choices, buttons and their names. What a
screen reader can use, the agent can use. This works with Flutter's own widgets and with those of others.

- The name of a screen is the title of its `AppBar`. Without one, or to give it another name: `AgentScreen('My bookings', child: …)`.
- A button with only an icon needs a `tooltip` or a `Semantics(label: …)`.
- A message the agent should hear of, for example "Booked": `Semantics(liveRegion: true, child: …)`. Errors under a field are
  heard without it.
- Something to choose from that you have built yourself:

```dart
AgentChoice(
  label: 'Doctor',
  options: const ['Dr Rao', 'Dr Iyer'],
  value: doctor,
  onChoose: (one) => setState(() => doctor = one),
  child: DoctorPicker(…),
)
```

### Good to know

- Windows of the phone itself, for example the one to share something, are not seen. Those of Flutter (`showDialog`,
  `showModalBottomSheet`) are.
- Of a long list the agent sees the rows that are there now, and scrolls to see more.
- While the app is in the background, the agent does nothing on it.
- A website inside your app (`WebView`) and a map are not seen.

## More

- Guide: [telenow.ai/docs/sdk-native](https://telenow.ai/docs/sdk-native)
- What is new: [CHANGELOG.md](CHANGELOG.md)
