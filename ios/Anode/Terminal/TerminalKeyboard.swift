import SwiftUI
import UIKit

/// Invisible first responder that turns software and hardware keyboard events into terminal input.
final class TerminalKeyView: UIView, UIKeyInput {
    weak var session: TerminalSession?

    var autocapitalizationType: UITextAutocapitalizationType = .none
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default
    var enablesReturnKeyAutomatically = false

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }

    func insertText(_ text: String) { session?.type(text) }
    func deleteBackward() { session?.press(.backspace) }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses where !(press.key.map(handle) ?? false) { unhandled.insert(press) }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    private func handle(_ key: UIKey) -> Bool {
        guard let session else { return false }
        let named: [UIKeyboardHIDUsage: TerminalKey] = [
            .keyboardUpArrow: .up, .keyboardDownArrow: .down, .keyboardLeftArrow: .left,
            .keyboardRightArrow: .right, .keyboardHome: .home, .keyboardEnd: .end,
            .keyboardPageUp: .pageUp, .keyboardPageDown: .pageDown, .keyboardDeleteForward: .deleteForward,
            .keyboardEscape: .escape, .keyboardReturnOrEnter: .enter, .keyboardDeleteOrBackspace: .backspace
        ]
        if let terminalKey = named[key.keyCode] {
            session.press(terminalKey)
            return true
        }
        if key.keyCode == .keyboardTab {
            session.press(key.modifierFlags.contains(.shift) ? .backTab : .tab)
            return true
        }
        let functionKeys: [UIKeyboardHIDUsage] = [.keyboardF1, .keyboardF2, .keyboardF3, .keyboardF4, .keyboardF5,
                                                  .keyboardF6, .keyboardF7, .keyboardF8, .keyboardF9, .keyboardF10,
                                                  .keyboardF11, .keyboardF12]
        if let index = functionKeys.firstIndex(of: key.keyCode) {
            session.press(.function(index + 1))
            return true
        }
        let base = key.charactersIgnoringModifiers
        if key.modifierFlags.contains(.control), let control = TerminalControl.character(for: base) {
            session.output?(control)
            return true
        }
        if key.modifierFlags.contains(.alternate), !base.isEmpty, !key.modifierFlags.contains(.command) {
            session.output?("\u{1B}" + base)
            return true
        }
        return false
    }
}

struct TerminalKeyboard: UIViewRepresentable {
    let session: TerminalSession
    /// Changing this value brings the keyboard up.
    let focusRequest: Int

    func makeUIView(context: Context) -> TerminalKeyView {
        let view = TerminalKeyView()
        view.session = session
        return view
    }

    func updateUIView(_ view: TerminalKeyView, context: Context) {
        view.session = session
        if context.coordinator.handledRequest != focusRequest {
            context.coordinator.handledRequest = focusRequest
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var handledRequest = 0
    }
}
