import SwiftUI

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
