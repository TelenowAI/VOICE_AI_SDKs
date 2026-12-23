# Try it on a real iPhone

A small clinic app (`Clinic.xcodeproj`) and its backend (`start-call.mjs`). About 20 minutes.

You need: a Mac with Xcode 16 or later, an iPhone with iOS 15 or later, Node 20, an agent, and an API key of yours.

1. In the agent's **Publish** tab, turn on **Help in your mobile app** and save.
2. Start the backend: `TELENOW_API_KEY=… AGENT_ID=… node start-call.mjs`
3. Open `Clinic.xcodeproj`. In `Clinic/ClinicApp.swift` set `backend` to your computer's address in your Wi-Fi, for example
   `http://192.168.1.20:4000`.
4. Under **Signing & Capabilities** choose your team, choose your iPhone at the top, and press **Run**.

## What to try

| | Say or do | It is right when |
|---|---|---|
| 1 | Press **Talk to us** and talk a little | You hear each other, and the agent does not hear itself. If this fails, stop here: the rest needs it. |
| 2 | "Open the booking form" | The screen changes, and the call goes on. |
| 3 | "My name is …, my number is …, I want Dr Iyer" | The fields fill in, and the ring sits exactly around each one. |
| 4 | Tap into **Anything we should know?**, so that the keyboard is open, then say what you want there | The field is filled in and not hidden by the keyboard. You can go on writing in it. |
| 5 | "Where do I put my card number?" | The ring is around the field. The agent does not fill it in and does not ask for the number. |
| 6 | "Book it" | The agent scrolls down and presses **Book**. In the question that opens, it waits for you to press yes. |
| 7 | "Show me my bookings" | The login opens, and the agent asks you to log in. It never asks for the password. |
| 8 | Log in, then "Cancel visit 20" | It scrolls the list, and asks before it cancels. |
| 9 | Go to the phone's home screen, say something, come back | The agent tells you that it cannot help while the app is away, and goes on when you are back. |
| 10 | Turn the Wi-Fi off and on | The call comes back, and the help with it. |
| 11 | Press **Stop** | The line says that the help is off. The call goes on, and the agent only tells you what to do. |

If the ring sits beside its part, note which phone it is, its system version, and on which screen.
