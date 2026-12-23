// During a call the agent sees the screen the user is on and helps there, as far as its owner allows. The user is told so,
// and can stop it.
//
//     let help = AgentHelp()                              // one for the app, for as long as it runs
//     help.screens = [AppScreen("Home"), AppScreen("My bookings", login: user == nil)]
//     help.open = { name in tabs.selectedIndex = … }     // as your own menu does
//     help.call = call                                    // the TelenowCall, before it starts
//
// With SwiftUI: `.agentHelp(call:…)` (`SwiftUI.swift`).
// In here: the ring, the note with its Stop, and when the screen is looked at. How it is read: `Reader.swift`.

#if os(iOS)
import Combine
import UIKit

/// The note in the user's language.
public struct NoteWords {
    public var on, off, stop: String
    public init(on: String = "I can see this screen and help you on it.", off: String = "Help on the screen is off.", stop: String = "Stop") {
        self.on = on
        self.off = off
        self.stop = stop
    }
}

/// So often it is seen whether something has changed.
private let looks = 0.35
/// How long the ring stays.
private let stays = 8.0
private let room: CGFloat = 6

@MainActor
public final class AgentHelp: ObservableObject {
    /// The call that is on, or about to start; `nil` when there is none.
    public weak var call: TelenowCall? {
        didSet { if call !== oldValue { attach() } }
    }
    /// The screens the agent may open, by the names users know them by. Leave out what it must not open.
    public var screens: [AppScreen] = [] {
        didSet { if screens != oldValue { screen.changed() } }
    }
    /// Opens one of them, as your own menu does.
    public var open: ((String) -> Void)?
    /// Of the ring and the Stop button.
    public var color = UIColor(red: 0.31, green: 0.27, blue: 0.9, alpha: 1)
    /// `false`: the app shows itself that the agent helps (`state`), with a way to stop it (`stop`).
    public var note = true
    public var words = NoteWords()
    /// The window of the app. Without it, the one the user is using.
    public weak var window: UIWindow?
    /// Whether the agent of the call helps on the screen now.
    @Published public private(set) var state = HelpState.off

    private lazy var screen = Screen(self)
    private let reader = Reader()
    private var help: HelpOnCall?
    private var off: (() -> Void)?
    private var timer: Timer?
    private var last = ""
    /// The top of the keyboard, on the screen of the phone.
    private var keyboard: CGFloat?
    private var watched: [NSObjectProtocol] = []

    private var ring: Ring?
    private var ringed: Part?
    private var ringEnds: Task<Void, Never>?
    private var follow: CADisplayLink?
    private var noteView: Note?
    /// The app's screens leave room for the note: how much each was given.
    private var given: [(screen: Weak, by: CGFloat)] = []
    private struct Weak { weak var it: UIViewController? }

    public init() {
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            watched.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] news in
                let frame = (news.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                let gone = news.name == UIResponder.keyboardWillHideNotification
                MainActor.assumeIsolated {
                    self?.keyboard = gone ? nil : frame?.minY
                    self?.placeNote()
                }
            })
        }
    }

    deinit { watched.forEach(NotificationCenter.default.removeObserver) }

    /// By the user, when the app shows the note itself. It holds until the call is over.
    public func stop() { help?.stop() }

    private func attach() {
        off?()
        off = nil
        help = nil
        guard let call else { return }
        let help = HelpOnCall(screen, send: { [weak call] in call?.sendHelp($0) }, onState: { [weak self] state in
            self?.state = state
            self?.placeNote()
        }, warn: { words in
            #if DEBUG
            print(words)
            #endif
        })
        self.help = help
        off = call.attach(help)
    }

    private var front: UIWindow? {
        if let window { return window }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.windows ?? []
        return windows.first { $0.isKeyWindow } ?? windows.first { $0.windowLevel == .normal && !$0.isHidden }
    }

    // MARK: - Looking

    private func tick() {
        guard inFront else { return }
        let seen = look()
        // Whether it is another list is seen when it is read; this only says that it is worth it.
        let now = "\(seen.here ?? "")\n" + seen.parts.map { "\($0.key) \($0.state) \($0.isDisabled) \($0.options?.count ?? 0) \($0.areas.map { $0.more(ahead: true) })" }.joined(separator: "\n")
        if now != last {
            last = now
            screen.changed()
        }
        placeNote()
    }

    // MARK: - The ring

    @objc private func followRing() {
        guard let ring else { return }
        // Something may lie over it for a moment.
        guard let window = front, let box = ringed.flatMap({ reader.box(of: $0.key) }) else { return ring.isHidden = true }
        ring.isHidden = false
        if ring.superview !== window { window.addSubview(ring) }
        window.bringSubviewToFront(ring)
        ring.frame = box.insetBy(dx: -room, dy: -room)
    }

    private func drop() {
        ring?.removeFromSuperview()
        ring = nil
        follow?.invalidate()
        follow = nil
    }

    // MARK: - The note

    /// Under the app, over the keyboard, and over what the app presents.
    private func placeNote() {
        guard note, state != .off, let window = front else {
            noteView?.removeFromSuperview()
            noteView = nil
            return giveBack()
        }
        let view = noteView ?? Note { [weak self] in self?.stop() }
        noteView = view
        view.show(state == .on ? words.on : words.off, stop: state == .on ? words.stop : nil, color)
        if view.superview !== window { window.addSubview(view) }
        window.bringSubviewToFront(view)
        let free = window.bounds.height - bottom, edge = free > 0 ? 0 : window.safeAreaInsets.bottom
        let high = view.height(for: window.bounds.width - window.safeAreaInsets.left - window.safeAreaInsets.right)
        view.frame = CGRect(x: 0, y: bottom - high - edge, width: window.bounds.width, height: high + edge)
        makeRoom(high, in: window)
    }

    private func makeRoom(_ high: CGFloat, in window: UIWindow) {
        var one = window.rootViewController
        while let screen = one {
            one = screen.presentedViewController
            let at = given.firstIndex { $0.screen.it === screen }
            let by = high - (at.map { given[$0].by } ?? 0)
            guard by != 0, !(screen is UIAlertController) else { continue }
            screen.additionalSafeAreaInsets.bottom += by
            if let at { given[at].by = high } else { given.append((Weak(it: screen), high)) }
        }
        given.removeAll { $0.screen.it == nil }
    }

    private func giveBack() {
        for one in given { one.screen.it?.additionalSafeAreaInsets.bottom -= one.by }
        given = []
    }
}

// MARK: - What the screen needs to know

extension AgentHelp: AroundScreen {
    var inFront: Bool { UIApplication.shared.applicationState == .active }

    var bottom: CGFloat {
        guard let window = front else { return 0 }
        guard let keyboard else { return window.bounds.height }
        return min(window.bounds.height, max(0, window.convert(CGPoint(x: 0, y: keyboard), from: window.screen.coordinateSpace).y))
    }

    func hideKeyboard() { front?.endEditing(true) }

    func begins() {
        guard timer == nil else { return }
        last = ""
        // Also while the user scrolls.
        let timer = Timer(timeInterval: looks, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func ends() {
        timer?.invalidate()
        timer = nil
    }

    func look() -> Seen {
        guard let window = front else { return Seen() }
        reader.bottom = bottom
        return reader.look(in: window)
    }

    func ring(_ part: Part?) {
        ringEnds?.cancel()
        drop()
        ringed = part
        guard part != nil else { return }
        let ring = Ring(color)
        self.ring = ring
        followRing()
        ring.appear()
        // What it is around may glide on, or go.
        let follow = CADisplayLink(target: Following(self), selector: #selector(Following.go))
        follow.add(to: .main, forMode: .common)
        self.follow = follow
        ringEnds = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(stays * 1_000_000_000))
            if !Task.isCancelled { self?.ring(nil) }
        }
    }

    /// A display link holds what it calls, and would hold us for ever.
    private final class Following: NSObject {
        private weak var help: AgentHelp?
        init(_ help: AgentHelp) { self.help = help }
        @MainActor @objc func go(_ link: CADisplayLink) { if let help { help.followRing() } else { link.invalidate() } }
    }
}

/// Shows the user what the agent means: takes no touch, and goes by itself.
private final class Ring: UIView, Ours {
    init(_ color: UIColor) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.borderColor = color.cgColor
        layer.borderWidth = 3
        layer.cornerRadius = 10
    }
    required init?(coder: NSCoder) { fatalError("only made in code") }

    func appear() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        alpha = 0
        layer.transform = CATransform3DMakeScale(1.12, 1.12, 1)
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.alpha = 1
            self.layer.transform = CATransform3DIdentity
        }
    }
}

private final class Note: UIView, Ours {
    private let label = UILabel()
    private let button = UIButton(type: .custom)
    private let onStop: () -> Void

    init(_ onStop: @escaping () -> Void) {
        self.onStop = onStop
        super.init(frame: .zero)
        backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 1)
        label.textColor = .white
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        button.titleLabel?.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.setTitleColor(.white, for: .normal)
        button.layer.cornerRadius = 16
        button.addAction(UIAction { [weak self] _ in self?.onStop() }, for: .touchUpInside)
        addSubview(label)
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError("only made in code") }

    func show(_ text: String, stop: String?, _ color: UIColor) {
        button.backgroundColor = color
        button.isHidden = stop == nil
        if button.currentTitle != stop { button.setTitle(stop, for: .normal) }
        guard label.text != text else { return }
        label.text = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func sizes(_ width: CGFloat) -> (button: CGSize, label: CGSize) {
        let free = max(0, width - 32)
        let own = button.isHidden ? .zero : button.intrinsicContentSize
        let pressed = button.isHidden ? .zero : CGSize(width: max(56, own.width + 24), height: max(32, own.height + 8))
        let words = label.sizeThatFits(CGSize(width: max(40, free - (button.isHidden ? 0 : pressed.width + 12)), height: .greatestFiniteMagnitude))
        return (pressed, words)
    }

    func height(for width: CGFloat) -> CGFloat {
        let (pressed, words) = sizes(width)
        return max(48, max(pressed.height, words.height) + 16).rounded(.up)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let edges = safeAreaInsets, width = bounds.width - edges.left - edges.right
        let (pressed, words) = sizes(width), high = height(for: width)
        let gap: CGFloat = button.isHidden ? 0 : 12, left = edges.left + max(16, (width - words.width - gap - pressed.width) / 2)
        let right = effectiveUserInterfaceLayoutDirection == .rightToLeft
        label.frame = CGRect(x: right ? left + pressed.width + gap : left, y: (high - words.height) / 2, width: words.width, height: words.height)
        button.frame = CGRect(x: right ? left : left + words.width + gap, y: (high - pressed.height) / 2, width: pressed.width, height: pressed.height)
    }

    /// The whole height of the note is the button's, for a thumb.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard bounds.contains(point) else { return nil }
        return !button.isHidden && button.frame.insetBy(dx: -8, dy: -12).contains(point) ? button : self
    }
}
#endif
