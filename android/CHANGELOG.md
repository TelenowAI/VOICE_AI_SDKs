# Changelog

## 0.2.0

- **Help on the screen**: during a call the agent sees the screen the user is on, points at the right button, fills in a
  form and opens another screen (`AgentHelpEffect` for Compose, `AgentHelp` for views). The owner of the agent turns it on,
  and sees there which apps have connected.
- A call goes on after a lost line, when the app is back within 20 seconds.
- The agent is heard from the loudspeaker or from headphones, and no longer from the earpiece.
- What fails is told: `onError` with a `TelenowException`, for example when the app may not use the microphone.
- `onState` and `onTranscript` are called on the main thread, and `ENDED` once.
- The package builds with Gradle alone; no native library is needed.
