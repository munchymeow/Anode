import Foundation

struct TerminalStyle: Equatable, Sendable {
    enum Color: Equatable, Sendable {
        case indexed(UInt8)
        case rgb(UInt8, UInt8, UInt8)
    }

    var foreground: Color?
    var background: Color?
    var bold = false
    var dim = false
    var italic = false
    var underline = false
    var inverse = false
    var strikethrough = false
}

struct TerminalCell: Equatable, Sendable {
    /// Grapheme shown in the cell. Empty for the right half of a double-width character.
    var text = " "
    var style = TerminalStyle()

    var isBlank: Bool { text == " " && style == TerminalStyle() }
}

/// A VT100/xterm style screen model. It decodes the byte stream of a remote PTY into a grid of
/// styled cells, a scrollback buffer, and the terminal modes that affect how keys are sent.
struct TerminalEmulator: Sendable {
    static let scrollbackLimit = 2000

    private(set) var columns: Int
    private(set) var rows: Int
    private(set) var screen: [[TerminalCell]]
    private(set) var scrollback: [[TerminalCell]] = []
    /// Number of lines that ever moved into scrollback. Lets a view detect new lines after trimming.
    private(set) var scrolledLineCount = 0
    /// Increments whenever existing scrollback lines are discarded by the remote program.
    private(set) var scrollbackResets = 0
    private(set) var cursorRow = 0
    private(set) var cursorColumn = 0
    private(set) var cursorVisible = true
    private(set) var title = ""
    private(set) var applicationCursorKeys = false
    private(set) var bracketedPaste = false
    private(set) var usingAlternateScreen = false

    private var pen = TerminalStyle()
    private var wrapPending = false
    private var autowrap = true
    private var scrollTop = 0
    private var scrollBottom: Int
    private var savedCursor = SavedCursor()
    private var mainScreen: MainScreenState?
    private var pendingBytes: [UInt8] = []
    private var state = ParserState.ground
    private var parameters = ""
    private var oscText = ""
    private var replies: [String] = []

    private struct SavedCursor {
        var row = 0
        var column = 0
        var pen = TerminalStyle()
    }

    private struct MainScreenState: Sendable {
        var screen: [[TerminalCell]]
        var cursor: SavedCursor
        var scrollTop: Int
        var scrollBottom: Int
    }

    private enum ParserState: Sendable {
        case ground, escape, csi, osc, oscEscape, skipOne
    }

    init(columns: Int = 80, rows: Int = 24) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        screen = Array(repeating: Array(repeating: TerminalCell(), count: max(1, columns)), count: max(1, rows))
        scrollBottom = max(1, rows) - 1
    }

    // MARK: - Public interface

    mutating func feed(_ bytes: [UInt8]) {
        let all = pendingBytes + bytes
        let split = Self.incompleteSuffixStart(all)
        pendingBytes = Array(all[split...])
        for scalar in String(decoding: all[..<split], as: UTF8.self).unicodeScalars { handle(scalar) }
    }

    mutating func feed(_ text: String) { feed(Array(text.utf8)) }

    /// Replies the remote program asked for (cursor position reports, device attributes).
    mutating func takeReplies() -> [String] {
        defer { replies.removeAll() }
        return replies
    }

    mutating func resize(columns newColumns: Int, rows newRows: Int) {
        let newColumns = max(1, newColumns), newRows = max(1, newRows)
        guard newColumns != columns || newRows != rows else { return }
        let current = Self.fit(screen, cursor: cursorRow, columns: newColumns, rows: newRows)
        screen = current.lines
        cursorRow = current.cursor
        if !usingAlternateScreen { for line in current.pushed { pushScrollback(line) } }
        if var saved = mainScreen {
            let hidden = Self.fit(saved.screen, cursor: saved.cursor.row, columns: newColumns, rows: newRows)
            saved.screen = hidden.lines
            saved.cursor.row = hidden.cursor
            saved.scrollTop = 0
            saved.scrollBottom = newRows - 1
            mainScreen = saved
            for line in hidden.pushed { pushScrollback(line) }
        }
        columns = newColumns
        rows = newRows
        cursorRow = min(max(0, cursorRow), newRows - 1)
        cursorColumn = min(cursorColumn, newColumns - 1)
        wrapPending = false
        scrollTop = 0
        scrollBottom = newRows - 1
    }

    /// Crops or pads a screen to a new size. Lines above the cursor that no longer fit are returned
    /// so the caller can keep them as history.
    private static func fit(_ lines: [[TerminalCell]], cursor: Int, columns: Int, rows: Int)
        -> (lines: [[TerminalCell]], cursor: Int, pushed: [[TerminalCell]]) {
        var result = lines.map { line -> [TerminalCell] in
            if line.count > columns { return Array(line.prefix(columns)) }
            return line + Array(repeating: TerminalCell(), count: columns - line.count)
        }
        var pushed: [[TerminalCell]] = []
        var cursorRow = cursor
        if result.count > rows {
            let excess = result.count - rows
            let fromTop = min(excess, max(0, cursorRow - (rows - 1)))
            pushed = Array(result.prefix(fromTop))
            result.removeFirst(fromTop)
            result.removeLast(excess - fromTop)
            cursorRow -= fromTop
        } else if result.count < rows {
            result += Array(repeating: Array(repeating: TerminalCell(), count: columns), count: rows - result.count)
        }
        return (result, cursorRow, pushed)
    }

    /// Everything a user can scroll through, oldest line first.
    var transcript: [[TerminalCell]] { usingAlternateScreen ? screen : scrollback + screen }

    /// The transcript as text with trailing blanks removed from every line.
    func plainText() -> String {
        var lines = transcript.map { line -> String in
            var text = line.map(\.text).joined()
            while text.hasSuffix(" ") { text.removeLast() }
            return text
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    // MARK: - Byte stream

    private static func incompleteSuffixStart(_ bytes: [UInt8]) -> Int {
        var index = bytes.count - 1
        var continuation = 0
        while index >= 0, continuation < 3, bytes[index] & 0xC0 == 0x80 {
            index -= 1
            continuation += 1
        }
        guard index >= 0 else { return bytes.count }
        let lead = bytes[index]
        let needed: Int = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
        return needed > continuation + 1 && lead >= 0xC0 ? index : bytes.count
    }

    private mutating func handle(_ scalar: Unicode.Scalar) {
        let value = scalar.value
        switch state {
        case .ground:
            if value == 0x1B { state = .escape }
            else if value < 0x20 || value == 0x7F { control(value) }
            else if !(0x80...0x9F).contains(value) { put(scalar) }
        case .escape:
            escape(scalar)
        case .csi:
            switch value {
            case 0x20...0x3F:
                parameters.unicodeScalars.append(scalar)
                if parameters.count > 64 { state = .ground }
            case 0x40...0x7E:
                state = .ground
                dispatchCSI(final: Character(scalar), parameters: parameters)
            case 0x1B: state = .escape
            case 0x18, 0x1A: state = .ground
            default: if value < 0x20 { control(value) }
            }
        case .osc:
            if value == 0x07 { finishOSC() }
            else if value == 0x1B { state = .oscEscape }
            else if oscText.count < 512 { oscText.unicodeScalars.append(scalar) }
        case .oscEscape:
            finishOSC()
        case .skipOne:
            state = .ground
        }
    }

    private mutating func escape(_ scalar: Unicode.Scalar) {
        state = .ground
        switch scalar {
        case "[": state = .csi; parameters = ""
        case "]": state = .osc; oscText = ""
        case "(", ")", "*", "+", "#", "%": state = .skipOne
        case "7": savedCursor = SavedCursor(row: cursorRow, column: cursorColumn, pen: pen)
        case "8": restoreCursor()
        case "D": lineFeed()
        case "E": cursorColumn = 0; lineFeed()
        case "M": reverseIndex()
        case "c": reset()
        case "\u{1B}": state = .escape
        default: break
        }
    }

    private mutating func finishOSC() {
        state = .ground
        let parts = oscText.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2, parts[0] == "0" || parts[0] == "2" {
            title = String(parts[1].unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
        }
    }

    private mutating func reset() {
        let keptScrollback = scrollback
        let keptCount = scrolledLineCount
        self = TerminalEmulator(columns: columns, rows: rows)
        scrollback = keptScrollback
        scrolledLineCount = keptCount
    }

    // MARK: - Printing and control characters

    private mutating func control(_ value: UInt32) {
        switch value {
        case 0x08:
            cursorColumn = max(0, cursorColumn - 1)
            wrapPending = false
        case 0x09:
            cursorColumn = min(columns - 1, (cursorColumn / 8 + 1) * 8)
            wrapPending = false
        case 0x0A, 0x0B, 0x0C: lineFeed()
        case 0x0D:
            cursorColumn = 0
            wrapPending = false
        default: break
        }
    }

    private mutating func put(_ scalar: Unicode.Scalar) {
        let width = Self.width(of: scalar)
        if width == 0 {
            appendToPreviousCell(scalar)
            return
        }
        if wrapPending && autowrap {
            cursorColumn = 0
            lineFeed()
        }
        if width == 2 && cursorColumn == columns - 1 {
            if autowrap {
                screen[cursorRow][cursorColumn] = blank()
                cursorColumn = 0
                lineFeed()
            } else { return }
        }
        clearWideRemnants(row: cursorRow, column: cursorColumn)
        if width == 2 { clearWideRemnants(row: cursorRow, column: cursorColumn + 1) }
        screen[cursorRow][cursorColumn] = TerminalCell(text: String(Character(scalar)), style: pen)
        if width == 2 { screen[cursorRow][cursorColumn + 1] = TerminalCell(text: "", style: pen) }
        let next = cursorColumn + width
        if next >= columns {
            cursorColumn = columns - 1
            wrapPending = autowrap
        } else {
            cursorColumn = next
            wrapPending = false
        }
    }

    private mutating func appendToPreviousCell(_ scalar: Unicode.Scalar) {
        var column = wrapPending ? cursorColumn : cursorColumn - 1
        if column >= 0, screen[cursorRow][column].text.isEmpty { column -= 1 }
        guard column >= 0 else { return }
        screen[cursorRow][column].text.unicodeScalars.append(scalar)
    }

    private mutating func clearWideRemnants(row: Int, column: Int) {
        guard column < columns else { return }
        if screen[row][column].text.isEmpty, column > 0 { screen[row][column - 1] = blank() }
        if column + 1 < columns, screen[row][column + 1].text.isEmpty { screen[row][column + 1] = blank() }
    }

    static func width(of scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return value == 0x00AD ? 1 : 0
        default: break
        }
        if (0xFE00...0xFE0F).contains(value) { return 0 }
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F680...0x1F6FF, 0x1F900...0x1F9FF, 0x1FA70...0x1FAFF,
             0x20000...0x3FFFD:
            return 2
        default: return 1
        }
    }

    // MARK: - Cursor and scrolling

    private func blank() -> TerminalCell {
        var style = TerminalStyle()
        style.background = pen.background
        return TerminalCell(text: " ", style: style)
    }

    private func blankLine() -> [TerminalCell] { Array(repeating: blank(), count: columns) }

    private mutating func lineFeed() {
        wrapPending = false
        if cursorRow == scrollBottom { scrollUp(1) }
        else if cursorRow < rows - 1 { cursorRow += 1 }
    }

    private mutating func reverseIndex() {
        wrapPending = false
        if cursorRow == scrollTop { scrollDown(1) }
        else if cursorRow > 0 { cursorRow -= 1 }
    }

    private mutating func pushScrollback(_ line: [TerminalCell]) {
        scrollback.append(line)
        scrolledLineCount += 1
        if scrollback.count > Self.scrollbackLimit { scrollback.removeFirst(scrollback.count - Self.scrollbackLimit) }
    }

    private mutating func scrollUp(_ count: Int) {
        let amount = min(count, scrollBottom - scrollTop + 1)
        for _ in 0..<amount {
            let removed = screen.remove(at: scrollTop)
            if scrollTop == 0 && !usingAlternateScreen { pushScrollback(removed) }
            screen.insert(blankLine(), at: scrollBottom)
        }
    }

    private mutating func scrollDown(_ count: Int) {
        let amount = min(count, scrollBottom - scrollTop + 1)
        for _ in 0..<amount {
            screen.remove(at: scrollBottom)
            screen.insert(blankLine(), at: scrollTop)
        }
    }

    private mutating func restoreCursor() {
        cursorRow = min(savedCursor.row, rows - 1)
        cursorColumn = min(savedCursor.column, columns - 1)
        pen = savedCursor.pen
        wrapPending = false
    }

    private mutating func move(to row: Int, _ column: Int) {
        cursorRow = min(max(0, row), rows - 1)
        cursorColumn = min(max(0, column), columns - 1)
        wrapPending = false
    }

    // MARK: - CSI

    private mutating func dispatchCSI(final: Character, parameters raw: String) {
        let privateMarker = raw.first.flatMap { "?<>=".contains($0) ? $0 : nil }
        let body = privateMarker == nil ? raw : String(raw.dropFirst())
        let numbers = body.split(separator: ";", omittingEmptySubsequences: false).map { Int($0.filter(\.isNumber)) }
        func value(_ index: Int, default fallback: Int) -> Int {
            guard index < numbers.count, let number = numbers[index], number > 0 else { return fallback }
            return number
        }
        let count = value(0, default: 1)
        if privateMarker == "?" {
            switch final {
            case "h": for mode in numbers { setMode(mode ?? 0, enabled: true) }
            case "l": for mode in numbers { setMode(mode ?? 0, enabled: false) }
            default: break
            }
            return
        }
        guard privateMarker == nil else {
            if privateMarker == ">" && final == "c" { replies.append("\u{1B}[>0;0;0c") }
            return
        }
        switch final {
        case "A": move(to: max(cursorRow >= scrollTop ? scrollTop : 0, cursorRow - count), cursorColumn)
        case "B": move(to: min(cursorRow <= scrollBottom ? scrollBottom : rows - 1, cursorRow + count), cursorColumn)
        case "C", "a": move(to: cursorRow, cursorColumn + count)
        case "D": move(to: cursorRow, cursorColumn - count)
        case "E": move(to: min(rows - 1, cursorRow + count), 0)
        case "F": move(to: max(0, cursorRow - count), 0)
        case "G", "`": move(to: cursorRow, count - 1)
        case "H", "f": move(to: value(0, default: 1) - 1, value(1, default: 1) - 1)
        case "d": move(to: count - 1, cursorColumn)
        case "J": eraseDisplay(numbers.first.flatMap { $0 } ?? 0)
        case "K": eraseLine(numbers.first.flatMap { $0 } ?? 0)
        case "L": insertLines(count)
        case "M": deleteLines(count)
        case "@": insertCharacters(count)
        case "P": deleteCharacters(count)
        case "X": eraseCharacters(count)
        case "S": scrollUp(count)
        case "T": scrollDown(count)
        case "m": applySGR(numbers)
        case "r": setScrollRegion(top: value(0, default: 1), bottom: value(1, default: rows))
        case "s": savedCursor = SavedCursor(row: cursorRow, column: cursorColumn, pen: pen)
        case "u": restoreCursor()
        case "n":
            let request = numbers.first.flatMap { $0 } ?? 0
            if request == 5 { replies.append("\u{1B}[0n") }
            else if request == 6 { replies.append("\u{1B}[\(cursorRow + 1);\(cursorColumn + 1)R") }
        case "c":
            if (numbers.first.flatMap { $0 } ?? 0) == 0 { replies.append("\u{1B}[?1;2c") }
        default: break
        }
    }

    private mutating func setMode(_ mode: Int, enabled: Bool) {
        switch mode {
        case 1: applicationCursorKeys = enabled
        case 7: autowrap = enabled
        case 25: cursorVisible = enabled
        case 2004: bracketedPaste = enabled
        case 47, 1047, 1049: enabled ? enterAlternateScreen() : leaveAlternateScreen()
        default: break
        }
    }

    private mutating func enterAlternateScreen() {
        guard !usingAlternateScreen else { return }
        mainScreen = MainScreenState(screen: screen,
                                     cursor: SavedCursor(row: cursorRow, column: cursorColumn, pen: pen),
                                     scrollTop: scrollTop, scrollBottom: scrollBottom)
        usingAlternateScreen = true
        screen = Array(repeating: blankLine(), count: rows)
        scrollTop = 0
        scrollBottom = rows - 1
        move(to: 0, 0)
    }

    private mutating func leaveAlternateScreen() {
        guard usingAlternateScreen, let saved = mainScreen else { return }
        usingAlternateScreen = false
        screen = saved.screen
        scrollTop = saved.scrollTop
        scrollBottom = saved.scrollBottom
        mainScreen = nil
        cursorRow = min(saved.cursor.row, rows - 1)
        cursorColumn = min(saved.cursor.column, columns - 1)
        pen = saved.cursor.pen
        wrapPending = false
    }

    private mutating func setScrollRegion(top: Int, bottom: Int) {
        guard top < bottom, bottom <= rows else { return }
        scrollTop = top - 1
        scrollBottom = bottom - 1
        move(to: 0, 0)
    }

    private mutating func eraseDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseLine(0)
            for row in (cursorRow + 1)..<rows { screen[row] = blankLine() }
        case 1:
            eraseLine(1)
            for row in 0..<cursorRow { screen[row] = blankLine() }
        case 2:
            for row in 0..<rows { screen[row] = blankLine() }
        case 3:
            scrollback.removeAll()
            scrollbackResets += 1
        default: break
        }
    }

    private mutating func eraseLine(_ mode: Int) {
        let range: Range<Int>
        switch mode {
        case 0: range = cursorColumn..<columns
        case 1: range = 0..<(cursorColumn + 1)
        case 2: range = 0..<columns
        default: return
        }
        for column in range { screen[cursorRow][column] = blank() }
        if mode != 2 { fixWideEdges(row: cursorRow) }
    }

    private mutating func fixWideEdges(row: Int) {
        for column in 0..<columns where screen[row][column].text.isEmpty {
            if column == 0 || screen[row][column - 1].isBlank { screen[row][column] = blank() }
        }
    }

    private mutating func insertLines(_ count: Int) {
        guard (scrollTop...scrollBottom).contains(cursorRow) else { return }
        for _ in 0..<min(count, scrollBottom - cursorRow + 1) {
            screen.remove(at: scrollBottom)
            screen.insert(blankLine(), at: cursorRow)
        }
        cursorColumn = 0
        wrapPending = false
    }

    private mutating func deleteLines(_ count: Int) {
        guard (scrollTop...scrollBottom).contains(cursorRow) else { return }
        for _ in 0..<min(count, scrollBottom - cursorRow + 1) {
            screen.remove(at: cursorRow)
            screen.insert(blankLine(), at: scrollBottom)
        }
        cursorColumn = 0
        wrapPending = false
    }

    private mutating func insertCharacters(_ count: Int) {
        let amount = min(count, columns - cursorColumn)
        screen[cursorRow].removeLast(amount)
        screen[cursorRow].insert(contentsOf: Array(repeating: blank(), count: amount), at: cursorColumn)
        wrapPending = false
    }

    private mutating func deleteCharacters(_ count: Int) {
        let amount = min(count, columns - cursorColumn)
        screen[cursorRow].removeSubrange(cursorColumn..<(cursorColumn + amount))
        screen[cursorRow].append(contentsOf: Array(repeating: blank(), count: amount))
        wrapPending = false
    }

    private mutating func eraseCharacters(_ count: Int) {
        for column in cursorColumn..<min(columns, cursorColumn + count) { screen[cursorRow][column] = blank() }
    }

    // MARK: - Graphic rendition

    private mutating func applySGR(_ numbers: [Int?]) {
        let codes = numbers.isEmpty ? [0] : numbers.map { $0 ?? 0 }
        var index = 0
        func extendedColor() -> TerminalStyle.Color? {
            guard index + 1 < codes.count else { index = codes.count; return nil }
            let mode = codes[index + 1]
            if mode == 5, index + 2 < codes.count {
                defer { index += 2 }
                return .indexed(UInt8(clamping: codes[index + 2]))
            }
            if mode == 2, index + 4 < codes.count {
                defer { index += 4 }
                return .rgb(UInt8(clamping: codes[index + 2]), UInt8(clamping: codes[index + 3]),
                            UInt8(clamping: codes[index + 4]))
            }
            index = codes.count
            return nil
        }
        while index < codes.count {
            let code = codes[index]
            switch code {
            case 0: pen = TerminalStyle()
            case 1: pen.bold = true
            case 2: pen.dim = true
            case 3: pen.italic = true
            case 4: pen.underline = true
            case 7: pen.inverse = true
            case 9: pen.strikethrough = true
            case 22: pen.bold = false; pen.dim = false
            case 23: pen.italic = false
            case 24: pen.underline = false
            case 27: pen.inverse = false
            case 29: pen.strikethrough = false
            case 30...37: pen.foreground = .indexed(UInt8(code - 30))
            case 38: if let color = extendedColor() { pen.foreground = color }
            case 39: pen.foreground = nil
            case 40...47: pen.background = .indexed(UInt8(code - 40))
            case 48: if let color = extendedColor() { pen.background = color }
            case 49: pen.background = nil
            case 90...97: pen.foreground = .indexed(UInt8(code - 90 + 8))
            case 100...107: pen.background = .indexed(UInt8(code - 100 + 8))
            default: break
            }
            index += 1
        }
    }
}
