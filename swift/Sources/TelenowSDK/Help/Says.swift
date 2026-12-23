// What an app says of its own views: for what the agent cannot know from the outside. Everything here is optional.

#if os(iOS)
import UIKit

public enum AgentRole { case heading, message }

public extension UIView {
    /// What the agent calls it. Without it: what a screen reader would say, or the words on it.
    var agentLabel: String? {
        get { said?.label }
        set { says.label = newValue }
    }

    /// The agent does not know what is in here: another person's data, a balance, a chat.
    var agentPrivate: Bool {
        get { said?.isPrivate ?? false }
        set { says.isPrivate = newValue }
    }

    /// A heading, or a message the agent should hear of, for example "Booked".
    var agentRole: AgentRole? {
        get { said?.role }
        set { says.role = newValue }
    }

    /// For a view of your own making that is pressed, for example with a gesture: what happens then.
    var agentPress: (() -> Void)? {
        get { said?.press }
        set { says.press = newValue }
    }

    /// For something to choose from that you have built yourself: the agent sees what there is, and chooses.
    func agentChoice(_ label: String, options: [String], value: @escaping () -> String?, onChoose: @escaping (String) -> Void) {
        says.choice = Choice(label: label, options: options, value: value, onChoose: onChoose)
    }
}

public extension UIViewController {
    /// The name of this screen, as users know it. Without it: its title.
    var agentScreen: String? {
        get { objc_getAssociatedObject(self, &screenKey) as? String }
        set { objc_setAssociatedObject(self, &screenKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

struct Choice {
    let label: String
    let options: [String]
    let value: () -> String?
    /// `nil`: it cannot be changed now.
    let onChoose: ((String) -> Void)?
}

final class Says {
    var label: String?
    var isPrivate = false
    var role: AgentRole?
    var press: (() -> Void)?
    var choice: Choice?
    /// Of a view this is the name for as long as it lives. Its address is not: another view may have it later.
    let number: Int
    private static var last = 0
    init() {
        Says.last += 1
        number = Says.last
    }
}

private var saysKey: UInt8 = 0
private var screenKey: UInt8 = 0

extension UIView {
    var said: Says? { objc_getAssociatedObject(self, &saysKey) as? Says }
    var says: Says {
        if let said { return said }
        let new = Says()
        objc_setAssociatedObject(self, &saysKey, new, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return new
    }
}

/// Our own: never read.
protocol Ours: UIView {}

/// SwiftUI draws most of what it shows without views. This one lies behind a part, is not seen, and says what is there.
final class Mark: UIView {
    enum What {
        case button(String, press: () -> Void), choice(Choice), heading(String), message(String)
        /// The name of the field or the switch in front of it.
        case label(String)
        case screen(String)
        case hidden
    }
    var what: What?
    var isEnabled = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError("only made in code") }
}
#endif
