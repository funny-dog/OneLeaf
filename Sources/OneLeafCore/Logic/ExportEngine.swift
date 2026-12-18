import Foundation

public enum ExportError: Error, LocalizedError {
    case itemSourceMissing(String)
    case sketchRenderFailed

    public var errorDescription: String? {
        switch self {
        case .itemSourceMissing(let name): return "Source file unavailable: \(name)"
        case .sketchRenderFailed: return "Failed to render sketch as PNG."
        }
    }
}

public struct ExportItemFailure: Error, Sendable {
    public let itemId: UUID
    public let itemTitle: String
    public let reason: String

    public init(itemId: UUID, itemTitle: String, reason: String) {
        self.itemId = itemId
        self.itemTitle = itemTitle
        self.reason = reason
    }
}

public enum ExportEngine {
    /// Produces a safe macOS filename (removes path separators, colons, control chars, leading dots).
    public static func sanitizeFilename(_ raw: String, fallback: String = "Untitled") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        let forbidden = CharacterSet(charactersIn: "/:\\\0\n\r\t")
        let replaced = trimmed.components(separatedBy: forbidden).joined(separator: "-")
        var collapsed = replaced.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while collapsed.hasPrefix(".") {
            collapsed.removeFirst()
        }
        collapsed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)

        if collapsed.isEmpty {
            return fallback
        }
        if collapsed.count > 120 {
            collapsed = String(collapsed.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return collapsed.isEmpty ? fallback : collapsed
    }

    /// Generates a non-conflicting destination URL inside `directory`.
    /// Never overwrites existing files/folders: uses `Name (2).ext`, `Name (3).ext`, etc.
    public static func uniqueDestinationURL(
        in directory: URL,
        baseName: String,
        fileExtension: String? = nil
    ) -> URL {
        let fm = FileManager.default
        let safeBase = sanitizeFilename(baseName)
        let ext = fileExtension?.trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        func candidateURL(index: Int) -> URL {
            let suffix = index == 1 ? "" : " (\(index))"
            let filename: String
            if let ext = ext, !ext.isEmpty {
                filename = "\(safeBase)\(suffix).\(ext)"
            } else {
                filename = "\(safeBase)\(suffix)"
            }
            return directory.appendingPathComponent(filename)
        }

        var index = 1
        while true {
            let url = candidateURL(index: index)
            if !fm.fileExists(atPath: url.path) {
                return url
            }
            index += 1
        }
    }

    public static func preferredExportFilename(
        for item: LeafItem,
        repository: LeafRepository
    ) -> (baseName: String, fileExtension: String?) {
        switch item.kind {
        case .note:
            let text = repository.readNoteText(for: item.id)
            let ext = MarkdownAssist.containsMarkdownSyntax(text) ? "md" : "txt"
            let title = item.displayTitle.isEmpty ? "Note" : item.displayTitle
            let stripped = stripExtension(title, matching: ["md", "markdown", "txt"])
            return (sanitizeFilename(stripped, fallback: "Note"), ext)

        case .sketch:
            let title = item.displayTitle.isEmpty ? "Sketch" : item.displayTitle
            let stripped = stripExtension(title, matching: ["png"])
            return (sanitizeFilename(stripped, fallback: "Sketch"), "png")

        case .image:
            let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ext = (item.managedRelativePath as NSString?)?.pathExtension
            let finalExt = (ext?.isEmpty == false) ? ext! : "png"
            let rawBase: String
            if let custom, !custom.isEmpty {
                rawBase = stripExtension(custom, matching: [finalExt])
            } else {
                let origName = item.originalFilename ?? item.displayTitle
                rawBase = (origName as NSString).deletingPathExtension
            }
            return (sanitizeFilename(rawBase, fallback: "Image"), finalExt)

        case .file:
            let origName = item.originalFilename ?? item.displayTitle
            let ext = (origName as NSString).pathExtension
            let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawBase: String
            if let custom, !custom.isEmpty {
                rawBase = ext.isEmpty ? custom : stripExtension(custom, matching: [ext])
            } else {
                rawBase = ext.isEmpty ? origName : (origName as NSString).deletingPathExtension
            }
            return (sanitizeFilename(rawBase, fallback: "File"), ext.isEmpty ? nil : ext)
        }
    }

    /// Materializes a single item into `directory` using copy semantics (used by drag-out to Finder).
    @discardableResult
    public static func exportItem(
        _ item: LeafItem,
        to directory: URL,
        repository: LeafRepository
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let nameSpec = preferredExportFilename(for: item, repository: repository)
        let destination = uniqueDestinationURL(
            in: directory,
            baseName: nameSpec.baseName,
            fileExtension: nameSpec.fileExtension
        )

        try materializeItem(item, toExactURL: destination, repository: repository)
        return destination
    }

    /// Writes an item directly to an exact destination URL.
    public static func materializeItem(
        _ item: LeafItem,
        toExactURL destination: URL,
        repository: LeafRepository
    ) throws {
        let fm = FileManager.default
        switch item.kind {
        case .note:
            switch repository.readNoteTextResult(for: item.id) {
            case .loaded(let text):
                try text.write(to: destination, atomically: true, encoding: .utf8)
            case .missing(let path), .unreadable(let path, _):
                throw ExportError.itemSourceMissing(path)
            }

        case .sketch:
            switch repository.loadSketchDocumentResult(for: item.id) {
            case .loaded(let doc):
                guard let pngData = SketchRenderer.renderPNGData(document: doc, scale: 2.0) else {
                    throw ExportError.sketchRenderFailed
                }
                try pngData.write(to: destination, options: [.atomic])
            case .missing(let path), .unreadable(let path, _):
                throw ExportError.itemSourceMissing(path)
            }

        case .image:
            guard let rel = item.managedRelativePath else {
                throw ExportError.itemSourceMissing(item.displayTitle)
            }
            let src = repository.layout.url(forRelativePath: rel)
            guard fm.fileExists(atPath: src.path) else {
                throw ExportError.itemSourceMissing(src.path)
            }
            try fm.copyItem(at: src, to: destination)

        case .file:
            let status = repository.fileStatus(for: item)
            guard let src = status.resolvedURL else {
                throw ExportError.itemSourceMissing(item.displayTitle)
            }
            try fm.copyItem(at: src, to: destination)
        }
    }

    private static func stripExtension(_ name: String, matching extensions: [String]) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty && extensions.contains(ext) {
            return (name as NSString).deletingPathExtension
        }
        return name
    }
}
