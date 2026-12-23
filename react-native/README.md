# @telenow/react-native

[Telenow](https://telenow.ai) voice AI SDK for React Native — real-time AI
voice agent calls on **iOS and Android**. The control plane, codecs, and
jitter buffer run in JS (shared with
[`@telenow/client`](https://www.npmjs.com/package/@telenow/client)); a small
native module does only mic capture + PCM playback in the platform's
**voice-communication mode**, so hardware echo cancellation and noise
suppression are on automatically — speakerphone works without the agent
hearing itself.

```bash
npm install @telenow/react-native @telenow/client
cd ios && pod install        # autolinks the native TelenowAudio module
```

## Before you start

1. A **Telenow account + agent** ([dashboard](https://telenow.ai) → Agents).
2. **Authorization** — recommended: your backend mints a session with an org
   API key (`calls.createWeb()` in
   [`@telenow/server`](https://www.npmjs.com/package/@telenow/server) /
   `init_web_call()` in Python) and hands `{ sessionId, websocketUrl }` to the
   app. Alternatives: the agent's published `publicSlug`, or an ephemeral
   client `token`.

   > **Softphone / click-to-call:** the same `session` also drives a **human**
   > call. A backend-minted [manual call](https://telenow.ai/docs/sdk-server#manual--softphone-calls)
   > (`calls.createManual({ from, to })` — no AI) returns the same
   > `{ sessionId, websocketUrl }`; pass it to `TelenowCall` and the device
   > becomes the rep's softphone, bridged to the customer over the carrier.
3. **Microphone permission**:
   - **iOS** — add to `Info.plist`:
     ```xml
     <key>NSMicrophoneUsageDescription</key>
     <string>Voice calls with our assistant</string>
     ```
   - **Android** — request it at runtime (`PermissionsAndroid.request(PermissionsAndroid.PERMISSIONS.RECORD_AUDIO)`)
     before `start()`. The package declares it in the manifest.

## Quickstart

```tsx
import { TelenowCall } from '@telenow/react-native';

const call = new TelenowCall({
  session,                    // { sessionId, websocketUrl } from YOUR backend (recommended)
  // publicSlug: 'my-agent',  // or: published agent, no auth
  baseUrl: 'https://api.telenow.ai',
});

call.onState = (s) => setCallState(s);   // 'connecting'|'live'|'reconnecting'|'ended'|'error'
call.onTranscript = (role, text) => append({ role, text });

await call.start();     // starts native audio + connects → 'live'
call.setMuted(true);
call.stop();
```

## API

### `TelenowCallOptions`

| Option | Type | Notes |
|---|---|---|
| `session` | `{ sessionId, websocketUrl }` | Backend-minted session — skips on-device init (recommended). |
| `publicSlug` | `string` | Published agent, no auth. |
| `token` | `string` | Ephemeral client token (`Authorization: Bearer`). |
| `baseUrl` | `string` | API origin (default `''`; set `https://api.telenow.ai`). |
| `appHelp` | `boolean` | With a `token`: this app shows the agent its screen. See [Help on the screen](#help-on-the-screen). With a `session`, your backend says it. |
| `variables` | `Record<string,string>` | [Context variables](https://telenow.ai/docs/context-variables) for the agent prompt. |
| `uplinkEncoding` | `'mulaw' \| 'pcm16'` | Default `'mulaw'` (8 kHz) — what the platform decodes. Keep it. |
| `audio` | `{ echoCancellation?, noiseSuppression?, autoGainControl? }` | Voice-processing toggles, defaults `true / true / true`. Android: `AcousticEchoCanceler` / `NoiseSuppressor` / `AutomaticGainControl` effects (hardware-dependent) — AGC on so a quiet/far-field mic can still barge in. iOS: AEC + NS + AGC ride together via the input node's Voice-Processing I/O (enabled by the SDK), so the AGC flag is a no-op there. |
| `turnTaking` | `'duplex' \| 'halfDuplex'` | See **Turn-taking** below. Default `'duplex'`. |
| `halfDuplexTailMs` | `number` | Extra mic-gate time after agent audio drains (halfDuplex only, default 250). |
| `reconnect` | `{ maxAttempts?, baseDelayMs?, maxDelayMs?, jitter? }` | Default 6 attempts, 0.5 s → 10 s, ±30 %. |

Callbacks: `onState(state)`, `onTranscript(role, text)`,
`onLevel(dbfs)` (mic level per 20 ms frame, ≈ −90…0 — drive a VU meter or a
"we can't hear you" hint when it stays ≤ −70 while the user speaks).
Methods: `start(): Promise<void>`, `stop()`, `setMuted(boolean)`,
`sendContext(text, { key?, respond? }): Promise<'next_turn' | 'held' | 'speaking_now'>`
(tell the agent something it can't hear — what is on screen, what is in the
basket; the agent must have **Notes from the caller's app** on) and
`sendActivity(): Promise<number | null>` ("still here, just busy"). Both reject
with `TelenowContextError` (`reason`, and `maxChars` for `too_large` — Unicode
code points: trim with `Array.from(text).slice(0, maxChars).join('')`). Both
transports: on a WebRTC call they go on the call's data channel. See
[Live context notes](https://telenow.ai/docs/live-context-notes).

### Turn-taking: duplex vs half-duplex

- **`'duplex'` (default)** — full duplex with **barge-in**: the caller can
  interrupt the agent mid-sentence, exactly like the dashboard's browser test
  call. Relies on the device's echo cancellation (real phones have it).
- **`'halfDuplex'`** — the mic is **gated while agent audio plays** (+ tail),
  so the agent can never hear its own voice. No barge-in. Use it wherever AEC
  doesn't exist or can't keep up: **Android emulators** (no AEC at all!),
  kiosk loudspeakers, cheap conference speakers.

```ts
new TelenowCall({ session, turnTaking: 'halfDuplex' }); // echo-proof mode
```

Rule of thumb: if transcripts show the agent's own words coming back as user
speech, or "Hello?" loops appear while the agent is talking — that's echo.
Test on a real device, or switch to `halfDuplex`.

### What the SDK handles

- **Echo & noise** — iOS enables the input node's **Voice-Processing I/O**
  (`setVoiceProcessingEnabled(true)`, under a `.voiceChat` session — the session
  mode alone is not enough on `AVAudioEngine`), Android `VOICE_COMMUNICATION`
  source: hardware AEC/NS/AGC. Agent playback shares that processing unit so the
  echo canceller removes the agent's own voice from the mic.
- **Barge-in** — interrupting the agent flushes queued audio instantly
  (native `clearPlayback`).
- **Reconnect** — drops retry with exponential backoff while audio keeps
  running; `reconnecting` → `live`. The same call goes on when the line is back
  within 20 seconds, with all that was said (0.2 or later).
- **Latency pings** — answered automatically so dashboard analytics show real
  round-trip times.

## Help on the screen

During a call the agent can see the screen the user is on and help there: it puts a ring around the right
button, fills in a form while the user speaks, and opens another screen. It needs three things.

**1. The owner of the agent turns it on:** agent → **Publish** → **Help in your mobile app**. There you also
choose what the agent may do: highlight, scroll, fill in, select, press, open a screen.

**2. Start the call as one of your app:** your backend calls `calls.createWeb({ agentId, appHelp: true })`
(Python: `init_web_call(agent_id, app_help=True)`). With a client token, pass `appHelp: true` to `TelenowCall`
instead. It does not work with a `publicSlug`: anyone can start such a call.

The agent's owner sees which apps have connected. With a client token the SDK says by itself which app this is. When your
backend starts the call, send it `thisApp()` from the app, and pass that on as `app` beside `appHelp`.

**3. Show the agent your app:** put `<AgentHelp>` around it, and take these parts from us in place of React
Native's own. They look and work the same, with and without a call.

```diff
- import { Button, FlatList, Modal, Pressable, ScrollView, Switch, Text, TextInput } from 'react-native';
+ import { Button, FlatList, Modal, Pressable, ScrollView, Switch, Text, TextInput } from '@telenow/react-native/help';
```

`SectionList`, `TouchableOpacity` and `TouchableHighlight` are there too. The agent sees only what is made of
these parts, so you can begin with one screen.

```tsx
import { AgentHelp, AgentScreen } from '@telenow/react-native/help';
import { createNavigationContainerRef, NavigationContainer, useIsFocused } from '@react-navigation/native';

const navigation = createNavigationContainerRef();
// Your screens, by the names your users know them by. Leave out what the agent must not open.
const SCREENS = { Home: 'Home', Book: 'Book a visit', Visits: 'My bookings' };

function Seen({ route, children }) {
  return <AgentScreen name={SCREENS[route.name] ?? route.name} active={useIsFocused()}>{children}</AgentScreen>;
}

<AgentHelp
  call={call}                       // the TelenowCall, or null
  screens={[
    { name: 'Home' },
    { name: 'Book a visit', about: 'choose a doctor and a time' },
    { name: 'My bookings', about: 'your visits, and how to cancel one', login: !user },
  ]}
  open={(name) => navigation.navigate(Object.keys(SCREENS).find((one) => SCREENS[one] === name))}
>
  <NavigationContainer ref={navigation}>
    <Stack.Navigator screenLayout={({ route, children }) => <Seen route={route}>{children}</Seen>}>
      …
    </Stack.Navigator>
  </NavigationContainer>
</AgentHelp>
```

With `login: true` the agent knows that the user has to log in first, and says so. `screenLayout` needs React
Navigation 7; with another navigation, put `<AgentScreen name active>` around each screen yourself. A navigator that
only holds other navigators needs none.

To see it work first: [`example/`](https://github.com/TelenowAI/VOICE_AI_SDKs/tree/main/react-native/example) is a small
clinic app for your own phone, with a list of what to try.

### What the user sees

A line under the app says "I can see this screen and help you on it.", with a **Stop** button. After Stop the agent
no longer sees the screen for the rest of the call. Give the line your user's language with `words={{ on, off, stop }}`, and
the free space at the window's edges with `insets={useSafeAreaInsets()}`. To show it your own way, set `note={false}` and use
`const { state, stop } = useAgentHelp()`. Please keep a way to stop it.

### What the agent never gets

- **Passwords, card numbers and one-time codes**: it can point at the field, and the user types. A field is
  private when it has `secureTextEntry`, a matching `autoComplete` or `textContentType`, or a name that says so.
- **What the user has typed**: it only knows whether a field is empty or filled.
- **What is in `<AgentPrivate>`**: use it for data the agent has no need to know, for example a balance.
- No code of the agent's runs in your app.

### Names and other parts

The agent speaks of a part by its `agentLabel`, else its `accessibilityLabel`, else the words on it (a field: its
`placeholder`). A button with only an icon needs one of the first two. Headings are known by
`accessibilityRole="header"`, messages by `accessibilityRole="alert"` or `accessibilityLiveRegion`.

Parts of a UI library: wrap them once, and use the result everywhere.

```tsx
import { agentField, agentPress, agentScroll, agentSwitch } from '@telenow/react-native/help';
export const Field = agentField(PaperTextInput);               // has value / onChangeText
export const PayButton = agentPress(PaperButton, { box: true }); // has onPress; box: put a View around it
```

Anything else, for example a list to choose from that you have built yourself:

```tsx
<AgentPart label="Doctor" options={['Dr Rao', 'Dr Iyer']} value={doctor} onChoose={setDoctor}>
  <DoctorPicker value={doctor} onChange={setDoctor} />
</AgentPart>
```

Instead of `options` it takes `onPress`, or `value` with `onFill`, or `checked` with `onCheck`.

### Good to know

- React Native's `Alert`, share sheets and other windows of the phone are not seen. For a question the agent should help
  with, use a `Modal` from `@telenow/react-native/help`.
- Of a long list the agent sees the rows that are drawn, and scrolls to see more.
- While the app is in the background, the agent does nothing on it.
- A website inside your app (`WebView`) is not seen.

## WebRTC transport (native setup required)

The transport is chosen by the **agent's config**, not your code. A WebRTC agent
connects over LiveKit; every other agent uses the WebSocket path above. The SDK
detects which from the `init-web-call` response — **your `TelenowCall` code is
unchanged** (`start()` / `stop()` / `setMuted()` / `onState` / `onTranscript`
behave identically).

WebRTC on React Native rides `@livekit/react-native`, which is a **native
module** — shipped as a dependency of this package, but it needs a native
rebuild that no packaging can skip:

1. `npm install @telenow/react-native` pulls in `@livekit/react-native` +
   `@livekit/react-native-webrtc` automatically.
2. **iOS:** `cd ios && pod install`. **Android:** a Gradle sync/rebuild.
   **Expo:** add the LiveKit config plugin and run a dev-client/prebuild —
   WebRTC does **not** work in Expo Go.
3. Rebuild and run on a **real device** (WebRTC media won't run in JS-only
   tooling or, reliably, simulators).

The SDK registers LiveKit's WebRTC globals and starts the native audio session
for you on the first WebRTC call. `onTranscript` fires over the data channel;
remote agent audio plays through the native audio session automatically.

> WebSocket agents need none of this — they use the built-in native audio module
> and work with a plain install.

## Architecture (what's native, what's JS)

```
JS  : session init → ReconnectingSocket → μ-law/PCM codecs → jitter buffer
iOS : AVAudioEngine mic tap + AVAudioPlayerNode      (ios/Sound.swift)
Andr: AudioRecord(VOICE_COMMUNICATION) + AudioTrack  (android/.../Sound.kt)
```

The native module (`TelenowAudio`) is autolinked via the bundled podspec and
`android/build.gradle`; no manual registration needed on RN ≥ 0.71.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `TelenowAudio is null` / invariant violation | Autolinking didn't run: re-run `pod install` (iOS) / a clean Gradle sync (Android), then rebuild the app — a JS-only reload isn't enough after install. |
| The call ends at once with the state `error` | The app may not use the microphone: on Android, `RECORD_AUDIO` wasn't granted before `start()`. |
| Silent call on iOS simulator | Test audio on a **real device**; simulator audio routing is unreliable. |
| Agent transcribes itself / "Hello?" loops / "didn't catch that" while frames flow | Echo: the agent's voice loops back into the mic. **Emulators have no echo cancellation** — use a real device or set `turnTaking: 'halfDuplex'`. |
| User speech only reaches −40…−60 dBFS (`onLevel`) | Mic gain too low — OS mic privacy toggle, distant mic, or emulator host audio. Surface a "speak closer" hint off `onLevel`. |
| 401/403 at start | Bad/expired token, or API access disabled on the agent's Publish tab. |
| 400 naming a variable | A required context variable wasn't passed (or bake variables into the backend-minted session). |
| Echo when on speaker | Don't play agent audio through a separate player — keep the SDK's playback path (it runs through the echo canceller). |

## Device smoke-test checklist (before you ship)

1. Real iPhone + real Android phone, mic permission granted.
2. Two-way audio, mute/unmute, barge-in (interrupt mid-sentence).
3. Toggle Wi-Fi off/on briefly — expect `reconnecting` → `live`.
4. Speakerphone — the agent must not hear itself.
5. With [help on the screen](#help-on-the-screen): ask the agent to fill in a form (also with the keyboard open), to
   press a button in a `Modal`, and to open another screen. Then press **Stop**. Check that the ring sits on the right part.

---

## What is Telenow?

[**Telenow**](https://telenow.ai) is a voice AI platform for building
production-grade phone and web agents. Pick a brain from the built-in
LLM/STT/TTS providers (or bring your own model and carrier), give the agent a
prompt, tools, and knowledge, and put it on a phone number, your website, or
your app. Every call comes with recordings, transcripts, analytics, warm
transfer to humans, outbound campaigns, and webhooks.

- Website: [telenow.ai](https://telenow.ai)
- Documentation: [telenow.ai/docs](https://telenow.ai/docs)
- This SDK's guide: [telenow.ai/docs/sdk-mobile](https://telenow.ai/docs/sdk-mobile)
