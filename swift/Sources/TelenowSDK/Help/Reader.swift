// Reads the screen the user is on: from the views themselves, so that an app stays as it is. Only what is really in front of
// the user counts: not what another view covers, nor what is behind a sheet.
//
// Of what SwiftUI shows, fields, switches, lists, titles and tabs are ordinary views too. The rest has a `Mark` behind it
// (`SwiftUI.swift`).
// Who calls it: `AgentHelp.swift`. What becomes of it: `Screen.swift`.

#if os(iOS)
import UIKit

@MainActor
final class Reader {
    private var window = UIWindow()
    private var parts: [Part] = []
    private var labels: [UILabel] = []
    private var marks: [(mark: Mark, box: CGRect)] = []
    private var here: String?
    /// Where a part is now, for the ring.
    private var places: [String: () -> CGRect?] = [:]

    /// The lowest line that the keyboard leaves free.
    var bottom: CGFloat = 0

    func box(of key: String) -> CGRect? { places[key]?() }

    func look(in window: UIWindow) -> Seen {
        self.window = window
        parts = []
        labels = []
        marks = []
        places = [:]
        here = nil
        guard let root = window.rootViewController else { return Seen() }
        // What is presented is all the user can touch, unless it is a sheet that leaves the rest open to them.
        var stack = [root]
        while let next = stack.last?.presentedViewController, !next.isBeingDismissed { stack.append(next) }
        var open: [UIViewController] = []
        for one in stack.reversed() {
            open.insert(one, at: 0)
            guard #available(iOS 15, *), one.sheetPresentationController?.largestUndimmedDetentIdentifier != nil else { break }
        }
        for one in open { gather(one.view) }
        for one in open {
            if let alert = one as? UIAlertController { read(alert) } else { visit(one.view, []) }
        }
        let named = here ?? stack.reversed().lazy.compactMap { $0 is UIAlertController ? nil : self.name(of: $0) }.first
        return Seen(here: named, parts: parts)
    }

    // MARK: - From view to view

    private func isSeen(_ view: UIView) -> Bool { !view.isHidden && view.alpha > 0.01 && !(view is Ours) }

    /// The words on labels, which name the fields beside them, and the marks: both are needed before the first part is read.
    private func gather(_ view: UIView) {
        guard isSeen(view), view.said?.isPrivate != true else { return }
        if let label = view as? UILabel { return labels.append(label) }
        if let mark = view as? Mark { return marks.append((mark, boxOf(mark))) }
        view.subviews.forEach(gather)
    }

    private func visit(_ view: UIView, _ areas: [Area]) {
        guard isSeen(view), !view.accessibilityElementsHidden else { return }
        let said = view.said
        if said?.isPrivate == true { return }
        if let mark = view as? Mark { return read(mark, areas) }
        if let choice = said?.choice { return add(choice, view, areas) }
        if let press = said?.press, let label = label(of: view) { return add(.button, label, view, areas, press: press) }

        switch view {
        case let field as UITextField: read(field, areas)
        case let field as UITextView where field.isEditable: read(field, areas)
        case let toggle as UISwitch: read(toggle, areas)
        case let segments as UISegmentedControl: read(segments, areas)
        case let picker as UIDatePicker: read(picker, areas)
        case let wheel as UIPickerView: read(wheel, wheel, areas)
        case let slider as UISlider:
            readNumber(slider, areas, from: Double(slider.minimumValue), to: Double(slider.maximumValue), get: { Double(slider.value) }, set: { slider.setValue(Float($0), animated: true) })
        case let stepper as UIStepper:
            readNumber(stepper, areas, from: stepper.minimumValue, to: stepper.maximumValue, get: { stepper.value }, set: { stepper.value = $0 })
        case let bar as UITabBar: read(bar)
        case let bar as UINavigationBar: read(bar)
        case let bar as UIToolbar: read((bar.items ?? []).map { ($0, nil) }, in: bar)
        case let button as UIButton: read(button, areas)
        case let label as UILabel: read(label, areas)
        case is UIRefreshControl, is UIPageControl: break
        case let control as UIControl:
            if let label = label(of: control) { add(.button, label, control, areas, press: pressing(control)) } else { visitAll(in: control, areas) }
        default:
            if let row = view as? UITableViewCell { read(row, areas) }
            if let cell = view as? UICollectionViewCell { read(cell, areas) }
            if let role = said?.role, let label = label(of: view) { return add(role == .heading ? .heading : .message, label, view, areas) }
            visitAll(in: view, areas)
        }
    }

    private func visitAll(in view: UIView, _ areas: [Area]) {
        var areas = areas
        if let list = view as? UIScrollView, let area = Scrolling(list, box: boxOf(list)) { areas.append(area) }
        // A window an app has built itself: what is beside it is not for the user now.
        let front = view.subviews.last { $0.accessibilityViewIsModal && isSeen($0) }
        (front.map { [$0] } ?? view.subviews).forEach { visit($0, areas) }
    }

    // MARK: - What is there

    private func add(_ kind: Kind, _ label: String, _ view: UIView, _ areas: [Area], at place: (() -> CGRect?)? = nil, state: [String] = [], options: [String]? = nil,
                     isPrivate: Bool = false, isDisabled: Bool? = nil, press: (@MainActor () throws -> Void)? = nil, fill: (@MainActor (String) async throws -> String?)? = nil) {
        let place = place ?? { [weak view, weak window] in view.flatMap { $0.window === window && window != nil ? $0.convert($0.bounds, to: nil) : nil } }
        guard let box = place(), box.width > 1, box.height > 1, isInFront(view, box, areas, kind), view is Mark || !isMarked(box, kind) else { return }
        let off = isDisabled ?? (!view.isUserInteractionEnabled && kind != .heading && kind != .message)
        let key = "\(view.says.number)/\(kind.rawValue)/\(plain(label))"
        places[key] = place
        parts.append(Part(key: key, kind: kind, label: label, box: box, state: state, options: options, isPrivate: isPrivate, isDisabled: off, areas: areas, press: press, fill: fill))
    }

    /// The user can get to it: it is in the window or can be scrolled to, and nothing lies over it.
    private func isInFront(_ view: UIView, _ box: CGRect, _ areas: [Area], _ kind: Kind) -> Bool {
        let outer = areas.first?.box ?? box
        guard outer.intersects(window.bounds) else { return false }
        let free = areas.reduce(box.intersection(CGRect(x: 0, y: 0, width: window.bounds.width, height: bottom))) { $0.intersection($1.box) }
        // Out of sight now: whether something lies over it is seen once it is there.
        guard !free.isNull, free.width > 1, free.height > 1 else { return !areas.isEmpty || box.intersects(window.bounds) }
        return [0.5, 0.2, 0.8].contains { at in
            let point = CGPoint(x: free.minX + free.width * at, y: free.midY)
            guard let hit = window.hitTest(point, with: nil), !(hit is Ours) else { return true }
            if hit === view || hit.isDescendant(of: view) || view.isDescendant(of: hit) { return true }
            if view is Mark, box.insetBy(dx: -12, dy: -12).contains(boxOf(hit)) || isBehind(hit, view) { return true }
            // Words take no touch, so what is found is often just what lies around them. A window of the app covers all.
            return (kind == .heading || kind == .message) && !boxOf(hit).insetBy(dx: -8, dy: -8).contains(window.bounds)
        }
    }

    /// SwiftUI draws a part in views of its own beside the mark. What is as large as the part is the part itself, and what was
    /// drawn before the mark does not lie over it.
    private func isBehind(_ one: UIView, _ other: UIView) -> Bool {
        func way(_ view: UIView) -> [UIView] { Array(sequence(first: view, next: \.superview)).reversed() }
        let its = way(one), others = way(other)
        guard let at = zip(its, others).enumerated().first(where: { $1.0 !== $1.1 })?.offset, at > 0 else { return false }
        let all = its[at - 1].subviews
        guard let first = all.firstIndex(of: its[at]), let second = all.firstIndex(of: others[at]) else { return false }
        return first < second
    }

    /// The app has said itself what is here (`SwiftUI.swift`).
    private func isMarked(_ box: CGRect, _ kind: Kind) -> Bool {
        marks.contains { mark, all in
            guard all.contains(CGPoint(x: box.midX, y: box.midY)) else { return false }
            switch mark.what {
            case .hidden: return true
            case .button, .choice: return kind != .field && kind != .box
            default: return false
            }
        }
    }

    private func read(_ mark: Mark, _ areas: [Area]) {
        let box = boxOf(mark)
        let isHidden = marks.contains { one, all in
            if case .hidden = one.what { return one !== mark && all.contains(CGPoint(x: box.midX, y: box.midY)) }
            return false
        }
        if isHidden { return }
        switch mark.what {
        case .button(let label, let press): add(.button, label, mark, areas, isDisabled: !mark.isEnabled, press: press)
        case .choice(let choice): add(choice, mark, areas, isEnabled: mark.isEnabled)
        case .heading(let text): add(.heading, text, mark, areas, isDisabled: false)
        case .message(let text): add(.message, text, mark, areas, isDisabled: false)
        case .screen(let name): if box.intersects(window.bounds) { here = name }
        case .label, .hidden, nil: break
        }
    }

    private func add(_ choice: Choice, _ view: UIView, _ areas: [Area], isEnabled: Bool = true) {
        let value = choice.value() ?? ""
        add(.choice, choice.label, view, areas, state: [value.isEmpty ? "empty" : "filled"], options: choice.options, isPrivate: isPrivate(names: [choice.label]),
            isDisabled: choice.onChoose == nil || !isEnabled, fill: { option in
                choice.onChoose?(option)
                await pause(50)
                // What an app hands over with SwiftUI is as it was when it was drawn. The new one is with the mark by now.
                if let mark = view as? Mark, case .choice(let now) = mark.what { return now.value() ?? "" }
                return choice.value() ?? ""
            })
    }

    private func read(_ field: UITextField, _ areas: [Area]) {
        let label = nameOfField(field, placeholder: field.placeholder ?? field.attributedPlaceholder?.string)
        let own = isPrivate(obscured: field.isSecureTextEntry, hints: [field.textContentType?.rawValue ?? ""], names: [label, field.accessibilityIdentifier])
        let state = own ? [] : [(field.text ?? "").isEmpty ? "empty" : "filled"]
        // It is not typed in: a wheel comes up in place of the keyboard.
        if let wheel = field.inputView as? UIPickerView, !own { return read(wheel, field, areas, label: label, value: { field.text ?? "" }) }
        let picker = field.inputView as? UIDatePicker
        add(.field, label, field, areas, state: state + (picker.map { [Dates.hint($0)] } ?? digits(field.keyboardType)), isPrivate: own, isDisabled: !field.isEnabled || !field.isUserInteractionEnabled,
            fill: { [weak field] text in
                guard let field else { return "" }
                if let picker = field.inputView as? UIDatePicker {
                    try Dates.set(picker, text)
                    await pause(50)
                    return field.text ?? ""
                }
                // As if the user had typed it. The app may refuse it, or write it itself in another way.
                let before = field.text ?? ""
                let all = NSRange(location: 0, length: before.utf16.count)
                if field.delegate?.textField?(field, shouldChangeCharactersIn: all, replacementString: text) ?? true { field.text = text }
                field.sendActions(for: .editingChanged)
                NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
                await pause(50)
                return taken(before: before, now: field.text ?? "", wanted: text)
            })
    }

    private func read(_ field: UITextView, _ areas: [Area]) {
        let label = nameOfField(field, placeholder: nil)
        let own = isPrivate(obscured: field.isSecureTextEntry, hints: [field.textContentType?.rawValue ?? ""], names: [label, field.accessibilityIdentifier])
        add(.field, label, field, areas, state: own ? [] : [field.text.isEmpty ? "empty" : "filled"], isPrivate: own, fill: { [weak field] text in
            guard let field else { return "" }
            let before = field.text ?? ""
            let all = NSRange(location: 0, length: before.utf16.count)
            if field.delegate?.textView?(field, shouldChangeTextIn: all, replacementText: text) ?? true { field.text = text }
            field.delegate?.textViewDidChange?(field)
            NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: field)
            await pause(50)
            return taken(before: before, now: field.text ?? "", wanted: text)
        })
    }

    private func digits(_ keyboard: UIKeyboardType) -> [String] {
        [.numberPad, .decimalPad, .asciiCapableNumberPad].contains(keyboard) ? ["a number"] : []
    }

    private func read(_ toggle: UISwitch, _ areas: [Area]) {
        add(.box, nameOfField(toggle, placeholder: nil), toggle, areas, state: [toggle.isOn ? "ticked" : "not ticked"], isDisabled: !toggle.isEnabled, fill: { [weak toggle] text in
            guard let toggle else { return "" }
            if toggle.isOn != (text == "on") {
                toggle.setOn(text == "on", animated: true)
                toggle.sendActions(for: .valueChanged)
                await pause(50)
            }
            return toggle.isOn ? "on" : "off"
        })
    }

    private func read(_ segments: UISegmentedControl, _ areas: [Area]) {
        let options = (0..<segments.numberOfSegments).map { segments.titleForSegment(at: $0) ?? segments.imageForSegment(at: $0)?.accessibilityLabel ?? "Part \($0 + 1)" }
        let chosen = segments.selectedSegmentIndex
        let label = nameOfField(segments, placeholder: nil)
        add(.choice, label.isEmpty ? options.first ?? "" : label, segments, areas, state: [options.indices.contains(chosen) ? "now '\(plain(options[chosen], 40))'" : "empty"], options: options,
            isDisabled: !segments.isEnabled, fill: { [weak segments] option in
                guard let segments, let at = options.firstIndex(of: option) else { return "" }
                segments.selectedSegmentIndex = at
                segments.sendActions(for: .valueChanged)
                await pause(50)
                return segments.selectedSegmentIndex == at ? option : ""
            })
    }

    private func read(_ picker: UIDatePicker, _ areas: [Area]) {
        add(.field, nameOfField(picker, placeholder: nil), picker, areas, state: [Dates.hint(picker)], isDisabled: !picker.isEnabled, fill: { [weak picker] text in
            guard let picker else { return "" }
            try Dates.set(picker, text)
            await pause(50)
            return text
        })
    }

    /// With one wheel, whose rows are words. `view`: what the user sees of it, the wheel itself or the field it belongs to.
    private func read(_ wheel: UIPickerView, _ view: UIView, _ areas: [Area], label: String? = nil, value: (() -> String)? = nil) {
        func title(_ row: Int) -> String? {
            wheel.delegate?.pickerView?(wheel, titleForRow: row, forComponent: 0) ?? wheel.delegate?.pickerView?(wheel, attributedTitleForRow: row, forComponent: 0)?.string
        }
        guard wheel.numberOfComponents == 1, wheel.numberOfRows(inComponent: 0) <= 500 else { return }
        let options = (0..<wheel.numberOfRows(inComponent: 0)).map(title)
        guard !options.isEmpty, !options.contains(nil) else { return }
        let words = options.compactMap { $0 }
        let now = value?() ?? words[min(max(0, wheel.selectedRow(inComponent: 0)), words.count - 1)]
        add(.choice, label ?? nameOfField(wheel, placeholder: nil), view, areas, state: [now.isEmpty ? "empty" : "now '\(plain(now, 40))'"], options: words, fill: { [weak wheel] option in
            guard let wheel, let row = words.firstIndex(of: option) else { return "" }
            wheel.selectRow(row, inComponent: 0, animated: true)
            wheel.delegate?.pickerView?(wheel, didSelectRow: row, inComponent: 0)
            await pause(50)
            return wheel.selectedRow(inComponent: 0) == row ? option : ""
        })
    }

    private func readNumber(_ control: UIControl, _ areas: [Area], from: Double, to: Double, get: @escaping () -> Double, set: @escaping (Double) -> Void) {
        func words(_ number: Double) -> String { String(format: "%g", number) }
        add(.field, nameOfField(control, placeholder: nil), control, areas, state: ["a number from \(words(from)) to \(words(to)), now \(words(get()))"], isDisabled: !control.isEnabled, fill: { [weak control] text in
            guard let number = Double(text.trimmingCharacters(in: .whitespaces)), number >= from, number <= to else {
                throw Refused("It takes a number from \(words(from)) to \(words(to)).")
            }
            set(number)
            control?.sendActions(for: .valueChanged)
            await pause(50)
            return abs(get() - number) < 0.001 * max(1, abs(number)) ? text : words(get())
        })
    }

    private func read(_ button: UIButton, _ areas: [Area]) {
        guard let label = label(of: button) ?? button.currentTitle ?? words(on: button) else { return }
        // One that opens a list of its own: the list itself cannot be pressed from here, but what is in it can be done.
        if button.showsMenuAsPrimaryAction, let menu = button.menu {
            let actions = actions(in: menu)
            let chosen = actions.first { $0.state == .on }
            return add(.choice, label, button, areas, state: chosen.map { ["now '\(plain($0.title, 40))'"] } ?? [], options: actions.map(\.title), isDisabled: !button.isEnabled, fill: { [weak button] option in
                guard let button, let action = actions.first(where: { $0.title == option }), !action.attributes.contains(.disabled) else { return "" }
                button.sendAction(action)
                if #available(iOS 15, *), button.changesSelectionAsPrimaryAction {
                    for one in actions { one.state = one === action ? .on : .off }
                    button.menu = menu
                }
                await pause(50)
                return option
            })
        }
        add(.button, label, button, areas, state: button.isSelected ? ["chosen"] : [], isDisabled: !button.isEnabled || !button.isUserInteractionEnabled, press: pressing(button))
    }

    private func actions(in menu: UIMenu) -> [UIAction] {
        menu.children.flatMap { one in (one as? UIAction).map { [$0] } ?? (one as? UIMenu).map(actions) ?? [] }
    }

    private func pressing(_ control: UIControl) -> @MainActor () throws -> Void {
        { [weak control] in
            guard let control else { return }
            let known = [UIControl.Event.touchUpInside, .primaryActionTriggered].filter(control.allControlEvents.contains)
            if known.isEmpty && !control.accessibilityActivate() { throw Reader.onlyByFinger }
            known.forEach { control.sendActions(for: $0) }
        }
    }

    private static let onlyByFinger = Refused("That can only be pressed by the user. Ask them to do it.")

    private func read(_ label: UILabel, _ areas: [Area]) {
        guard let text = label.said?.label ?? label.text, !text.isEmpty else { return }
        switch label.said?.role {
        case .message: add(.message, text, label, areas)
        case .heading: add(.heading, text, label, areas)
        case nil: if isHeading(label) { add(.heading, text, label, areas) }
        }
    }

    private func isHeading(_ label: UILabel) -> Bool {
        if label.said?.role == .heading || label.accessibilityTraits.contains(.header) { return true }
        var above = label.superview
        while let one = above, !(one is UIScrollView) {
            if one is UITableViewHeaderFooterView { return true }
            above = one.superview
        }
        return false
    }

    private func read(_ row: UITableViewCell, _ areas: [Area]) {
        guard let table = around(row, UITableView.self), let path = table.indexPath(for: row), table.allowsSelection || table.allowsMultipleSelection, row.selectionStyle != .none,
              let label = row.said?.label ?? words(on: row), table.delegate?.tableView?(table, shouldHighlightRowAt: path) != false else { return }
        let tells = table.delegate?.responds(to: #selector(UITableViewDelegate.tableView(_:didSelectRowAt:))) ?? false
        // It has a wish of the user's to follow all the same, for example to a screen of a storyboard.
        guard tells || row.accessoryType == .disclosureIndicator else { return }
        add(.button, label, row, areas, state: row.isSelected || row.accessoryType == .checkmark ? ["chosen"] : [], press: { [weak table, weak row] in
            guard let table, let row, let path = table.indexPath(for: row) else { return }
            guard tells, let delegate = table.delegate else { throw Reader.onlyByFinger }
            var at = path
            if delegate.responds(to: #selector(UITableViewDelegate.tableView(_:willSelectRowAt:))) {
                guard let wanted = delegate.tableView?(table, willSelectRowAt: path) else { throw Refused("The app does not let this row be chosen now.") }
                at = wanted
            }
            table.selectRow(at: at, animated: true, scrollPosition: .none)
            delegate.tableView?(table, didSelectRowAt: at)
        })
    }

    private func read(_ cell: UICollectionViewCell, _ areas: [Area]) {
        guard let list = around(cell, UICollectionView.self), let path = list.indexPath(for: cell), list.allowsSelection || list.allowsMultipleSelection, let label = cell.said?.label ?? words(on: cell),
              let delegate = list.delegate, delegate.responds(to: #selector(UICollectionViewDelegate.collectionView(_:didSelectItemAt:))), delegate.collectionView?(list, shouldHighlightItemAt: path) != false
        else { return }
        add(.button, label, cell, areas, state: cell.isSelected ? ["chosen"] : [], press: { [weak list, weak cell] in
            guard let list, let cell, let path = list.indexPath(for: cell) else { return }
            if list.delegate?.collectionView?(list, shouldSelectItemAt: path) == false { throw Refused("The app does not let this be chosen now.") }
            list.selectItem(at: path, animated: true, scrollPosition: [])
            list.delegate?.collectionView?(list, didSelectItemAt: path)
        })
    }

    // MARK: - Bars, and the questions of the phone

    private func read(_ bar: UITabBar) {
        let owner = bar.delegate as? UITabBarController
        for item in bar.items ?? [] {
            guard let label = item.accessibilityLabel ?? item.title, !label.isEmpty else { continue }
            add(.button, label, bar, [], at: placeOfWords(item.title ?? label, in: bar), state: bar.selectedItem === item ? ["chosen"] : [], isDisabled: !item.isEnabled, press: { [weak bar, weak owner] in
                guard let bar else { return }
                guard let owner else {
                    bar.selectedItem = item
                    bar.delegate?.tabBar?(bar, didSelect: item)
                    return
                }
                guard let screen = owner.viewControllers?.first(where: { $0.tabBarItem === item }) else { throw Reader.onlyByFinger }
                if owner.delegate?.tabBarController?(owner, shouldSelect: screen) == false { return }
                owner.selectedViewController = screen
                owner.delegate?.tabBarController?(owner, didSelect: screen)
            })
        }
    }

    private func read(_ bar: UINavigationBar) {
        guard let top = bar.topItem else { return }
        var items: [(UIBarButtonItem?, (() -> Void)?)] = []
        let left = top.leftBarButtonItems ?? []
        if bar.backItem != nil, !top.hidesBackButton, left.isEmpty || top.leftItemsSupplementBackButton {
            items.append((nil, { [weak bar] in _ = (bar?.delegate as? UINavigationController)?.popViewController(animated: true) }))
        }
        read(items + left.map { ($0, nil) } + (top.rightBarButtonItems ?? []).reversed().map { ($0, nil) }, in: bar)
        if let view = top.titleView { visit(view, []) }
        // A field to search in, under the title.
        if let search = top.searchController?.searchBar, search.isDescendant(of: bar) { visit(search, []) }
    }

    /// From left to right. No item: the way back.
    private func read(_ items: [(item: UIBarButtonItem?, back: (() -> Void)?)], in bar: UIView) {
        let shown = items.filter { $0.item?.customView == nil && ($0.item == nil || $0.item?.title != nil || $0.item?.image != nil || $0.item?.action != nil || $0.item?.primaryAction != nil) }
        let views = pressed(in: bar).sorted { boxOf($0).minX < boxOf($1).minX }
        for (at, one) in shown.enumerated() {
            // The bar keeps to itself which view is whose. When there are as many as items, they are in the same order.
            let view = views.count == shown.count ? views[at] : nil
            let label = one.item == nil ? "Back" : one.item?.accessibilityLabel ?? one.item?.title ?? one.item?.primaryAction?.title ?? view.flatMap(self.label) ?? ""
            guard !label.isEmpty else { continue }
            let place = view.map { view in { [weak view] in view.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) } } } ?? placeOfWords(label, in: bar)
            add(.button, label, bar, [], at: place, isDisabled: one.item?.isEnabled == false, press: {
                guard let item = one.item else { return one.back?() ?? () }
                if let action = item.primaryAction { return UIControl().sendAction(action) }
                guard let action = item.action, UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil) else { throw Reader.onlyByFinger }
            })
        }
        for one in items { if let view = one.item?.customView { visit(view, []) } }
    }

    private func pressed(in view: UIView) -> [UIView] {
        guard isSeen(view), view.bounds.width > 1 else { return [] }
        return view is UIControl ? [view] : view.subviews.flatMap(pressed)
    }

    /// A question of the phone (`UIAlertController`). An app cannot answer it for the user, and that is right: so they do.
    private func read(_ alert: UIAlertController) {
        for (kind, text) in [(Kind.heading, alert.title), (.message, alert.message)] {
            if let text, !text.isEmpty { add(kind, text, alert.view, [], at: placeOfWords(text, in: alert.view)) }
        }
        alert.textFields?.forEach { read($0, []) }
        for action in alert.actions {
            guard let title = action.title else { continue }
            add(.button, title, alert.view, [], at: placeOfWords(title, in: alert.view), state: ["only the user presses this"], isDisabled: !action.isEnabled, press: { throw Reader.onlyByFinger })
        }
    }

    /// Where these words are, or all of the view when they are not found.
    private func placeOfWords(_ text: String, in view: UIView) -> () -> CGRect? {
        let label = labels.first { $0.text == text && $0.isDescendant(of: view) }
        return { [weak view, weak label] in
            guard let view, view.window != nil else { return nil }
            return label.map { $0.convert($0.bounds, to: nil).insetBy(dx: -8, dy: -8) } ?? view.convert(view.bounds, to: nil)
        }
    }

    // MARK: - Names

    private func boxOf(_ view: UIView) -> CGRect { view.convert(view.bounds, to: nil) }

    private func around<T: UIView>(_ view: UIView, _ kind: T.Type) -> T? {
        var one = view.superview
        while let now = one, !(now is T) { one = now.superview }
        return one as? T
    }

    private func label(of view: UIView) -> String? {
        let label = view.said?.label ?? view.accessibilityLabel ?? words(on: view)
        return label.flatMap { plain($0).isEmpty ? nil : $0 }
    }

    /// The first words on it.
    private func words(on view: UIView) -> String? {
        let all = labels.filter { $0.isDescendant(of: view) }.compactMap(\.text).filter { !plain($0).isEmpty }
        return all.isEmpty ? nil : all.prefix(3).joined(separator: ", ")
    }

    private func nameOfField(_ view: UIView, placeholder: String?) -> String {
        if let label = view.said?.label { return label }
        let box = boxOf(view)
        for (mark, all) in marks {
            if case .label(let name) = mark.what, all.insetBy(dx: -2, dy: -2).contains(CGPoint(x: box.midX, y: box.midY)) { return name }
        }
        if let label = view.accessibilityLabel, !plain(label).isEmpty, label != placeholder { return label }
        // The example in a field ("Asha Rao") may not say what it is for, and the words beside it may belong to another one: both.
        let both = [wordsBeside(view, box), placeholder].compactMap { $0 }.filter { !plain($0).isEmpty }
        return both.isEmpty ? view.accessibilityIdentifier ?? "" : both.joined(separator: ", ")
    }

    /// The words before it in its line, or right above it.
    private func wordsBeside(_ view: UIView, _ box: CGRect) -> String? {
        let row = around(view, UITableViewCell.self) ?? around(view, UICollectionViewCell.self) as UIView?
        var best: (far: CGFloat, text: String)?
        // The title of the screen may stand right above a field, and does not name it.
        for label in labels where !label.isDescendant(of: view) && row.map(label.isDescendant) ?? true && !isHeading(label) && around(label, UINavigationBar.self) == nil {
            let its = boxOf(label)
            let before = its.maxX <= box.minX + 4 && its.midY > box.minY - 4 && its.midY < box.maxY + 4
            let above = its.maxY <= box.minY + 4 && box.minY - its.maxY < 16 && its.minX < box.midX && its.maxX > box.minX
            guard before || above, let text = label.text, !text.isEmpty else { continue }
            let far = before ? (box.minX - its.maxX) / 4 : box.minY - its.maxY
            if best.map({ far < $0.far }) ?? true { best = (far, text) }
        }
        return best?.text
    }

    private func name(of screen: UIViewController) -> String? {
        if let name = screen.agentScreen { return name }
        if let stack = screen as? UINavigationController { return stack.topViewController.flatMap(name) }
        if let tabs = screen as? UITabBarController { return tabs.selectedViewController.flatMap(name) }
        for title in [screen.navigationItem.title, screen.title] { if let title, !title.isEmpty { return title } }
        return screen.children.reversed().lazy.compactMap { $0.viewIfLoaded?.window == nil ? nil : self.name(of: $0) }.first
    }
}

/// A view that scrolls, and has more than it shows.
@MainActor
private final class Scrolling: Area {
    private let view: UIScrollView
    let key: String, box: CGRect, sideways: Bool, lazy: Bool

    init?(_ view: UIScrollView, box: CGRect) {
        let inside = view.bounds.inset(by: view.adjustedContentInset)
        let down = view.contentSize.height > inside.height + 1, side = view.contentSize.width > inside.width + 1
        guard view.isScrollEnabled, down || side else { return nil }
        self.view = view
        // Bars lie over its edges.
        let bars = view.adjustedContentInset
        self.box = box.inset(by: UIEdgeInsets(top: max(0, bars.top), left: max(0, bars.left), bottom: max(0, bars.bottom), right: max(0, bars.right)))
        key = "list \(view.says.number)"
        sideways = !down
        // SwiftUI does not say it of its own lists.
        lazy = view is UITableView || view is UICollectionView || String(describing: type(of: view)).contains("Hosting")
    }

    private var ends: (first: CGFloat, last: CGFloat) {
        let edges = view.adjustedContentInset
        return sideways ? (-edges.left, max(-edges.left, view.contentSize.width + edges.right - view.bounds.width))
            : (-edges.top, max(-edges.top, view.contentSize.height + edges.bottom - view.bounds.height))
    }
    private var now: CGFloat { sideways ? view.contentOffset.x : view.contentOffset.y }

    func more(ahead: Bool) -> Bool { ahead ? now < ends.last - 1 : now > ends.first + 1 }
    func scroll(by: CGFloat) { go(to: now + by) }
    func scrollToEnd(ahead: Bool) { go(to: ahead ? ends.last : ends.first) }

    private func go(to: CGFloat) {
        let place = min(ends.last, max(ends.first, to))
        view.setContentOffset(sideways ? CGPoint(x: place, y: view.contentOffset.y) : CGPoint(x: view.contentOffset.x, y: place), animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

/// A wheel or a calendar takes one way to write a day and a time, whatever the phone's language is.
@MainActor
private enum Dates {
    private static func ways(_ picker: UIDatePicker) -> [String] {
        switch picker.datePickerMode {
        case .date: return ["yyyy-MM-dd"]
        case .time: return ["HH:mm"]
        case .dateAndTime: return ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm"]
        default: return []
        }
    }

    static func hint(_ picker: UIDatePicker) -> String {
        switch picker.datePickerMode {
        case .date: return "a date: write YYYY-MM-DD"
        case .time: return "a time: write HH:MM"
        case .dateAndTime: return "a date and a time: write YYYY-MM-DD HH:MM"
        default: return "only the user sets this"
        }
    }

    static func set(_ picker: UIDatePicker, _ text: String) throws {
        let zone = picker.timeZone ?? .current
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.timeZone = zone
        guard var date = ways(picker).lazy.compactMap({ way -> Date? in
            read.dateFormat = way
            return read.date(from: text.trimmingCharacters(in: .whitespaces))
        }).first else { throw Refused("It takes \(hint(picker)).") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if picker.datePickerMode == .time {
            let time = calendar.dateComponents([.hour, .minute], from: date)
            date = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: picker.date) ?? date
        }
        read.dateFormat = "yyyy-MM-dd HH:mm"
        if let first = picker.minimumDate, picker.datePickerMode == .date ? calendar.startOfDay(for: date) < calendar.startOfDay(for: first) : date < first {
            throw Refused("The earliest it takes is \(read.string(from: first)).")
        }
        if let last = picker.maximumDate, date > last { throw Refused("The latest it takes is \(read.string(from: last)).") }
        picker.setDate(date, animated: true)
        picker.sendActions(for: .valueChanged)
    }
}
#endif
