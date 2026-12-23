# Changelog

## 0.2.0

- **Help on the screen**: during a call the agent sees the screen the user is on, points at the right button, fills in a
  form and opens another screen (`AgentHelp`, in SwiftUI `.agentHelp(call:…)`). The owner of the agent turns it on.
- A call goes on after a lost line, when the app is back within 20 seconds.
- The agent's voice is played at the right speed whatever the phone's own rate is. Before, it could be too fast, or stop the app.
- `start()` asks for the microphone, and throws `TelenowError.microphone` when the user said no. Before, the agent just heard nothing.
- After a phone call in between, or when headphones come or go, the sound goes on.
- `onState` and `onTranscript` are called on the main thread, and `ended` once.
