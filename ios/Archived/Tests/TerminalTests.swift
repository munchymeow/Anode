import SwiftUI
import XCTest
@testable import Anode

final class TerminalTests: XCTestCase {
    private func terminal(columns: Int = 20, rows: Int = 5, _ input: String) -> TerminalEmulator {
        var emulator = TerminalEmulator(columns: columns, rows: rows)
        emulator.feed(input)
        return emulator
    }

    private func row(_ emulator: TerminalEmulator, _ index: Int) -> String {
        var text = emulator.screen[index].map(\.text).joined()
        while text.hasSuffix(" ") { text.removeLast() }
        return text
    }

    func testCarriageReturnLineFeedKeepsLines() {
        let emulator = terminal("hello\r\nworld")
        XCTAssertEqual(emulator.plainText(), "hello\nworld")
        XCTAssertEqual([emulator.cursorRow, emulator.cursorColumn], [1, 5])
    }

    func testCarriageReturnOverwritesAndBackspaceErases() {
        XCTAssertEqual(row(terminal("abc\rX"), 0), "Xbc")
        XCTAssertEqual(row(terminal("ab\u{8} \u{8}"), 0), "a")
    }

    func testColorsBoldAndReset() {
        let emulator = terminal("\u{1B}[1;31mred\u{1B}[0m ok\u{1B}[38;5;196mx\u{1B}[48;2;1;2;3my")
        XCTAssertEqual(emulator.screen[0][0].style.foreground, .indexed(1))
        XCTAssertTrue(emulator.screen[0][0].style.bold)
        XCTAssertEqual(emulator.screen[0][4].style, TerminalStyle())
        XCTAssertEqual(emulator.screen[0][6].style.foreground, .indexed(196))
        XCTAssertEqual(emulator.screen[0][7].style.background, .rgb(1, 2, 3))
        XCTAssertEqual(emulator.screen[0][7].style.foreground, .indexed(196))
        let bright = terminal("\u{1B}[91mz")
        XCTAssertEqual(bright.screen[0][0].style.foreground, .indexed(9))
    }

    func testEraseInLineAndDisplay() {
        XCTAssertEqual(row(terminal("hello\u{1B}[3D\u{1B}[K"), 0), "he")
        XCTAssertEqual(row(terminal("hello\r\u{1B}[2K"), 0), "")
        let cleared = terminal("a\r\nb\r\nc\u{1B}[2J")
        XCTAssertEqual(cleared.plainText(), "")
    }

    func testCursorPositioningAndMovement() {
        let emulator = terminal("\u{1B}[2;5Hx\u{1B}[1Ay\u{1B}[3Cz")
        XCTAssertEqual(row(emulator, 1), "    x")
        XCTAssertEqual(row(emulator, 0), "     y   z")
    }

    func testAutowrapAndScrollback() {
        let wrapped = terminal(columns: 5, rows: 3, "abcdefg")
        XCTAssertEqual([row(wrapped, 0), row(wrapped, 1)], ["abcde", "fg"])
        let scrolled = terminal(columns: 10, rows: 3, "1\r\n2\r\n3\r\n4\r\n5")
        XCTAssertEqual(scrolled.scrollback.map { $0.map(\.text).joined().trimmingCharacters(in: .whitespaces) }, ["1", "2"])
        XCTAssertEqual([row(scrolled, 0), row(scrolled, 1), row(scrolled, 2)], ["3", "4", "5"])
        XCTAssertEqual(scrolled.scrolledLineCount, 2)
        XCTAssertEqual(scrolled.plainText(), "1\n2\n3\n4\n5")
    }

    func testScrollRegionKeepsOutsideLines() {
        let emulator = terminal(columns: 10, rows: 5,
                                "top\u{1B}[5;1Hbottom\u{1B}[2;4r\u{1B}[2;1HA\r\nB\r\nC\r\nD")
        XCTAssertEqual(row(emulator, 0), "top")
        XCTAssertEqual(row(emulator, 4), "bottom")
        XCTAssertEqual([row(emulator, 1), row(emulator, 2), row(emulator, 3)], ["B", "C", "D"])
        XCTAssertTrue(emulator.scrollback.isEmpty)
    }

    func testAlternateScreenRestoresMainScreen() {
        var emulator = terminal("main")
        emulator.feed("\u{1B}[?1049hvim")
        XCTAssertTrue(emulator.usingAlternateScreen)
        XCTAssertEqual(row(emulator, 0), "vim")
        emulator.feed("\u{1B}[?1049l")
        XCTAssertFalse(emulator.usingAlternateScreen)
        XCTAssertEqual(row(emulator, 0), "main")
        XCTAssertEqual(emulator.cursorColumn, 4)
    }

    func testMultibyteCharactersSplitAcrossChunksAndWideCells() {
        var emulator = TerminalEmulator(columns: 10, rows: 2)
        let bytes = Array("你好".utf8)
        emulator.feed(Array(bytes[0..<2]))
        XCTAssertEqual(emulator.cursorColumn, 0)
        emulator.feed(Array(bytes[2...]))
        XCTAssertEqual(emulator.cursorColumn, 4)
        XCTAssertEqual(emulator.screen[0].prefix(4).map(\.text), ["你", "", "好", ""])
        XCTAssertEqual(emulator.plainText(), "你好")
        emulator.feed("\rx")
        XCTAssertEqual(emulator.screen[0].prefix(3).map(\.text), ["x", " ", "好"], "overwriting half a wide cell clears both halves")
    }

    func testCombiningMarksStayInOneCell() {
        let emulator = terminal("e\u{301}x")
        XCTAssertEqual(emulator.screen[0][0].text.unicodeScalars.count, 2)
        XCTAssertEqual(emulator.cursorColumn, 2)
    }

    func testRepliesAndModes() {
        var emulator = terminal("ab\u{1B}[6n\u{1B}[c\u{1B}[?1h\u{1B}[?2004h\u{1B}[?25l")
        XCTAssertEqual(emulator.takeReplies(), ["\u{1B}[1;3R", "\u{1B}[?1;2c"])
        XCTAssertTrue(emulator.takeReplies().isEmpty)
        XCTAssertTrue(emulator.applicationCursorKeys)
        XCTAssertTrue(emulator.bracketedPaste)
        XCTAssertFalse(emulator.cursorVisible)
        XCTAssertEqual(TerminalKey.up.sequence(applicationCursor: true), "\u{1B}OA")
        XCTAssertEqual(TerminalKey.up.sequence(applicationCursor: false), "\u{1B}[A")
    }

    func testTitleAndIgnoredSequences() {
        let emulator = terminal("\u{1B}]0;root@host: ~\u{7}\u{1B}(B\u{1B}[?1000hok\u{1B}]2;next\u{1B}\\")
        XCTAssertEqual(emulator.title, "next")
        XCTAssertEqual(row(emulator, 0), "ok")
    }

    func testInsertDeleteCharactersAndLines() {
        XCTAssertEqual(row(terminal("abcde\r\u{1B}[2P"), 0), "cde")
        XCTAssertEqual(row(terminal("abc\r\u{1B}[2@"), 0), "  abc")
        let lines = terminal(columns: 5, rows: 4, "1\r\n2\r\n3\u{1B}[2;1H\u{1B}[L")
        XCTAssertEqual([row(lines, 0), row(lines, 1), row(lines, 2), row(lines, 3)], ["1", "", "2", "3"])
        let deleted = terminal(columns: 5, rows: 4, "1\r\n2\r\n3\u{1B}[2;1H\u{1B}[M")
        XCTAssertEqual([row(deleted, 0), row(deleted, 1), row(deleted, 2)], ["1", "3", ""])
    }

    func testResizeKeepsCursorVisibleAndHistory() {
        var emulator = terminal(columns: 10, rows: 5, "1\r\n2\r\n3\r\n4\r\n5")
        emulator.resize(columns: 8, rows: 3)
        XCTAssertEqual(emulator.screen.count, 3)
        XCTAssertEqual([row(emulator, 0), row(emulator, 1), row(emulator, 2)], ["3", "4", "5"])
        XCTAssertEqual(emulator.cursorRow, 2)
        XCTAssertEqual(emulator.scrollback.count, 2)
        emulator.resize(columns: 12, rows: 6)
        XCTAssertEqual(emulator.screen.count, 6)
        XCTAssertTrue(emulator.screen.allSatisfy { $0.count == 12 })
        emulator.feed("\r\nz")
        XCTAssertEqual(row(emulator, 3), "z")
    }

    func testKeyEncodingAndControlCharacters() {
        XCTAssertEqual(TerminalControl.character(for: "c"), "\u{03}")
        XCTAssertEqual(TerminalControl.character(for: "D"), "\u{04}")
        XCTAssertEqual(TerminalControl.character(for: "["), "\u{1B}")
        XCTAssertEqual(TerminalControl.character(for: "?"), "\u{7F}")
        XCTAssertNil(TerminalControl.character(for: "ab"))
        XCTAssertEqual(TerminalKey.function(1).sequence(applicationCursor: false), "\u{1B}OP")
        XCTAssertEqual(TerminalKey.function(4).sequence(applicationCursor: false), "\u{1B}OS")
        XCTAssertEqual(TerminalKey.function(5).sequence(applicationCursor: false), "\u{1B}[15~")
        XCTAssertEqual(TerminalKey.function(10).sequence(applicationCursor: false), "\u{1B}[21~")
        XCTAssertEqual(TerminalKey.function(12).sequence(applicationCursor: false), "\u{1B}[24~")
        XCTAssertEqual(TerminalKey.pageDown.sequence(applicationCursor: false), "\u{1B}[6~")
    }

    @MainActor
    func testSessionSendsControlLatchPasteAndRepliesInOrder() {
        let session = TerminalSession()
        session.start(columns: 20, rows: 4)
        final class Sent: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [String] = []
            func add(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
            var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let sent = Sent()
        session.attach(output: { sent.add($0) }, resized: { _, _ in })
        session.controlLatched = true
        session.type("c")
        session.type("ls\n")
        session.receive(Array("\u{1B}[?2004h\u{1B}[6n".utf8))
        session.paste("a\nb")
        session.press(.left)
        XCTAssertEqual(sent.all, ["\u{03}", "ls\r", "\u{1B}[1;1R", "\u{1B}[200~a\rb\u{1B}[201~", "\u{1B}[D"])
        XCTAssertFalse(session.controlLatched)
    }

    func testRendererStylesRunsAndTrimsTrailingBlanks() {
        var emulator = TerminalEmulator(columns: 10, rows: 1)
        emulator.feed("\u{1B}[32mgo\u{1B}[0m  ")
        let plain = TerminalRenderer.attributed(emulator.screen[0], fontSize: 12)
        XCTAssertEqual(String(plain.characters), "go")
        XCTAssertEqual(plain.runs.count, 1)
        let withCursor = TerminalRenderer.attributed(emulator.screen[0], fontSize: 12, cursorColumn: 5)
        XCTAssertEqual(String(withCursor.characters), "go   " + " ")
    }
}

@MainActor
final class TerminalSnapshotTests: XCTestCase {
    func testRenderedGridMatchesMeasuredCellSize() async throws {
        let session = TerminalSession()
        session.start(columns: 40, rows: 8)
        session.attach(output: { _ in }, resized: { _, _ in })
        session.receive(Array((
            "\u{1B}[1;32muser@host\u{1B}[0m:\u{1B}[1;34m~/项目\u{1B}[0m$ ls --color\r\n" +
            "\u{1B}[34mdir\u{1B}[0m  \u{1B}[31mred\u{1B}[0m  \u{1B}[7minverse\u{1B}[0m  \u{1B}[4munder\u{1B}[0m\r\n" +
            "\u{1B}[38;5;208morange\u{1B}[0m \u{1B}[48;2;40;40;120m 背景 \u{1B}[0m  你好世界\r\n" +
            "┌──────┬──────┐\r\n│ cell │ cell │\r\n└──────┴──────┘\r\n$ "
        ).utf8))
        // Flush the throttled render.
        try await Task.sleep(for: .milliseconds(250))
        // ImageRenderer does not draw scroll views, so render the same rows in a plain stack.
        let view = VStack(alignment: .leading, spacing: 0) {
            ForEach(session.screenLines.indices, id: \.self) { TerminalRowView(line: session.screenLines[$0]) }
        }
        .padding(.horizontal, TerminalScreenView.inset)
        .frame(width: CGFloat(40) * TerminalScreenView.metrics.width + TerminalScreenView.inset * 2,
               height: CGFloat(8) * TerminalScreenView.metrics.height, alignment: .topLeading)
        .background(TerminalPalette.defaultBackground)
        XCTAssertTrue(String(session.screenLines[0].characters).hasPrefix("user@host"), "\(session.screenLines[0].characters)")
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = "terminal-grid"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(image.size.width, 100)
        XCTAssertEqual(session.screenLines.count, 8)
        XCTAssertTrue(String(session.screenLines[0].characters).hasPrefix("user@host:~/项目$ ls"))
    }
}
