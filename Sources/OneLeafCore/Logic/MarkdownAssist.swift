import Foundation

public struct MarkdownEditResult: Equatable, Sendable {
    public let replaceRange: NSRange
    public let replacementText: String
    public let newCursorLocation: Int

    public init(replaceRange: NSRange, replacementText: String, newCursorLocation: Int) {
        self.replaceRange = replaceRange
        self.replacementText = replacementText
        self.newCursorLocation = newCursorLocation
    }
}

public enum MarkdownAssist {
    /// Extracts a clean auto-title and short summary from plain/markdown text.
    public static func deriveNoteTitleAndSummary(from text: String) -> (title: String, summary: String) {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard let firstLine = lines.first else {
            return ("", "")
        }

        let cleanedFirst = stripMarkdownPrefix(firstLine)
        let title = truncate(cleanedFirst.isEmpty ? firstLine : cleanedFirst, limit: 28)

        if lines.count > 1 {
            let rest = lines.dropFirst().prefix(2).map { stripMarkdownPrefix($0) }.joined(separator: " ")
            return (title, truncate(rest, limit: 110))
        } else {
            return (title, "")
        }
    }

    public static func stripMarkdownPrefix(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        // Strip heading markers
        while s.hasPrefix("#") {
            s.removeFirst()
        }
        s = s.trimmingCharacters(in: .whitespaces)
        // Strip blockquote
        if s.hasPrefix("> ") {
            s = String(s.dropFirst(2))
        }
        // Strip task checkboxes
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "* [X] "] {
            if s.hasPrefix(prefix) {
                return String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        // Strip bullets
        for prefix in ["- ", "* ", "+ "] {
            if s.hasPrefix(prefix) {
                return String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        // Strip ordered list prefix e.g. "1. "
        if let dotRange = s.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
            return String(s[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    public static func containsMarkdownSyntax(_ text: String) -> Bool {
        let patterns = [
            #"(?m)^#{1,6}\s+"#,
            #"(?m)^[\-\*\+]\s+\[[ xX]\]\s+"#,
            #"(?m)^[\-\*\+]\s+"#,
            #"(?m)^\d+\.\s+"#,
            #"```"#,
            #"`[^`\n]+`"#,
            #"\*\*[^*\n]+\*\*"#
        ]
        for pattern in patterns {
            if text.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    /// Handles Return key inside bullet lists, numbered lists, and task checklists.
    /// Returns nil when normal newline insertion should proceed.
    public static func handleReturnKey(in text: String, cursorLocation: Int) -> MarkdownEditResult? {
        let nsText = text as NSString
        let safeCursor = max(0, min(cursorLocation, nsText.length))
        let lineRange = nsText.lineRange(for: NSRange(location: safeCursor, length: 0))
        let prefixLength = safeCursor - lineRange.location
        let lineUpToCursor = nsText.substring(with: NSRange(location: lineRange.location, length: prefixLength))

        // Extract leading indentation
        let indent = leadingWhitespace(of: lineUpToCursor)
        let afterIndent = String(lineUpToCursor.dropFirst(indent.count))

        // 1. Task checklist: "- [ ] " or "- [x] " or "* [ ] "
        if let match = firstRegexMatch(in: afterIndent, pattern: #"^([\-\*\+])\s+\[([ xX])\]\s+(.*)$"#) {
            let bullet = match[1]
            let content = match[3]
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                // Empty task item -> clear marker instead of continuing forever
                let replaceRange = NSRange(location: lineRange.location, length: prefixLength)
                return MarkdownEditResult(
                    replaceRange: replaceRange,
                    replacementText: "",
                    newCursorLocation: lineRange.location
                )
            } else {
                let insert = "\n\(indent)\(bullet) [ ] "
                return MarkdownEditResult(
                    replaceRange: NSRange(location: safeCursor, length: 0),
                    replacementText: insert,
                    newCursorLocation: safeCursor + (insert as NSString).length
                )
            }
        }

        // 2. Unordered list: "- ", "* ", "+ "
        if let match = firstRegexMatch(in: afterIndent, pattern: #"^([\-\*\+])\s+(.*)$"#) {
            let bullet = match[1]
            let content = match[2]
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                let replaceRange = NSRange(location: lineRange.location, length: prefixLength)
                return MarkdownEditResult(
                    replaceRange: replaceRange,
                    replacementText: "",
                    newCursorLocation: lineRange.location
                )
            } else {
                let insert = "\n\(indent)\(bullet) "
                return MarkdownEditResult(
                    replaceRange: NSRange(location: safeCursor, length: 0),
                    replacementText: insert,
                    newCursorLocation: safeCursor + (insert as NSString).length
                )
            }
        }

        // 3. Ordered list: "1. "
        if let match = firstRegexMatch(in: afterIndent, pattern: #"^(\d+)\.\s+(.*)$"#) {
            let number = Int(match[1]) ?? 1
            let content = match[2]
            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                let replaceRange = NSRange(location: lineRange.location, length: prefixLength)
                return MarkdownEditResult(
                    replaceRange: replaceRange,
                    replacementText: "",
                    newCursorLocation: lineRange.location
                )
            } else {
                let insert = "\n\(indent)\(number + 1). "
                return MarkdownEditResult(
                    replaceRange: NSRange(location: safeCursor, length: 0),
                    replacementText: insert,
                    newCursorLocation: safeCursor + (insert as NSString).length
                )
            }
        }

        return nil
    }

    /// Toggles a task checklist item on the line containing `cursorLocation`.
    /// `- [ ] foo` -> `- [x] foo`
    /// `- [x] foo` -> `- [ ] foo`
    /// `foo` -> `- [ ] foo`
    public static func toggleChecklistOnCurrentLine(in text: String, cursorLocation: Int) -> MarkdownEditResult {
        let nsText = text as NSString
        let safeCursor = max(0, min(cursorLocation, nsText.length))
        let rawLineRange = nsText.lineRange(for: NSRange(location: safeCursor, length: 0))
        var lineStr = nsText.substring(with: rawLineRange)
        let hasNewline = lineStr.hasSuffix("\n")
        if hasNewline { lineStr.removeLast() }

        let contentRange = NSRange(
            location: rawLineRange.location,
            length: rawLineRange.length - (hasNewline ? 1 : 0)
        )

        let indent = leadingWhitespace(of: lineStr)
        let body = String(lineStr.dropFirst(indent.count))

        let newLine: String
        let cursorDelta: Int

        if body.hasPrefix("- [ ] ") {
            newLine = indent + "- [x] " + body.dropFirst(6)
            cursorDelta = 0
        } else if body.hasPrefix("- [x] ") || body.hasPrefix("- [X] ") {
            newLine = indent + "- [ ] " + body.dropFirst(6)
            cursorDelta = 0
        } else if body.hasPrefix("- ") || body.hasPrefix("* ") {
            newLine = indent + "- [ ] " + body.dropFirst(2)
            cursorDelta = 4
        } else {
            newLine = indent + "- [ ] " + body
            cursorDelta = 6
        }

        let newCursor = max(rawLineRange.location, min(rawLineRange.location + (newLine as NSString).length, safeCursor + cursorDelta))
        return MarkdownEditResult(
            replaceRange: contentRange,
            replacementText: newLine,
            newCursorLocation: newCursor
        )
    }

    private static func leadingWhitespace(of string: String) -> String {
        var result = ""
        for ch in string {
            if ch == " " || ch == "\t" {
                result.append(ch)
            } else {
                break
            }
        }
        return result
    }

    private static func truncate(_ string: String, limit: Int) -> String {
        guard string.count > limit else { return string }
        let idx = string.index(string.startIndex, offsetBy: limit)
        return String(string[..<idx]) + "…"
    }

    private static func firstRegexMatch(in string: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = string as NSString
        guard let match = regex.firstMatch(in: string, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        var groups: [String] = []
        for i in 0..<match.numberOfRanges {
            let r = match.range(at: i)
            groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return groups
    }
}
