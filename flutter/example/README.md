# Try it on a real phone

A small clinic app (`lib/main.dart`) and its backend (`start-call.mjs`). About 30 minutes for both phones.

You need: Flutter 3.27 or later, a Mac with Xcode for the iPhone, Android Studio for the Android phone, Node 20, an agent, and
an API key of yours.

1. In the agent's **Publish** tab, turn on **Help in your mobile app** and save.
2. In this folder, let Flutter add the two apps: `flutter create --platforms=ios,android --project-name clinic .`
3. The microphone of the iPhone: in `ios/Runner/Info.plist` add

   ```xml
   <key>NSMicrophoneUsageDescription</key>
   <string>To talk with the clinic.</string>
   ```

4. Start the backend: `TELENOW_API_KEY=… AGENT_ID=… node start-call.mjs`
5. Run it. Android: `adb reverse tcp:4000 tcp:4000`, then `flutter run`. iPhone, with your computer's address in your Wi-Fi:
   `flutter run --dart-define=BACKEND=http://192.168.1.20:4000`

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
