import Observation
import SwiftUI

enum TerminalKey: Equatable, Sendable {
    case up, down, left, right, home, end, pageUp, pageDown, deleteForward
    case escape, tab, backTab, enter, backspace
    case function(Int)

    func sequence(applicationCursor: Bool) -> String {
        let escape = "\u{1B}"
        let cursorPrefix = applicationCursor ? escape + "O" : escape + "["
        switch self {
        case .up: return cursorPrefix + "A"
        case .down: return cursorPrefix + "B"
        case .right: return cursorPrefix + "C"
        case .left: return cursorPrefix + "D"
        case .home: return cursorPrefix + "H"
        case .end: return cursorPrefix + "F"
        case .pageUp: return escape + "[5~"
        case .pageDown: return escape + "[6~"
        case .deleteForward: return escape + "[3~"
        case .escape: return escape
        case .tab: return "\t"
        case .backTab: return escape + "[Z"
        case .enter: return "\r"
        case .backspace: return "\u{7F}"
        case .function(let number):
            switch number {
            case 1...4: return escape + "O" + String(Unicode.Scalar(UInt8(79 + number)))
            case 5: return escape + "[15~"
            case 6...10: return escape + "[\(11 + number)~"
            case 11, 12: return escape + "[\(12 + number)~"
            default: return ""
            }
        }
    }
}

enum TerminalControl {
    /// The control byte produced by holding Ctrl with the given character, or nil when none exists.
    static func character(for text: String) -> String? {
        guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
        switch scalar {
        case "a"..."z": return String(Unicode.Scalar(scalar.value - 0x60)!)
        case "A"..."Z": return String(Unicode.Scalar(scalar.value - 0x40)!)
        case "@", " ", "2": return "\u{00}"
        case "[", "3": return "\u{1B}"
        case "\\", "4": return "\u{1C}"
        case "]", "5": return "\u{1D}"
        case "^", "6": return "\u{1E}"
        case "_", "7": return "\u{1F}"
        case "?", "8": return "\u{7F}"
        default: return nil
        }
    }
}

enum TerminalPalette {
    static let defaultForeground = Color(white: 0.86)
    static let defaultBackground = Color.black

    private static let base: [(Double, Double, Double)] = [
        (0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16), (36, 114, 200), (188, 63, 188),
        (17, 168, 205), (229, 229, 229), (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67),
        (59, 142, 234), (214, 112, 214), (41, 184, 219), (255, 255, 255)
    ]

    static func rgb(_ color: TerminalStyle.Color) -> (red: Double, green: Double, blue: Double) {
        switch color {
        case .rgb(let r, let g, let b): return (Double(r), Double(g), Double(b))
        case .indexed(let index):
            let value = Int(index)
            if value < 16 { return (base[value].0, base[value].1, base[value].2) }
            if value < 232 {
                let levels: [Double] = [0, 95, 135, 175, 215, 255]
                let offset = value - 16
                return (levels[offset / 36], levels[(offset / 6) % 6], levels[offset % 6])
            }
            let gray = Double(8 + 10 * (value - 232))
            return (gray, gray, gray)
        }
    }

    static func color(_ terminalColor: TerminalStyle.Color) -> Color {
        let value = rgb(terminalColor)
        return Color(red: value.red / 255, green: value.green / 255, blue: value.blue / 255)
    }
}

/// Converts emulator rows into attributed text using a fixed monospaced font.
enum TerminalRenderer {
    static func attributed(_ line: [TerminalCell], fontSize: CGFloat, cursorColumn: Int? = nil) -> AttributedString {
        var result = AttributedString()
        var lastVisible = line.count - 1
        while lastVisible >= 0, line[lastVisible].isBlank, lastVisible != cursorColumn { lastVisible -= 1 }
        var column = 0
        while column <= lastVisible {
            var style = line[column].style
            var text = ""
            let isCursor = column == cursorColumn
            var next = column
            while next <= lastVisible, line[next].style == style, (next == cursorColumn) == isCursor {
                text += line[next].text
                next += 1
                if isCursor { break }
            }
            var run = AttributedString(text)
            if isCursor { style.inverse.toggle() }
            apply(style, to: &run, fontSize: fontSize)
            result += run
            column = next
        }
        return result
    }

    private static func apply(_ style: TerminalStyle, to run: inout AttributedString, fontSize: CGFloat) {
        var foreground = style.foreground
        if style.bold, case .indexed(let index)? = foreground, index < 8 { foreground = .indexed(index + 8) }
        var font = Font.system(size: fontSize, design: .monospaced)
        if style.bold { font = font.weight(.bold) }
        if style.italic { font = font.italic() }
        run.font = font
        var textColor = foreground.map(TerminalPalette.color) ?? TerminalPalette.defaultForeground
        var backColor = style.background.map(TerminalPalette.color)
        if style.inverse {
            let swapped = backColor ?? TerminalPalette.defaultBackground
            backColor = textColor
            textColor = swapped
        }
        if style.dim { textColor = textColor.opacity(0.6) }
        run.foregroundColor = textColor
        if let backColor { run.backgroundColor = backColor }
        if style.underline { run.underlineStyle = .single }
        if style.strikethrough { run.strikethroughStyle = .single }
    }
}

@MainActor @Observable
final class TerminalSession {
    static let fontSize: CGFloat = 12.5

    private(set) var emulator = TerminalEmulator()
    private(set) var historyLines: [AttributedString] = []
    private(set) var screenLines: [AttributedString] = []
    private(set) var revision = 0
    var controlLatched = false
    var connected = false

    @ObservationIgnored var output: (@Sendable (String) -> Void)?
    @ObservationIgnored var resized: (@Sendable (Int, Int) -> Void)?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var consumedScroll = 0
    @ObservationIgnored private var seenResets = 0

    var title: String { emulator.title }
    var columns: Int { emulator.columns }
    var rows: Int { emulator.rows }

    func start(columns: Int, rows: Int) {
        emulator = TerminalEmulator(columns: columns, rows: rows)
        historyLines = []
        consumedScroll = 0
        seenResets = 0
        controlLatched = false
        render()
    }

    func attach(output: @escaping @Sendable (String) -> Void, resized: @escaping @Sendable (Int, Int) -> Void) {
        self.output = output
        self.resized = resized
        connected = true
        scheduleRender()
    }

    func detach() {
        output = nil
        resized = nil
        connected = false
        controlLatched = false
        scheduleRender()
    }

    func receive(_ bytes: [UInt8]) {
        emulator.feed(bytes)
        for reply in emulator.takeReplies() { output?(reply) }
        scheduleRender()
    }

    func resize(columns: Int, rows: Int) {
        guard columns != emulator.columns || rows != emulator.rows else { return }
        emulator.resize(columns: columns, rows: rows)
        scheduleRender()
        resized?(columns, rows)
    }

    func type(_ text: String) {
        if controlLatched {
            controlLatched = false
            if let control = TerminalControl.character(for: String(text.prefix(1))) {
                output?(control + String(text.dropFirst()))
                return
            }
        }
        output?(text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r"))
    }

    func press(_ key: TerminalKey) {
        controlLatched = false
        output?(key.sequence(applicationCursor: emulator.applicationCursorKeys))
    }

    func paste(_ text: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        if emulator.bracketedPaste {
            let cleaned = normalized.replacingOccurrences(of: "\u{1B}", with: "")
            output?("\u{1B}[200~" + cleaned + "\u{1B}[201~")
        } else {
            output?(normalized)
        }
    }

    private func scheduleRender() {
        guard renderTask == nil else { return }
        renderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(35))
            guard let self, !Task.isCancelled else { return }
            self.renderTask = nil
            self.render()
        }
    }

    private func render() {
        if seenResets != emulator.scrollbackResets {
            seenResets = emulator.scrollbackResets
            historyLines = emulator.scrollback.map { TerminalRenderer.attributed($0, fontSize: Self.fontSize) }
            consumedScroll = emulator.scrolledLineCount
        } else {
            let fresh = min(emulator.scrollback.count, emulator.scrolledLineCount - consumedScroll)
            if fresh > 0 {
                historyLines += emulator.scrollback.suffix(fresh).map { TerminalRenderer.attributed($0, fontSize: Self.fontSize) }
                if historyLines.count > TerminalEmulator.scrollbackLimit {
                    historyLines.removeFirst(historyLines.count - TerminalEmulator.scrollbackLimit)
                }
            }
            consumedScroll = emulator.scrolledLineCount
        }
        let showCursor = emulator.cursorVisible && connected
        screenLines = emulator.screen.enumerated().map { index, line in
            TerminalRenderer.attributed(line, fontSize: Self.fontSize,
                                        cursorColumn: showCursor && index == emulator.cursorRow ? emulator.cursorColumn : nil)
        }
        revision += 1
    }
}
