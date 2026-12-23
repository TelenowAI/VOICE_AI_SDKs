# Try the help on a real phone

A small clinic app (`App.tsx`) and its backend (`start-call.mjs`). About 30 minutes for both phones.

You need: a Mac with Xcode for the iPhone, Android Studio for the Android phone, Node 22, an agent, and an API key of yours.

1. In the agent's **Publish** tab, turn on **Help in your mobile app** and save.
2. Pack the SDK, unless your version is on npm already: in `react-native/` run `npm ci && npm run build && npm pack`.
3. Make an app, and put the SDK and the example into it:

   ```bash
   npx @react-native-community/cli init Clinic && cd Clinic
   npm install @telenow/client /path/to/telenow-react-native-0.2.0.tgz
   cp /path/to/react-native/example/App.tsx App.tsx
   ```

4. The microphone: in `ios/Clinic/Info.plist` add `NSMicrophoneUsageDescription`, in
   `android/app/src/main/AndroidManifest.xml` add `<uses-permission android:name="android.permission.RECORD_AUDIO" />`.
5. Start the backend: `TELENOW_API_KEY=… AGENT_ID=… node start-call.mjs`.
   Android: `adb reverse tcp:4000 tcp:4000`. iPhone: set `BACKEND` in `App.tsx` to your computer's address in your Wi-Fi.
6. Run it: `(cd ios && pod install) && npx react-native run-ios --device`, and `npx react-native run-android`.

## What to try

Do all of it on both phones.

| | Say or do | It is right when |
|---|---|---|
| 1 | Press **Talk to us** and talk a little | You hear each other, and the agent does not hear itself. If this fails, stop here: the rest needs it. |
| 2 | "Open the booking form" | The screen changes, and the call goes on. |
| 3 | "My name is …, my number is …, I want Dr Iyer" | The fields fill in, and the ring sits exactly around each one. |
| 4 | Tap into **Anything we should know?**, so that the keyboard is open, then say what you want there | The field is filled in and not hidden by the keyboard. You can go on writing in it. |
| 5 | "Where do I put my card number?" | The ring is around the field. The agent does not fill it in and does not ask for the number. |
| 6 | "Book it" | The agent scrolls down and presses **Book**. In the window that opens, it waits for your yes. |
| 7 | "Show me my bookings" | The login opens, and the agent asks you to log in. It never asks for the password. |
| 8 | Log in, then "Cancel visit 20" | It scrolls the list, and asks before it cancels. |
| 9 | Go to the phone's home screen, say something, come back | The agent tells you that it cannot help while the app is away, and goes on when you are back. |
| 10 | Turn the Wi-Fi off and on | The call comes back, and the help with it. |
| 11 | Press **Stop** | The line says that the help is off. The call goes on, and the agent only tells you what to do. |

If the ring sits beside its part, note which phone it is, its system version, and on which screen.
