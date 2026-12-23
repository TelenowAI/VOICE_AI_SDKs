/// Help on the screen: during a voice call the agent sees the screen of your app that the user is on, and helps there. It
/// puts a ring around the right button, fills in a form while the user speaks, opens another screen.
///
/// It needs an [AgentHelp] around the app, and the agent's owner, who turns it on ("Help in your mobile app" in the
/// agent's Publish settings). The user can stop it at any time.
library;

export 'src/help/agent_help.dart' show AgentChoice, AgentHelp, AgentHelpNow, AgentPrivate, AgentScreen, NoteWords;
export 'src/help/on_call.dart' show HelpState;
export 'src/help/screen.dart' show AppScreen;
