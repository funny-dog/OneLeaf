import Foundation

public enum LeafItemKind: String, Codable, CaseIterable, Sendable {
    case note
    case sketch
    case image
    case file

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "note": self = .note
        case "sketch": self = .sketch
        case "image": self = .image
        case "file", "folder": self = .file
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported LeafItemKind: \(raw)")
            )
        }
    }
}

public enum FileAvailabilityStatus: Equatable, Sendable {
    case available(URL)
    case missing(originalPath: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var resolvedURL: URL? {
        if case .available(let url) = self { return url }
        return nil
    }
}

public struct NoteEditorState: Codable, Equatable, Sendable {
    public var cursorLocation: Int
    public var selectionLength: Int

    public init(cursorLocation: Int = 0, selectionLength: Int = 0) {
        self.cursorLocation = max(0, cursorLocation)
        self.selectionLength = max(0, selectionLength)
    }
}

public struct LeafItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: LeafItemKind
    public var customTitle: String?
    public var autoTitle: String
    public var summary: String
    public var createdAt: Date
    public var updatedAt: Date

    /// Relative path inside OneLeaf's managed storage root (for notes, sketches, images, files).
    public var managedRelativePath: String?
    /// Original filename (e.g., "report.pdf", "screenshot.png").
    public var originalFilename: String?
    /// Cached file size in bytes (optional metadata).
    public var fileSizeBytes: Int64?

    // Note editing state
    public var noteState: NoteEditorState?

    // Image / sketch dimensions metadata
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(
        id: UUID = UUID(),
        kind: LeafItemKind,
        customTitle: String? = nil,
        autoTitle: String = "",
        summary: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        managedRelativePath: String? = nil,
        originalFilename: String? = nil,
        fileSizeBytes: Int64? = nil,
        noteState: NoteEditorState? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.customTitle = customTitle
        self.autoTitle = autoTitle
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.managedRelativePath = managedRelativePath
        self.originalFilename = originalFilename
        self.fileSizeBytes = fileSizeBytes
        self.noteState = noteState
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var displayTitle: String {
        if let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        if !autoTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return autoTitle
        }
        if let filename = originalFilename, !filename.isEmpty {
            return filename
        }
        return ""
    }
}
