import Foundation
import SwiftSoup

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String, text: String)
    case quote([MarkdownBlock])
    case details(String, [MarkdownBlock])
    case tabs([MarkdownTab])
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case table(MarkdownTable)
    case rule
    case image(alt: String, url: String)
}

struct MarkdownTab: Equatable, Sendable {
    var title: String
    var blocks: [MarkdownBlock]
}

struct MarkdownListItem: Equatable, Sendable {
    var checked: Bool?
    var blocks: [MarkdownBlock]
}

struct MarkdownTable: Equatable, Sendable {
    enum Alignment: Equatable, Sendable { case leading, center, trailing }
    var header: [String]
    var alignments: [Alignment]
    var rows: [[String]]
}

/// A forgiving CommonMark and GitHub table parser for forum posts. It builds a block tree and leaves
/// inline formatting (emphasis, links, code spans) to the view layer.
enum MarkdownParser {
    static let maximumLength = 200_000
    static let maximumDepth = 6

    static func parse(_ source: String) -> [MarkdownBlock] {
        let normalized = String(source.prefix(maximumLength))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return parse(lines: normalized.components(separatedBy: "\n"), depth: 0)
    }

    // MARK: - Block structure

    private static func parse(lines: [String], depth: Int) -> [MarkdownBlock] {
        guard depth <= maximumDepth else { return [.paragraph(lines.joined(separator: "\n"))] }
        var blocks: [MarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let line = expandTabs(lines[index])
            if line.allSatisfy({ $0 == " " }) {
                index += 1
            } else if let fence = openingFence(line) {
                index = readFence(lines, from: index, fence: fence, into: &blocks)
            } else if let container = openingTabs(line) {
                index = readTabs(lines, from: index, length: container, depth: depth, into: &blocks)
            } else if let first = htmlDetailsStart(line) {
                index = readHTMLDetails(lines, from: index, first: first, depth: depth, into: &blocks)
            } else if let marker = container(line) {
                index = readContainer(lines, from: index, marker: marker, depth: depth, into: &blocks)
            } else if let heading = heading(line) {
                blocks.append(heading)
                index += 1
            } else if isRule(line) {
                blocks.append(.rule)
                index += 1
            } else if indentation(of: line) < 4, line.drop(while: { $0 == " " }).hasPrefix(">") {
                index = readQuote(lines, from: index, depth: depth, into: &blocks)
            } else if let table = readTable(lines, from: index) {
                blocks.append(.table(table.table))
                index = table.next
            } else if listMarker(line) != nil {
                index = readList(lines, from: index, depth: depth, into: &blocks)
            } else if indentation(of: line) >= 4 {
                index = readIndentedCode(lines, from: index, into: &blocks)
            } else {
                index = readParagraph(lines, from: index, into: &blocks)
            }
        }
        return blocks
    }

    private static func expandTabs(_ line: String) -> String {
        guard line.contains("\t") else { return line }
        var result = ""
        var column = 0
        var leading = true
        for character in line {
            if character == "\t" && leading {
                let width = 4 - column % 4
                result += String(repeating: " ", count: width)
                column += width
            } else {
                if character != " " { leading = false }
                result.append(character)
                column += 1
            }
        }
        return result
    }

    private static func indentation(of line: String) -> Int { line.prefix(while: { $0 == " " }).count }

    private struct Fence {
        let character: Character
        let length: Int
        let indent: Int
        let language: String
    }

    private static func openingFence(_ line: String) -> Fence? {
        let indent = indentation(of: line)
        guard indent < 4 else { return nil }
        let rest = line.dropFirst(indent)
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        let length = rest.prefix(while: { $0 == first }).count
        guard length >= 3 else { return nil }
        let info = rest.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if first == "`" && info.contains("`") { return nil }
        let language = info.split(whereSeparator: { $0 == " " || $0 == "{" }).first.map(String.init) ?? ""
        return Fence(character: first, length: length, indent: indent, language: language)
    }

    private static func readFence(_ lines: [String], from start: Int, fence: Fence, into blocks: inout [MarkdownBlock]) -> Int {
        var body: [String] = []
        var index = start + 1
        while index < lines.count {
            let line = lines[index]
            if closesFence(line, fence: fence) {
                index += 1
                break
            }
            body.append(String(line.dropFirst(min(fence.indent, indentation(of: line)))))
            index += 1
        }
        blocks.append(.code(language: fence.language, text: body.joined(separator: "\n")))
        return index
    }

    private static func closesFence(_ line: String, fence: Fence) -> Bool {
        let rest = line.dropFirst(min(indentation(of: line), 3))
        return indentation(of: line) < 4 && rest.prefix(while: { $0 == fence.character }).count >= fence.length
            && rest.drop(while: { $0 == fence.character }).allSatisfy({ $0 == " " })
    }

    private static func readIndentedCode(_ lines: [String], from start: Int, into blocks: inout [MarkdownBlock]) -> Int {
        var body: [String] = []
        var index = start
        while index < lines.count {
            let line = expandTabs(lines[index])
            if line.allSatisfy({ $0 == " " }) { body.append("") }
            else if indentation(of: line) >= 4 { body.append(String(line.dropFirst(4))) }
            else { break }
            index += 1
        }
        while body.last == "" { body.removeLast() }
        blocks.append(.code(language: "", text: body.joined(separator: "\n")))
        return index
    }

    // MARK: - NodeSeek tab containers

    private static func colonFence(_ line: String) -> (length: Int, info: String)? {
        guard indentation(of: line) < 4 else { return nil }
        let rest = line.drop(while: { $0 == " " })
        let length = rest.prefix(while: { $0 == ":" }).count
        guard length >= 3 else { return nil }
        return (length, rest.dropFirst(length).trimmingCharacters(in: .whitespaces))
    }

    private static func htmlDetailsStart(_ line: String) -> String? {
        guard indentation(of: line) < 4, line.dropFirst(indentation(of: line)).prefix(8).lowercased() == "<details",
              let opening = line.range(of: #"^ {0,3}<details(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        return String(line[opening.upperBound...])
    }

    private static func readHTMLDetails(_ lines: [String], from start: Int, first: String, depth: Int,
                                        into blocks: inout [MarkdownBlock]) -> Int {
        var body: [String] = []
        var index = start
        var code: Fence?
        var level = 1
        while index < lines.count {
            let line = index == start ? first : lines[index]
            index += 1
            if let active = code {
                if closesFence(line, fence: active) { code = nil }
            } else if let fence = openingFence(line) {
                code = fence
            } else {
                if htmlDetailsStart(line) != nil { level += 1 }
                if let end = line.range(of: #"</details>\s*$"#, options: [.regularExpression, .caseInsensitive]) {
                    level -= 1
                    if level == 0 {
                        body.append(String(line[..<end.lowerBound]))
                        break
                    }
                }
            }
            body.append(line)
        }
        var text = body.joined(separator: "\n").trimmingCharacters(in: .newlines)
        var title = "查看详情"
        if let opening = text.range(of: #"^\s*<summary(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]),
           let closing = text.range(of: "</summary>", options: .caseInsensitive, range: opening.upperBound..<text.endIndex) {
            let summary = text[opening.upperBound..<closing.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty { title = summary }
            text = String(text[closing.upperBound...])
        }
        blocks.append(.details(title, parse(lines: text.components(separatedBy: "\n"), depth: depth + 1)))
        return index
    }

    private struct Container {
        let length: Int
        let title: String
        let collapsible: Bool
        var inline: String?
    }

    private static let labels = [
        "detail": "查看详情", "details": "查看详情", "spoiler": "展开隐藏内容",
        "tip": "提示", "info": "信息", "note": "备注", "warning": "注意",
        "warn": "注意", "danger": "警告", "caution": "小心", "important": "重要",
        "success": "成功", "error": "错误"
    ]

    private static func container(_ line: String) -> Container? {
        guard let marker = colonFence(line) else { return nil }
        let name = marker.info.prefix { $0.isLetter }.lowercased()
        guard let label = labels[name] else { return nil }
        let rest = marker.info.dropFirst(name.count)
        guard rest.isEmpty || rest.first?.isWhitespace == true || rest.hasPrefix(":::") else { return nil }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        let compact = tail.hasSuffix(":::")
        let text = compact ? String(tail.dropLast(3)).trimmingCharacters(in: .whitespaces) : tail
        return Container(length: marker.length, title: compact || text.isEmpty ? label : text,
                         collapsible: ["detail", "details", "spoiler"].contains(name),
                         inline: compact && !text.isEmpty ? text : nil)
    }

    private static func readContainer(_ lines: [String], from start: Int, marker: Container,
                                      depth: Int, into blocks: inout [MarkdownBlock]) -> Int {
        var index = start + 1
        var content: [String] = []
        var lengths = [marker.length]
        var code: Fence?
        if let inline = marker.inline {
            content = [inline]
        } else {
            while index < lines.count {
                let line = lines[index]
                index += 1
                if let active = code {
                    if closesFence(line, fence: active) { code = nil }
                } else if let fence = openingFence(line) {
                    code = fence
                } else if let tabs = openingTabs(line) {
                    lengths.append(tabs)
                } else if let nested = container(line), nested.inline == nil {
                    lengths.append(nested.length)
                } else if let close = colonFence(line), close.info.isEmpty, close.length >= lengths.last! {
                    lengths.removeLast()
                    if lengths.isEmpty { break }
                }
                content.append(line)
            }
        }
        let children = parse(lines: content, depth: depth + 1)
        if !children.isEmpty {
            if marker.collapsible {
                blocks.append(.details(marker.title, children))
            } else {
                blocks.append(.quote([.paragraph("**" + marker.title + "**")] + children))
            }
        }
        return index
    }

    private static func openingTabs(_ line: String) -> Int? {
        guard let marker = colonFence(line), marker.length >= 4, marker.info == "tabs" else { return nil }
        return marker.length
    }

    private static func tabTitle(_ info: String) -> String? {
        guard info == "tab-item" || info.hasPrefix("tab-item ") || info.hasPrefix("tab-item\t") else { return nil }
        return info.dropFirst(8).trimmingCharacters(in: .whitespaces)
    }

    /// Match colon fences only outside code. Nested containers keep their own delimiters, then use
    /// the same bounded parser as the rest of a post. Incomplete exports retain all readable content.
    private static func readTabs(_ lines: [String], from start: Int, length: Int, depth: Int,
                                 into blocks: inout [MarkdownBlock]) -> Int {
        var tabs: [MarkdownTab] = []
        var title: String?
        var itemLength: Int?
        var content: [String] = []
        var nested: [Int] = []
        var code: Fence?
        var index = start + 1

        func flushTabs() {
            if !tabs.isEmpty { blocks.append(.tabs(tabs)); tabs.removeAll(keepingCapacity: true) }
        }
        func flushContent() {
            if let title {
                tabs.append(MarkdownTab(title: title, blocks: parse(lines: content, depth: depth + 1)))
            } else if content.contains(where: { !$0.allSatisfy({ $0 == " " }) }) {
                flushTabs()
                blocks += parse(lines: content, depth: depth + 1)
            }
            title = nil
            itemLength = nil
            content.removeAll(keepingCapacity: true)
        }

        while index < lines.count {
            let line = lines[index]
            if let active = code {
                content.append(line)
                if closesFence(line, fence: active) { code = nil }
            } else if let fence = openingFence(line) {
                code = fence
                content.append(line)
            } else if let marker = container(line), marker.inline == nil {
                nested.append(marker.length)
                content.append(line)
            } else if let inner = openingTabs(line) {
                nested.append(inner)
                content.append(line)
            } else if let marker = colonFence(line) {
                if let inner = nested.last {
                    content.append(line)
                    if marker.info.isEmpty, marker.length >= inner { nested.removeLast() }
                } else if marker.info.isEmpty, marker.length >= length {
                    flushContent()
                    flushTabs()
                    return index + 1
                } else if marker.length < length, let nextTitle = tabTitle(marker.info) {
                    flushContent()
                    title = nextTitle.isEmpty ? "选项 \(tabs.count + 1)" : nextTitle
                    itemLength = marker.length
                } else if marker.info.isEmpty, let itemLength, marker.length >= itemLength {
                    flushContent()
                } else {
                    content.append(line)
                }
            } else {
                content.append(line)
            }
            index += 1
        }
        flushContent()
        flushTabs()
        return index
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let indent = indentation(of: line)
        guard indent < 4 else { return nil }
        let rest = line.dropFirst(indent)
        let level = rest.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let afterMarks = rest.dropFirst(level)
        guard afterMarks.isEmpty || afterMarks.first == " " else { return nil }
        var text = afterMarks.trimmingCharacters(in: .whitespaces)
        if let closing = text.lastIndex(where: { $0 != "#" }), text.last == "#",
           text[closing] == " " {
            text = String(text[...closing]).trimmingCharacters(in: .whitespaces)
        } else if text.allSatisfy({ $0 == "#" }) {
            text = ""
        }
        return .heading(level: level, text: text)
    }

    private static func isRule(_ line: String) -> Bool {
        guard indentation(of: line) < 4 else { return false }
        let compact = line.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func readQuote(_ lines: [String], from start: Int, depth: Int, into blocks: inout [MarkdownBlock]) -> Int {
        var inner: [String] = []
        var index = start
        while index < lines.count {
            let line = expandTabs(lines[index])
            let trimmed = line.drop(while: { $0 == " " })
            if indentation(of: line) < 4, trimmed.hasPrefix(">") {
                var content = trimmed.dropFirst()
                if content.first == " " { content = content.dropFirst() }
                inner.append(String(content))
            } else if !line.allSatisfy({ $0 == " " }), !inner.isEmpty, !inner.last!.allSatisfy({ $0 == " " }),
                      startsBlock(line) == false {
                inner.append(line)
            } else { break }
            index += 1
        }
        blocks.append(.quote(parse(lines: inner, depth: depth + 1)))
        return index
    }

    // MARK: - Lists

    private struct Marker {
        let indent: Int
        let ordered: Bool
        let number: Int
        let symbol: Character
        let contentOffset: Int
        let text: String
    }

    private static func listMarker(_ source: String) -> Marker? {
        let line = expandTabs(source)
        let indent = indentation(of: line)
        guard indent < 4 else { return nil }
        let rest = line.dropFirst(indent)
        guard let first = rest.first else { return nil }
        var markerLength = 0
        var number = 0
        var ordered = false
        var symbol = first
        if "-+*".contains(first) {
            markerLength = 1
        } else if first.isASCII, first.isNumber {
            let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
            guard digits.count <= 9, let delimiter = rest.dropFirst(digits.count).first, delimiter == "." || delimiter == ")",
                  let value = Int(digits) else { return nil }
            ordered = true
            number = value
            symbol = delimiter
            markerLength = digits.count + 1
        } else { return nil }
        // Tabs after a marker advance to a tab stop, just like indentation before it.
        let column = indent + markerLength
        let afterMarker = expandTabs(String(repeating: " ", count: column) + String(rest.dropFirst(markerLength))).dropFirst(column)
        guard afterMarker.isEmpty || afterMarker.first == " " else { return nil }
        // A horizontal rule such as "* * *" or "- - -" is not a list.
        if !ordered, isRule(line) { return nil }
        let spaces = afterMarker.prefix(while: { $0 == " " }).count
        let padding = afterMarker.isEmpty || spaces > 4 ? 1 : max(1, spaces)
        let offset = indent + markerLength + padding
        let text = afterMarker.isEmpty ? "" : String(afterMarker.dropFirst(min(padding, spaces)))
        return Marker(indent: indent, ordered: ordered, number: number, symbol: symbol, contentOffset: offset, text: text)
    }

    private static func readList(_ lines: [String], from start: Int, depth: Int, into blocks: inout [MarkdownBlock]) -> Int {
        guard let first = listMarker(lines[start]) else { return start + 1 }
        var items: [MarkdownListItem] = []
        var index = start
        while index < lines.count, let marker = listMarker(lines[index]),
              marker.ordered == first.ordered, marker.symbol == first.symbol, marker.indent < first.contentOffset {
            var content = [marker.text]
            index += 1
            var sawBlank = false
            while index < lines.count {
                let line = expandTabs(lines[index])
                if line.allSatisfy({ $0 == " " }) {
                    sawBlank = true
                    content.append("")
                    index += 1
                    continue
                }
                if indentation(of: line) >= marker.contentOffset {
                    content.append(String(line.dropFirst(marker.contentOffset)))
                    sawBlank = false
                    index += 1
                } else if !sawBlank, !startsBlock(line), listMarker(line) == nil {
                    content.append(line.trimmingCharacters(in: .whitespaces))
                    index += 1
                } else { break }
            }
            while content.last?.allSatisfy({ $0 == " " }) == true { content.removeLast() }
            items.append(makeItem(content, depth: depth))
            // Skip blank lines between items of the same list.
            var lookahead = index
            while lookahead < lines.count, lines[lookahead].allSatisfy({ $0 == " " }) { lookahead += 1 }
            if lookahead < lines.count, let next = listMarker(lines[lookahead]), next.ordered == first.ordered,
               next.symbol == first.symbol, next.indent < first.contentOffset { index = lookahead }
        }
        blocks.append(.list(ordered: first.ordered, start: first.ordered ? first.number : 1, items: items))
        return index
    }

    private static func makeItem(_ content: [String], depth: Int) -> MarkdownListItem {
        var lines = content
        var checked: Bool?
        if let head = lines.first, head.hasPrefix("[ ]") || head.hasPrefix("[x]") || head.hasPrefix("[X]") {
            let rest = head.dropFirst(3)
            if rest.isEmpty || rest.first == " " || rest.first == "\t" {
                checked = !head.hasPrefix("[ ]")
                lines[0] = String(rest.drop(while: { $0 == " " || $0 == "\t" }))
            }
        }
        return MarkdownListItem(checked: checked, blocks: parse(lines: lines, depth: depth + 1))
    }

    // MARK: - Tables

    private static func readTable(_ lines: [String], from start: Int) -> (table: MarkdownTable, next: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|"), indentation(of: lines[start]) < 4 else { return nil }
        let header = cells(of: lines[start])
        let delimiter = cells(of: lines[start + 1])
        guard header.count == delimiter.count, !header.isEmpty, delimiter.allSatisfy(isDelimiterCell) else { return nil }
        let alignments = delimiter.map { cell -> MarkdownTable.Alignment in
            let leading = cell.hasPrefix(":"), trailing = cell.hasSuffix(":")
            return leading && trailing ? .center : trailing ? .trailing : .leading
        }
        var rows: [[String]] = []
        var index = start + 2
        while index < lines.count, !lines[index].allSatisfy({ $0 == " " }), !startsBlock(lines[index]),
              lines[index].contains("|") {
            var row = cells(of: lines[index])
            if row.count > header.count { row = Array(row.prefix(header.count)) }
            while row.count < header.count { row.append("") }
            rows.append(row)
            index += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), index)
    }

    private static func isDelimiterCell(_ cell: String) -> Bool {
        let core = cell.drop(while: { $0 == ":" }).reversed().drop(while: { $0 == ":" })
        return !core.isEmpty && core.allSatisfy { $0 == "-" } && cell.filter({ $0 == ":" }).count <= 2
    }

    /// Splits a table row on pipes that are not escaped and not inside a code span.
    static func cells(of line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var escaped = false
        let row = line.trimmingCharacters(in: .whitespaces)
        let code = MarkdownCodeSpans.ranges(in: row)
        var codeIndex = 0
        for index in row.indices {
            let character = row[index]
            while codeIndex < code.count, index >= code[codeIndex].upperBound { codeIndex += 1 }
            let inCode = codeIndex < code.count && code[codeIndex].contains(index)
            if escaped {
                if character != "|" { current.append("\\") }
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" && !inCode {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        var trimmed = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("|"), trimmed.first == "" { trimmed.removeFirst() }
        if line.trimmingCharacters(in: .whitespaces).hasSuffix("|"), !line.hasSuffix("\\|"), trimmed.last == "" { trimmed.removeLast() }
        return trimmed
    }

    // MARK: - Paragraphs

    private static func startsBlock(_ line: String) -> Bool {
        if openingFence(line) != nil || openingTabs(line) != nil || container(line) != nil || htmlDetailsStart(line) != nil || heading(line) != nil || isRule(line) { return true }
        if indentation(of: line) < 4, line.drop(while: { $0 == " " }).hasPrefix(">") { return true }
        return false
    }

    private static func readParagraph(_ lines: [String], from start: Int, into blocks: inout [MarkdownBlock]) -> Int {
        var text: [String] = []
        var index = start
        while index < lines.count {
            let line = lines[index]
            if line.allSatisfy({ $0 == " " }) { break }
            if index > start {
                if startsBlock(line) { break }
                if let marker = listMarker(line), !marker.text.isEmpty, !marker.ordered || marker.number == 1 { break }
                if readTable(lines, from: index) != nil { break }
            }
            text.append(line.trimmingCharacters(in: .whitespaces))
            index += 1
        }
        var pending: [String] = []
        func flush() {
            let value = pending.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !value.isEmpty { blocks.append(.paragraph(value)) }
            pending = []
        }
        // Code spans and HTML code can cross soft line breaks. Expand the whole paragraph.
        for part in InlineContent.expand(text.joined(separator: "\n")) {
            if case .paragraph(let content) = part { pending.append(content) }
            else { flush(); blocks.append(part) }
        }
        flush()
        return max(index, start + 1)
    }

    static func standaloneImage(_ line: String) -> MarkdownBlock? {
        guard line.hasPrefix("!["), line.hasSuffix(")"), let separator = line.range(of: "](") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<separator.lowerBound])
        let destination = String(line[separator.upperBound..<line.index(before: line.endIndex)]).trimmingCharacters(in: .whitespaces)
        let address: String
        if destination.hasPrefix("<"), let end = destination.firstIndex(of: ">") {
            address = String(destination[destination.index(after: destination.startIndex)..<end])
        } else {
            address = destination.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
        }
        guard !alt.contains("]"), !address.isEmpty, !address.contains(")") else { return nil }
        return .image(alt: InlineContent.decodeEntities(alt), url: InlineContent.decodeEntities(address))
    }
}

/// Match exact runs once, including spans with shorter backticks and soft line breaks.
enum MarkdownCodeSpans {
    static func ranges(in text: String) -> [Range<String.Index>] {
        var runs: [(range: Range<String.Index>, length: Int, escaped: Bool)] = []
        var index = text.startIndex
        var slashes = 0
        while index < text.endIndex {
            if text[index] == "\\" { slashes += 1; index = text.index(after: index); continue }
            if text[index] == "`" {
                let start = index
                while index < text.endIndex, text[index] == "`" { index = text.index(after: index) }
                runs.append((start..<index, text.distance(from: start, to: index), slashes % 2 == 1))
            } else { index = text.index(after: index) }
            slashes = 0
        }
        var next: [Int: Int] = [:]
        var closing = [Int?](repeating: nil, count: runs.count)
        for i in runs.indices.reversed() {
            closing[i] = next[runs[i].length]
            next[runs[i].length] = i
        }
        var result: [Range<String.Index>] = []
        var i = 0
        while i < runs.count {
            if !runs[i].escaped, let end = closing[i] {
                result.append(runs[i].range.lowerBound..<runs[end].range.upperBound)
                i = end + 1
            } else { i += 1 }
        }
        return result
    }
}

/// Only translate presentation tags. No script execution, remote document loads or CSS.
enum InlineContent {
    private static let tokens = try! NSRegularExpression(
        pattern: #"(?i)<video\b[^>]{0,2048}>[\s\S]*?</video>|<code\b[^>]{0,2048}>[\s\S]*?(?:</code>|$)|<a\b[^>]{0,2048}>[\s\S]*?</a>|!\[([^\]\n]*)\]\(([^)\n]+)\)|<[^<>]{1,2048}>"#)
    private static let entities = try! NSRegularExpression(pattern: #"&(?:#([0-9]{1,8})|#[xX]([0-9a-fA-F]{1,8})|([a-zA-Z]{2,32}));"#)
    private static let tags = ["<strong>":"**","</strong>":"**","<b>":"**","</b>":"**",
                               "<i>":"*","</i>":"*","<em>":"*","</em>":"*","<del>":"~~","</del>":"~~",
                               "<s>":"~~","</s>":"~~","<br>":"\n","<br/>":"\n","<br />":"\n",
                               "<p>":"","</p>":"\n"]
    static func expand(_ line: String) -> [MarkdownBlock] { expand(line, images: true) }

    static func markdown(_ line: String) -> String {
        expand(line, images: false).compactMap { if case .paragraph(let text) = $0 { text } else { nil } }.joined()
    }

    static func literal(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if character.isASCII, character.isPunctuation || character.isSymbol { result.append("\\") }
            result.append(character)
        }
    }

    private static func expand(_ line: String, images: Bool) -> [MarkdownBlock] {
        guard line.contains("<") || line.contains("![") else { return [.paragraph(line)] }
        var parts = [MarkdownBlock]()
        var pending = ""
        var start = line.startIndex
        let protected = MarkdownCodeSpans.ranges(in: line)
        var protectedIndex = 0
        for match in tokens.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let span = Range(match.range, in: line) else { continue }
            while protectedIndex < protected.count, protected[protectedIndex].upperBound <= span.lowerBound { protectedIndex += 1 }
            if protectedIndex < protected.count, protected[protectedIndex].contains(span.lowerBound) { continue }
            var before = span.lowerBound
            var slashes = 0
            while before > line.startIndex {
                before = line.index(before: before)
                if line[before] != "\\" { break }
                slashes += 1
            }
            if slashes % 2 == 1 { continue }
            pending += line[start..<span.lowerBound]
            start = span.upperBound
            let raw = String(line[span])
            let tag = raw.lowercased()
            if tag.range(of: #"^<code(?:\s|>)"#, options: .regularExpression) != nil, let open = raw.firstIndex(of: ">") {
                let end = raw.range(of: "</code>", options: [.caseInsensitive, .backwards])?.lowerBound ?? raw.endIndex
                let body = decodeEntities(String(raw[raw.index(after: open)..<end]))
                let longest = body.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
                let fence = String(repeating: "`", count: longest + 1)
                pending += fence + " " + body + " " + fence
                continue
            }
            if let replacement = tags[tag] {
                pending += replacement
                continue
            }
            if tag.range(of: #"^<a\s"#, options: .regularExpression) != nil, let open = raw.firstIndex(of: ">"),
               let close = raw.range(of: "</a>", options: [.caseInsensitive, .backwards]) {
                if let href = attribute("href", String(raw[...open])), let url = ContentLinks.webURL(href) {
                    let target = url.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                    let label = markdown(String(raw[raw.index(after: open)..<close.lowerBound]))
                        .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                    pending += "[" + label + "](" + target + ")"
                } else { pending += literal(raw) }
                continue
            }
            if tag.range(of: #"^<video(?:\s|>)"#, options: .regularExpression) != nil,
               let doc = try? SwiftSoup.parseBodyFragment(raw) {
                let sources = ((try? doc.select("video[src], source[src]").array()) ?? [])
                    .compactMap { try? $0.attr("src") }.compactMap(ContentLinks.webURL)
                if let sticker = sources.compactMap(ForumSticker.asset).first { pending += sticker.token }
                else if let target = sources.first {
                    let address = target.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                    pending += "[视频](" + address + ")"
                } else { pending += "[无法显示的视频]" }
                continue
            }
            var image: MarkdownBlock?
            if raw.hasPrefix("![") { image = MarkdownParser.standaloneImage(raw) }
            else if tag.range(of: #"^<img\s"#, options: .regularExpression) != nil, let src = attribute("src", raw) {
                image = .image(alt: attribute("alt", raw) ?? "", url: src)
            }
            if case .image(let alt, let address) = image,
               let url = URL(string: address, relativeTo: ForumURL.home)?.absoluteURL, ImagePolicy.allows(url) {
                if let sticker = ForumSticker.asset(url) { pending += sticker.token }
                else if images {
                    if !pending.isEmpty { parts.append(.paragraph(pending)); pending = "" }
                    parts.append(.image(alt: alt, url: address))
                } else { pending += literal(raw) }
            } else if raw.hasPrefix("<") && !tag.hasPrefix("<https://") && !tag.hasPrefix("<http://") {
                pending += literal(raw)
            } else if raw.hasPrefix("![") { pending += literal(raw) }
            else { pending += raw }
        }
        pending += line[start...]
        if !pending.isEmpty { parts.append(.paragraph(pending)) }
        return parts
    }

    private static func attribute(_ key: String, _ tag: String) -> String? {
        let pattern = #"(?i)\s"# + key + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 1...3 {
            if let span = Range(match.range(at: group), in: tag) { return decodeEntities(String(tag[span])) }
        }
        return nil
    }

    static func decodeEntities(_ text: String) -> String {
        let named = ["amp":"&", "lt":"<", "gt":">", "quot":"\"", "apos":"'", "nbsp":"\u{00A0}"]
        var result = ""
        var start = text.startIndex
        for match in entities.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let span = Range(match.range, in: text) else { continue }
            result += text[start..<span.lowerBound]
            var decoded: String?
            for (group, radix) in [(1, 10), (2, 16)] {
                if let range = Range(match.range(at: group), in: text), let value = UInt32(text[range], radix: radix),
                   value != 0, let scalar = UnicodeScalar(value) { decoded = String(scalar) }
            }
            if let range = Range(match.range(at: 3), in: text) {
                decoded = named[String(text[range])] ?? (try? Entities.unescape(string: String(text[span]), strict: true))
            }
            result += decoded ?? String(text[span])
            start = span.upperBound
        }
        return result + text[start...]
    }
}
