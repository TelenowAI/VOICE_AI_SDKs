# Changelog

## 0.2.0

The first version that is complete: before, the sound had to be added by the app itself.

- The microphone and the loudspeaker for Android and iPhone are in the package. The user is asked for the microphone when
  the first call starts.
- **Help on the screen**: during a call the agent sees the screen the user is on, points at the right button, fills in a
  form and opens another screen (`package:telenow/help.dart`). The owner of the agent turns it on,
  and sees there which apps have connected.
- A call goes on after a lost line, when the app is back within 20 seconds.
- `start()` throws when the call cannot begin, and the state is then `error`. Before, some of it was never told.
- Needs Flutter 3.22 or later.
