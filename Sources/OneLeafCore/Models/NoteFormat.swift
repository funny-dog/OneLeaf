import Foundation
import CryptoKit

/// Paragraph-level text style matching Apple Notes semantics.
public enum NoteParagraphStyle: String, Codable, CaseIterable, Sendable {
    case title
    case heading
    case subheading
    case body

    public var defaultFontSize: Double {
        switch self {
        case .title: return 24
        case .heading: return 20
        case .subheading: return 17
        case .body: return 15
        }
    }

    public var isDefaultBold: Bool {
        switch self {
        case .title, .heading, .subheading: return true
        case .body: return false
        }
    }

    public var usesSemiboldWeight: Bool {
        switch self {
        case .heading, .subheading: return true
        case .title, .body: return false
        }
    }

    public var usesBoldWeight: Bool {
        self == .title
    }
}

/// Optional character-level overrides applied on top of the enclosing paragraph style.
public struct NoteCharacterAttributes: Codable, Equatable, Sendable {
    public static let minFontSize: Double = 10
    public static let maxFontSize: Double = 48

    /// Explicit font size in points (clamped to 10...48). `nil` inherits the paragraph default.
    public var fontSize: Double?
    /// Explicit bold override. `nil` inherits the paragraph default, `false` explicitly turns bold off inside headings.
    public var isBold: Bool?
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrikethrough: Bool

    public init(
        fontSize: Double? = nil,
        isBold: Bool? = nil,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false
    ) {
        self.fontSize = fontSize.map { Self.clampFontSize($0) }
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
    }

    public static func clampFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return NoteParagraphStyle.body.defaultFontSize }
        return min(maxFontSize, max(minFontSize, value.rounded()))
    }

    public var isEmpty: Bool {
        fontSize == nil && isBold == nil && !isItalic && !isUnderline && !isStrikethrough
    }

    public func normalized() -> NoteCharacterAttributes {
        NoteCharacterAttributes(
            fontSize: fontSize.map { Self.clampFontSize($0) },
            isBold: isBold,
            isItalic: isItalic,
            isUnderline: isUnderline,
            isStrikethrough: isStrikethrough
        )
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize
        case isBold
        case isItalic
        case isUnderline
        case isStrikethrough
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let rawSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) {
            guard rawSize.isFinite else {
                throw DecodingError.dataCorruptedError(
                    forKey: .fontSize,
                    in: c,
                    debugDescription: "Non-finite fontSize"
                )
            }
            self.fontSize = Self.clampFontSize(rawSize)
        } else {
            self.fontSize = nil
        }
        self.isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold)
        self.isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        self.isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        self.isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let fontSize {
            try c.encode(Self.clampFontSize(fontSize), forKey: .fontSize)
        }
        if let isBold {
            try c.encode(isBold, forKey: .isBold)
        }
        if isItalic {
            try c.encode(true, forKey: .isItalic)
        }
        if isUnderline {
            try c.encode(true, forKey: .isUnderline)
        }
        if isStrikethrough {
            try c.encode(true, forKey: .isStrikethrough)
        }
    }
}

public struct NoteParagraphStyleRun: Codable, Equatable, Sendable {
    public var location: Int
    public var length: Int
    public var style: NoteParagraphStyle

    public init(location: Int, length: Int, style: NoteParagraphStyle) {
        self.location = location
        self.length = length
        self.style = style
    }

    public var end: Int { location + length }
}

public struct NoteCharacterStyleRun: Codable, Equatable, Sendable {
    public var location: Int
    public var length: Int
    public var attributes: NoteCharacterAttributes

    public init(location: Int, length: Int, attributes: NoteCharacterAttributes) {
        self.location = location
        self.length = length
        self.attributes = attributes.normalized()
    }

    public var end: Int { location + length }
}

/// Sidecar formatting metadata paired with a UTF-8 plain text note file.
/// Verified against both UTF-16 length and SHA-256 hash so external edits never misalign styles.
public struct NoteFormatDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var textUTF16Length: Int
    public var textSHA256: String
    public var paragraphStyles: [NoteParagraphStyleRun]
    public var characterStyles: [NoteCharacterStyleRun]

    public init(
        schemaVersion: Int = NoteFormatDocument.currentSchemaVersion,
        textUTF16Length: Int,
        textSHA256: String,
        paragraphStyles: [NoteParagraphStyleRun] = [],
        characterStyles: [NoteCharacterStyleRun] = []
    ) {
        self.schemaVersion = schemaVersion
        self.textUTF16Length = textUTF16Length
        self.textSHA256 = textSHA256
        self.paragraphStyles = paragraphStyles
        self.characterStyles = characterStyles
    }

    /// Returns `true` when there are no non-default paragraph or character style runs.
    public var isEmpty: Bool {
        paragraphStyles.isEmpty && characterStyles.isEmpty
    }

    public static func sha256Hex(of text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Builds a normalized format document bound to `text`.
    /// Returns `nil` when there are no non-default styles to persist.
    public static func build(
        for text: String,
        paragraphStyles: [NoteParagraphStyleRun],
        characterStyles: [NoteCharacterStyleRun]
    ) -> NoteFormatDocument? {
        let length = (text as NSString).length
        let normParagraphs = normalizeParagraphRuns(paragraphStyles, maxLength: length)
        let normChars = normalizeCharacterRuns(characterStyles, maxLength: length)
        if normParagraphs.isEmpty && normChars.isEmpty {
            return nil
        }
        return NoteFormatDocument(
            schemaVersion: currentSchemaVersion,
            textUTF16Length: length,
            textSHA256: sha256Hex(of: text),
            paragraphStyles: normParagraphs,
            characterStyles: normChars
        )
    }

    /// Strictly validates schema version, text hash, UTF-16 length, and range bounds.
    /// Returns `false` if the metadata is corrupted, outdated, or does not match `text`.
    public func isValid(for text: String) -> Bool {
        guard schemaVersion == Self.currentSchemaVersion else { return false }
        let length = (text as NSString).length
        guard textUTF16Length == length else { return false }
        guard textSHA256 == Self.sha256Hex(of: text) else { return false }

        for run in paragraphStyles {
            guard run.location >= 0, run.length > 0, run.location + run.length <= length else {
                return false
            }
        }
        for run in characterStyles {
            guard run.location >= 0, run.length > 0, run.location + run.length <= length else {
                return false
            }
            if let size = run.attributes.fontSize,
               (!size.isFinite || size < NoteCharacterAttributes.minFontSize || size > NoteCharacterAttributes.maxFontSize) {
                return false
            }
        }
        return true
    }

    /// Compares two optional format documents after normalizing empty documents to `nil`.
    public static func semanticallyEqual(_ lhs: NoteFormatDocument?, _ rhs: NoteFormatDocument?) -> Bool {
        let normL = (lhs?.isEmpty == true) ? nil : lhs
        let normR = (rhs?.isEmpty == true) ? nil : rhs
        return normL == normR
    }

    public static func normalizeParagraphRuns(
        _ runs: [NoteParagraphStyleRun],
        maxLength: Int
    ) -> [NoteParagraphStyleRun] {
        guard maxLength > 0 else { return [] }
        let valid = runs
            .compactMap { run -> NoteParagraphStyleRun? in
                guard run.style != .body else { return nil }
                let start = max(0, min(run.location, maxLength))
                let end = max(start, min(run.location + run.length, maxLength))
                let len = end - start
                guard len > 0 else { return nil }
                return NoteParagraphStyleRun(location: start, length: len, style: run.style)
            }
            .sorted { lhs, rhs in
                if lhs.location != rhs.location { return lhs.location < rhs.location }
                return lhs.length < rhs.length
            }

        var merged: [NoteParagraphStyleRun] = []
        for run in valid {
            if let last = merged.last, last.end >= run.location {
                if last.style == run.style {
                    let newEnd = max(last.end, run.end)
                    merged[merged.count - 1] = NoteParagraphStyleRun(
                        location: last.location,
                        length: newEnd - last.location,
                        style: last.style
                    )
                } else {
                    // Trim overlap on previous run so runs stay strictly non-overlapping.
                    let trimmedLastLen = run.location - last.location
                    if trimmedLastLen > 0 {
                        merged[merged.count - 1] = NoteParagraphStyleRun(
                            location: last.location,
                            length: trimmedLastLen,
                            style: last.style
                        )
                    } else {
                        merged.removeLast()
                    }
                    merged.append(run)
                }
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    public static func normalizeCharacterRuns(
        _ runs: [NoteCharacterStyleRun],
        maxLength: Int
    ) -> [NoteCharacterStyleRun] {
        guard maxLength > 0 else { return [] }
        let valid = runs
            .compactMap { run -> NoteCharacterStyleRun? in
                let attrs = run.attributes.normalized()
                guard !attrs.isEmpty else { return nil }
                let start = max(0, min(run.location, maxLength))
                let end = max(start, min(run.location + run.length, maxLength))
                let len = end - start
                guard len > 0 else { return nil }
                return NoteCharacterStyleRun(location: start, length: len, attributes: attrs)
            }
            .sorted { lhs, rhs in
                if lhs.location != rhs.location { return lhs.location < rhs.location }
                return lhs.length < rhs.length
            }

        var merged: [NoteCharacterStyleRun] = []
        for run in valid {
            if let last = merged.last, last.end >= run.location {
                if last.attributes == run.attributes {
                    let newEnd = max(last.end, run.end)
                    merged[merged.count - 1] = NoteCharacterStyleRun(
                        location: last.location,
                        length: newEnd - last.location,
                        attributes: last.attributes
                    )
                } else {
                    let trimmedLastLen = run.location - last.location
                    if trimmedLastLen > 0 {
                        merged[merged.count - 1] = NoteCharacterStyleRun(
                            location: last.location,
                            length: trimmedLastLen,
                            attributes: last.attributes
                        )
                    } else {
                        merged.removeLast()
                    }
                    merged.append(run)
                }
            } else {
                merged.append(run)
            }
        }
        return merged
    }
}

/// Snapshot representing the active cursor/selection formatting state for the popover UI.
public struct NoteFormatState: Equatable, Sendable {
    public var paragraphStyle: NoteParagraphStyle
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrikethrough: Bool
    public var fontSize: Int
    public var activeListKind: NoteListKind?

    public init(
        paragraphStyle: NoteParagraphStyle = .body,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        fontSize: Int = 15,
        activeListKind: NoteListKind? = nil
    ) {
        self.paragraphStyle = paragraphStyle
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.fontSize = min(Int(NoteCharacterAttributes.maxFontSize), max(Int(NoteCharacterAttributes.minFontSize), fontSize))
        self.activeListKind = activeListKind
    }
}
