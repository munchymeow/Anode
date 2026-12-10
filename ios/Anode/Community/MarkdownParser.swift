import Foundation

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String, text: String)
    case quote([MarkdownBlock])
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case table(MarkdownTable)
    case rule
    case image(alt: String, url: String)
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
        return parse(lines: normalized.components(separatedBy: "\n").map(expandTabs), depth: 0)
    }

    // MARK: - Block structure

    private static func parse(lines: [String], depth: Int) -> [MarkdownBlock] {
        guard depth <= maximumDepth else { return [.paragraph(lines.joined(separator: "\n"))] }
        var blocks: [MarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.allSatisfy({ $0 == " " }) {
                index += 1
            } else if let fence = openingFence(line) {
                index = readFence(lines, from: index, fence: fence, into: &blocks)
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
            let rest = line.dropFirst(min(indentation(of: line), 3))
            if indentation(of: line) < 4, rest.prefix(while: { $0 == fence.character }).count >= fence.length,
               rest.drop(while: { $0 == fence.character }).allSatisfy({ $0 == " " }) {
                index += 1
                break
            }
            body.append(String(line.dropFirst(min(fence.indent, indentation(of: line)))))
            index += 1
        }
        blocks.append(.code(language: fence.language, text: body.joined(separator: "\n")))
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
            let line = lines[index]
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

    private static func listMarker(_ line: String) -> Marker? {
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
        let afterMarker = rest.dropFirst(markerLength)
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
                let line = lines[index]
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
        if let head = lines.first {
            for (prefix, state) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where head.hasPrefix(prefix) {
                checked = state
                lines[0] = String(head.dropFirst(prefix.count))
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
        var inCode = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { current.append("\\") }
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "`" {
                inCode.toggle()
                current.append(character)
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
        if openingFence(line) != nil || heading(line) != nil || isRule(line) { return true }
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
            if !pending.isEmpty { blocks.append(.paragraph(pending.joined(separator: "\n"))) }
            pending = []
        }
        for line in text {
            if let image = standaloneImage(line) {
                flush()
                blocks.append(image)
            } else { pending.append(line) }
        }
        flush()
        return max(index, start + 1)
    }

    static func standaloneImage(_ line: String) -> MarkdownBlock? {
        guard line.hasPrefix("!["), line.hasSuffix(")"), let separator = line.range(of: "](") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<separator.lowerBound])
        let address = String(line[separator.upperBound..<line.index(before: line.endIndex)])
            .split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        guard !alt.contains("]"), !address.isEmpty, !address.contains(")") else { return nil }
        return .image(alt: alt, url: address)
    }
}
