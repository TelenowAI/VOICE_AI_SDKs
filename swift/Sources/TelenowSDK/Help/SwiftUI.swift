// The help on the screen for SwiftUI. Fields, switches, lists, tabs and the titles of screens are seen without a word from
// you. SwiftUI keeps to itself what its buttons and texts are, so these need one of the small additions here.
//
//     ContentView()
//         .agentHelp(call: call, screens: [AppScreen("Home"), AppScreen("My bookings")], open: { tab = $0 })
//
//     AgentButton("Book") { book() }                      // in place of Button("Book") { book() }
//     Text("Your details").agentHeading("Your details")
//
// How the marks are read: `Reader.swift`.

#if os(iOS)
import SwiftUI

public extension View {
    /// Around the whole app: during `call` its agent sees the screen the user is on and helps there.
    ///
    /// - Parameters:
    ///   - call: The call that is on, or about to start; `nil` when there is none.
    ///   - screens: The screens the agent may open, by the names users know them by. Leave out what it must not open.
    ///   - open: Opens one of them, as your own menu does.
    ///   - color: Of the ring and the Stop button.
    ///   - words: The note in the user's language.
    ///   - help: Your own, when you want to show the note yourself: `AgentHelp` with `note = false`, its `state` and `stop()`.
    func agentHelp(call: TelenowCall?, screens: [AppScreen] = [], open: ((String) -> Void)? = nil, color: Color? = nil, words: NoteWords = NoteWords(), help: AgentHelp? = nil) -> some View {
        background(HelpView(call: call, screens: screens, open: open, color: color, words: words, help: help).allowsHitTesting(false))
    }

    /// The name of this screen, as users know it. Without it: its `navigationTitle`.
    func agentScreen(_ name: String) -> some View { background(MarkView(what: .screen(name))) }

    /// A part that is pressed, by what the agent calls it. For a button, `AgentButton` does it.
    func agentButton(_ label: String, press: @escaping () -> Void) -> some View { background(MarkView(what: .button(label, press: press))) }

    func agentHeading(_ text: String) -> some View { background(MarkView(what: .heading(text))) }

    /// A message the agent should hear of, for example "Booked".
    func agentMessage(_ text: String) -> some View { background(MarkView(what: .message(text))) }

    /// What the agent calls this field or this switch.
    func agentLabel(_ name: String) -> some View { background(MarkView(what: .label(name))) }

    /// Something to choose from: a `Picker`, or one that you have built yourself.
    func agentChoice(_ label: String, options: [String], value: String?, onChoose: ((String) -> Void)?) -> some View {
        background(MarkView(what: .choice(Choice(label: label, options: options, value: { value }, onChoose: onChoose))))
    }

    /// The agent does not know what is in here: another person's data, a balance, a chat.
    func agentPrivate() -> some View { background(MarkView(what: .hidden)) }
}

/// A `Button` that the agent can point at and press.
public struct AgentButton<Label: View>: View {
    private let name: String
    private let action: () -> Void
    private let label: Label

    /// - Parameter name: What the agent calls it.
    public init(_ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.name = name
        self.action = action
        self.label = label()
    }

    public var body: some View { Button(action: action) { label }.agentButton(name, press: action) }
}

public extension AgentButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) { self.init(title, action: action) { Text(title) } }
}

private struct MarkView: UIViewRepresentable {
    let what: Mark.What
    func makeUIView(context: Context) -> Mark { Mark(frame: .zero) }
    func updateUIView(_ mark: Mark, context: Context) {
        mark.what = what
        mark.isEnabled = context.environment.isEnabled
    }
}

private struct HelpView: UIViewRepresentable {
    let call: TelenowCall?
    let screens: [AppScreen]
    let open: ((String) -> Void)?
    let color: Color?
    let words: NoteWords
    let help: AgentHelp?

    func makeCoordinator() -> AgentHelp { help ?? AgentHelp() }
    func makeUIView(context: Context) -> InWindow { InWindow(frame: .zero) }

    func updateUIView(_ view: InWindow, context: Context) {
        let help = context.coordinator
        view.help = help
        help.window = view.window
        help.screens = screens
        help.open = open
        if let color { help.color = UIColor(color) }
        help.words = words
        // It tells the app of a change at once, and SwiftUI does not want to hear that while it draws.
        if help.call !== call { DispatchQueue.main.async { help.call = call } }
    }

    static func dismantleUIView(_ view: InWindow, coordinator: AgentHelp) { coordinator.call = nil }

    final class InWindow: UIView {
        weak var help: AgentHelp?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            help?.window = window
        }
    }
}
#endif
