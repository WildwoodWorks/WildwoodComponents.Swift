// Splits an AI chat message into runs of text and pipe tables. Ported from
// @wildwood/core/src/ai/chatMarkdown.ts and .NET ChatMarkdownFormatter; the table rules are the
// same in every stack.
//
// A table is a header row containing a pipe, immediately followed by a delimiter row whose cells are
// only hyphens and optional colons (`---`, `:--`, `--:`, `:-:`) with the same column count, then body
// rows until a blank or pipe-less line. Lines inside a ``` fenced code block are never a table.

import Foundation

public enum ChatTableAlignment: Sendable, Equatable {
    /// The delimiter row names no alignment.
    case unspecified
    case left
    case center
    case right
}

public struct ChatTable: Sendable, Equatable {
    public var header: [String]
    /// One entry per column.
    public var alignments: [ChatTableAlignment]
    /// Body rows, each padded or cut to the header's column count.
    public var rows: [[String]]

    public init(header: [String], alignments: [ChatTableAlignment], rows: [[String]]) {
        self.header = header
        self.alignments = alignments
        self.rows = rows
    }
}

public enum ChatMarkdownBlock: Sendable, Equatable {
    case text(String)
    case table(ChatTable)
}

public enum ChatMarkdown {
    /// The message's text runs and tables, in order. Empty input gives no blocks.
    public static func blocks(in content: String) -> [ChatMarkdownBlock] {
        guard !content.isEmpty else { return [] }

        let lines = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [ChatMarkdownBlock] = []
        var pending: [String] = []
        var inFence = false
        var index = 0

        while index < lines.count {
            let line = lines[index]
            if isFence(line) {
                inFence.toggle()
            } else if !inFence, index + 1 < lines.count,
                      let head = tableHead(header: line, delimiter: lines[index + 1]) {
                // Blank lines right beside a table are only separation; the table is a block.
                while let last = pending.last, isBlank(last) { pending.removeLast() }
                if !pending.isEmpty { blocks.append(.text(pending.joined(separator: "\n"))) }
                pending = []

                var rows: [[String]] = []
                index += 2
                while index < lines.count, isBodyRow(lines[index]) {
                    let row = cells(of: lines[index])
                    rows.append(head.header.indices.map { $0 < row.count ? row[$0] : "" })
                    index += 1
                }
                blocks.append(.table(ChatTable(header: head.header, alignments: head.alignments, rows: rows)))
                if index < lines.count, isBlank(lines[index]) { index += 1 }
                continue
            }
            pending.append(line)
            index += 1
        }

        if !pending.isEmpty { blocks.append(.text(pending.joined(separator: "\n"))) }
        return blocks
    }

    private static func tableHead(
        header headerLine: String,
        delimiter delimiterLine: String
    ) -> (header: [String], alignments: [ChatTableAlignment])? {
        guard hasUnescapedPipe(headerLine), hasUnescapedPipe(delimiterLine) else { return nil }

        var alignments: [ChatTableAlignment] = []
        for cell in cells(of: delimiterLine) {
            guard let alignment = Self.alignment(ofDelimiter: cell) else { return nil }
            alignments.append(alignment)
        }
        let header = cells(of: headerLine)
        return header.count == alignments.count ? (header, alignments) : nil
    }

    private static func alignment(ofDelimiter cell: String) -> ChatTableAlignment? {
        var hyphens = Substring(cell)
        let left = hyphens.hasPrefix(":")
        if left { hyphens = hyphens.dropFirst() }
        let right = hyphens.hasSuffix(":")
        if right { hyphens = hyphens.dropLast() }
        guard !hyphens.isEmpty, hyphens.allSatisfy({ $0 == "-" }) else { return nil }
        switch (left, right) {
        case (true, true): return .center
        case (false, true): return .right
        case (true, false): return .left
        case (false, false): return .unspecified
        }
    }

    /// Trimmed cells. The outer pipes are optional and `\|` is a literal pipe inside a cell.
    private static func cells(of line: String) -> [String] {
        var text = Substring(line.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("|") { text = text.dropFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text = text.dropLast() }

        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in text {
            if escaped {
                // The backslash was held back: it is dropped only in front of a pipe.
                escaped = false
                if character == "|" {
                    current.append("|")
                    continue
                }
                current.append("\\")
            }
            if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func hasUnescapedPipe(_ line: String) -> Bool {
        var previous: Character?
        for character in line {
            if character == "|", previous != "\\" { return true }
            previous = character
        }
        return false
    }

    private static func isBodyRow(_ line: String) -> Bool {
        !isBlank(line) && !isFence(line) && hasUnescapedPipe(line)
    }

    private static func isFence(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
    }

    private static func isBlank(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
