import Foundation
import CoreGraphics
import ImageIO

public enum LeafRepositoryError: Error, LocalizedError {
    case itemNotFound(UUID)
    case invalidItemKind
    case sourceFileUnavailable(String)
    case failedToEncodeData
    case contentCorruptedOrMissing(String)
    case fileTooLarge(limitBytes: Int64)

    public var errorDescription: String? {
        switch self {
        case .itemNotFound(let id): return "Item not found: \(id.uuidString)"
        case .invalidItemKind: return "Operation is not valid for this item kind."
        case .sourceFileUnavailable(let path): return "Source file is unavailable: \(path)"
        case .failedToEncodeData: return "Failed to encode data."
        case .contentCorruptedOrMissing(let detail): return "Content is missing or unreadable: \(detail)"
        case .fileTooLarge(let limit): return "文件过大（上限 \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file))）"
        }
    }
}

/// Explicitly distinguishes "successfully loaded & empty" from "missing" or "unreadable/corrupted".
public enum LeafContentLoadResult<T: Equatable & Sendable>: Equatable, Sendable {
    case loaded(T)
    case missing(path: String)
    case unreadable(path: String, reason: String)

    public var value: T? {
        if case .loaded(let v) = self { return v }
        return nil
    }

    public var isFailure: Bool {
        if case .loaded = self { return false }
        return true
    }
}

/// Paired plain-text body and optional validated sidecar formatting metadata.
public struct NoteLoadedContent: Equatable, Sendable {
    public let text: String
    public let format: NoteFormatDocument?

    public init(text: String, format: NoteFormatDocument? = nil) {
        self.text = text
        self.format = format
    }
}

public final class LeafRepository {
    public let layout: LeafStorageLayout
    public private(set) var manifest: LeafManifest

    private var noteTextCache: [UUID: String] = [:]
    private var noteFormatCache: [UUID: NoteFormatDocument] = [:]
    private var sketchTextCache: [UUID: String] = [:]

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(baseDirectory: URL = LeafStorageLayout.defaultBaseDirectory()) throws {
        self.layout = LeafStorageLayout(baseDirectory: baseDirectory)
        self.manifest = LeafManifest()

        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601

        try layout.ensureDirectoriesExist()
        try load()
    }

    public func load() throws {
        noteTextCache.removeAll()
        noteFormatCache.removeAll()
        sketchTextCache.removeAll()

        let fm = FileManager.default
        if fm.fileExists(atPath: layout.manifestURL.path) {
            let data = try Data(contentsOf: layout.manifestURL)
            manifest = try decoder.decode(LeafManifest.self, from: data)
        } else {
            manifest = LeafManifest()
        }

        // Warm lightweight search index ONLY for successfully loaded local files (never cache "" for broken files)
        for item in manifest.items {
            if item.kind == .note {
                if case .loaded(let text) = readNoteTextFromDisk(item) {
                    noteTextCache[item.id] = text
                    if let format = readNoteFormatFromDisk(item, matching: text) {
                        noteFormatCache[item.id] = format
                    }
                }
            } else if item.kind == .sketch {
                if case .loaded(let doc) = readSketchDocumentFromDisk(item) {
                    sketchTextCache[item.id] = doc.searchableText
                }
            }
        }
    }

    public func saveManifest() throws {
        try layout.ensureDirectoriesExist()
        let data = try encoder.encode(manifest)
        try data.write(to: layout.manifestURL, options: [.atomic])
    }

    // MARK: - Queries & Sorting

    public var items: [LeafItem] { manifest.items }
    public var settings: AppSettings { manifest.settings }
    public var workspaceState: WorkspaceState { manifest.workspaceState }

    public func item(for id: UUID) -> LeafItem? {
        manifest.items.first { $0.id == id }
    }

    public func sortedItems(_ source: [LeafItem]? = nil) -> [LeafItem] {
        let list = source ?? manifest.items
        return list.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    public func filteredItems(query: String = "", kind: LeafItemKind? = nil) -> [LeafItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matched = manifest.items.filter { item in
            if let kind, item.kind != kind {
                return false
            }
            guard !trimmedQuery.isEmpty else { return true }

            if let custom = item.customTitle?.lowercased(), custom.contains(trimmedQuery) { return true }
            if item.autoTitle.lowercased().contains(trimmedQuery) { return true }
            if item.summary.lowercased().contains(trimmedQuery) { return true }
            if let filename = item.originalFilename?.lowercased(), filename.contains(trimmedQuery) { return true }

            if item.kind == .note {
                if let body = (noteTextCache[item.id] ?? readNoteTextResult(for: item.id).value)?.lowercased(),
                   body.contains(trimmedQuery) {
                    return true
                }
            } else if item.kind == .sketch {
                let sketchText = (sketchTextCache[item.id] ?? "").lowercased()
                if sketchText.contains(trimmedQuery) { return true }
            }

            return false
        }

        return sortedItems(matched)
    }

    // MARK: - Notes

    @discardableResult
    public func createNote(initialText: String, customTitle: String? = nil) throws -> LeafItem {
        let id = UUID()
        let relativePath = "Notes/\(id.uuidString).txt"
        let url = layout.url(forRelativePath: relativePath)
        try initialText.write(to: url, atomically: true, encoding: .utf8)

        let derived = MarkdownAssist.deriveNoteTitleAndSummary(from: initialText)
        let now = Date()
        let item = LeafItem(
            id: id,
            kind: .note,
            customTitle: Self.sanitizeCustomTitle(customTitle),
            autoTitle: derived.title,
            summary: derived.summary,
            createdAt: now,
            updatedAt: now,
            managedRelativePath: relativePath,
            noteState: NoteEditorState(cursorLocation: (initialText as NSString).length, selectionLength: 0)
        )
        manifest.items.append(item)
        noteTextCache[id] = initialText
        try saveManifest()
        return item
    }

    @discardableResult
    public func createOrReuseEmptyNote(initialText: String = "") throws -> LeafItem {
        let trimmed = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if let existingEmpty = manifest.items.first(where: { isEffectivelyEmptyNote($0) }) {
                return existingEmpty
            }
        }
        return try createNote(initialText: initialText)
    }

    /// Loads both plain text and validated sidecar formatting metadata.
    /// Corrupted or mismatched format metadata silently falls back to plain text (`format == nil`).
    public func readNoteContentResult(for itemId: UUID) -> LeafContentLoadResult<NoteLoadedContent> {
        guard let item = item(for: itemId) else {
            return .missing(path: itemId.uuidString)
        }
        switch readNoteTextFromDisk(item) {
        case .loaded(let text):
            noteTextCache[itemId] = text
            let format = readNoteFormatFromDisk(item, matching: text)
            if let format {
                noteFormatCache[itemId] = format
            } else {
                noteFormatCache.removeValue(forKey: itemId)
            }
            return .loaded(NoteLoadedContent(text: text, format: format))
        case .missing(let path):
            noteTextCache.removeValue(forKey: itemId)
            noteFormatCache.removeValue(forKey: itemId)
            return .missing(path: path)
        case .unreadable(let path, let reason):
            noteTextCache.removeValue(forKey: itemId)
            noteFormatCache.removeValue(forKey: itemId)
            return .unreadable(path: path, reason: reason)
        }
    }

    /// Strict load API distinguishing loaded text vs missing file vs unreadable/corrupted UTF-8.
    public func readNoteTextResult(for itemId: UUID) -> LeafContentLoadResult<String> {
        switch readNoteContentResult(for: itemId) {
        case .loaded(let content):
            return .loaded(content.text)
        case .missing(let path):
            return .missing(path: path)
        case .unreadable(let path, let reason):
            return .unreadable(path: path, reason: reason)
        }
    }

    /// Returns the last successfully loaded/saved text in cache without touching disk.
    public func cachedNoteText(for itemId: UUID) -> String? {
        noteTextCache[itemId]
    }

    /// Returns the last successfully loaded/saved validated format in cache without touching disk.
    public func cachedNoteFormat(for itemId: UUID) -> NoteFormatDocument? {
        noteFormatCache[itemId]
    }

    /// Convenience accessor for display/export when caller also checks or handles load results.
    public func readNoteText(for itemId: UUID) -> String {
        if let cached = noteTextCache[itemId] {
            return cached
        }
        return readNoteTextResult(for: itemId).value ?? ""
    }

    private func readNoteTextFromDisk(_ item: LeafItem) -> LeafContentLoadResult<String> {
        guard let rel = item.managedRelativePath, !rel.isEmpty else {
            return .missing(path: "<unspecified>")
        }
        let url = layout.url(forRelativePath: rel)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return .missing(path: url.path)
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            return .loaded(text)
        } catch {
            return .unreadable(path: url.path, reason: error.localizedDescription)
        }
    }

    private func readNoteFormatFromDisk(_ item: LeafItem, matching text: String) -> NoteFormatDocument? {
        guard let rel = item.managedRelativePath, !rel.isEmpty else {
            return nil
        }
        let formatRel = LeafStorageLayout.noteFormatRelativePath(for: rel)
        let formatURL = layout.url(forRelativePath: formatRel)
        guard FileManager.default.fileExists(atPath: formatURL.path) else {
            return nil
        }
        guard let data = try? Data(contentsOf: formatURL),
              let doc = try? decoder.decode(NoteFormatDocument.self, from: data),
              doc.isValid(for: text) else {
            return nil
        }
        return doc
    }

    public func updateNoteText(
        itemId: UUID,
        text: String,
        format: NoteFormatDocument? = nil,
        noteState: NoteEditorState? = nil,
        touchUpdatedAt: Bool = true
    ) throws {
        guard let index = manifest.items.firstIndex(where: { $0.id == itemId }) else {
            throw LeafRepositoryError.itemNotFound(itemId)
        }
        let rel = manifest.items[index].managedRelativePath ?? "Notes/\(itemId.uuidString).txt"
        manifest.items[index].managedRelativePath = rel
        let url = layout.url(forRelativePath: rel)
        try text.write(to: url, atomically: true, encoding: .utf8)

        let formatRel = LeafStorageLayout.noteFormatRelativePath(for: rel)
        let formatURL = layout.url(forRelativePath: formatRel)
        let effectiveFormat = format.flatMap {
            NoteFormatDocument.build(
                for: text,
                paragraphStyles: $0.paragraphStyles,
                characterStyles: $0.characterStyles
            )
        }
        if let effectiveFormat {
            let formatData = try encoder.encode(effectiveFormat)
            try formatData.write(to: formatURL, options: [.atomic])
            noteFormatCache[itemId] = effectiveFormat
        } else {
            layout.safelyRemoveManagedRelativePath(formatRel)
            noteFormatCache.removeValue(forKey: itemId)
        }

        let derived = MarkdownAssist.deriveNoteTitleAndSummary(from: text)
        manifest.items[index].autoTitle = derived.title
        manifest.items[index].summary = derived.summary
        if let noteState = noteState {
            manifest.items[index].noteState = noteState
        }
        if touchUpdatedAt {
            manifest.items[index].updatedAt = Date()
        }
        noteTextCache[itemId] = text
        try saveManifest()
    }

    public func updateNoteState(itemId: UUID, noteState: NoteEditorState, persist: Bool = true) throws {
        guard let index = manifest.items.firstIndex(where: { $0.id == itemId }) else { return }
        if manifest.items[index].noteState == noteState { return }
        manifest.items[index].noteState = noteState
        if persist {
            try saveManifest()
        }
    }

    public func updateCustomTitle(itemId: UUID, title: String?) throws {
        guard let index = manifest.items.firstIndex(where: { $0.id == itemId }) else {
            throw LeafRepositoryError.itemNotFound(itemId)
        }
        let cleaned = Self.sanitizeCustomTitle(title)
        if manifest.items[index].customTitle == cleaned {
            return
        }
        manifest.items[index].customTitle = cleaned
        manifest.items[index].updatedAt = Date()
        try saveManifest()
    }

    public static func sanitizeCustomTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let singleLine = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return nil }
        return String(singleLine.prefix(80))
    }

    /// Returns true ONLY if the note file was successfully read from disk AND is genuinely empty.
    /// Missing or unreadable notes are NEVER treated as empty drafts.
    public func isEffectivelyEmptyNote(_ item: LeafItem) -> Bool {
        guard item.kind == .note else { return false }
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return false
        }
        switch readNoteTextFromDisk(item) {
        case .loaded(let text):
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .missing, .unreadable:
            return false
        }
    }

    /// Returns true ONLY if the sketch JSON was successfully decoded from disk AND is genuinely empty.
    /// Missing or corrupted sketch files are NEVER treated as empty drafts.
    public func isEffectivelyEmptySketch(_ item: LeafItem) -> Bool {
        guard item.kind == .sketch else { return false }
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return false
        }
        switch readSketchDocumentFromDisk(item) {
        case .loaded(let doc):
            return doc.isEmpty
        case .missing, .unreadable:
            return false
        }
    }

    /// Prevents accumulation of genuinely empty blank drafts when hiding/switching/quitting.
    @discardableResult
    public func pruneEmptyTransientDrafts(excluding activeItemId: UUID? = nil) throws -> [UUID] {
        let toRemove = manifest.items.filter { item in
            if item.id == activeItemId { return false }
            return isEffectivelyEmptyNote(item) || isEffectivelyEmptySketch(item)
        }.map { $0.id }

        if !toRemove.isEmpty {
            try deleteItems(ids: Set(toRemove))
        }
        return toRemove
    }

    // MARK: - Sketches

    @discardableResult
    public func createOrReuseEmptySketch(canvasSize: SketchSize = .defaultCanvasSize) throws -> LeafItem {
        if let existing = manifest.items.first(where: { isEffectivelyEmptySketch($0) }) {
            return existing
        }
        return try createSketch(document: SketchDocument(canvasSize: canvasSize), defaultTitle: nil)
    }

    @discardableResult
    public func createSketch(
        id: UUID = UUID(),
        document: SketchDocument,
        defaultTitle: String? = nil,
        customTitle: String? = nil
    ) throws -> LeafItem {
        let rel = "Sketches/\(id.uuidString).json"
        let url = layout.url(forRelativePath: rel)
        let data = try encoder.encode(document)
        try data.write(to: url, options: [.atomic])

        let now = Date()
        let title = defaultTitle ?? deriveSketchAutoTitle(from: document)
        let summary = deriveSketchSummary(from: document)

        let item = LeafItem(
            id: id,
            kind: .sketch,
            customTitle: Self.sanitizeCustomTitle(customTitle),
            autoTitle: title,
            summary: summary,
            createdAt: now,
            updatedAt: now,
            managedRelativePath: rel,
            pixelWidth: Int(document.canvasSize.width),
            pixelHeight: Int(document.canvasSize.height)
        )
        manifest.items.append(item)
        sketchTextCache[id] = document.searchableText
        try saveManifest()
        return item
    }

    /// Strict load API distinguishing loaded sketch vs missing file vs corrupted JSON.
    public func loadSketchDocumentResult(for itemId: UUID) -> LeafContentLoadResult<SketchDocument> {
        guard let item = item(for: itemId) else {
            return .missing(path: itemId.uuidString)
        }
        let result = readSketchDocumentFromDisk(item)
        if case .loaded(let doc) = result {
            sketchTextCache[itemId] = doc.searchableText
        }
        return result
    }

    public func loadSketchDocument(for itemId: UUID) -> SketchDocument {
        loadSketchDocumentResult(for: itemId).value ?? SketchDocument()
    }

    private func readSketchDocumentFromDisk(_ item: LeafItem) -> LeafContentLoadResult<SketchDocument> {
        guard let rel = item.managedRelativePath, !rel.isEmpty else {
            return .missing(path: "<unspecified>")
        }
        let url = layout.url(forRelativePath: rel)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return .missing(path: url.path)
        }
        do {
            let data = try Data(contentsOf: url)
            let doc = try decoder.decode(SketchDocument.self, from: data)
            return .loaded(doc)
        } catch {
            return .unreadable(path: url.path, reason: error.localizedDescription)
        }
    }

    public func saveSketchDocument(itemId: UUID, document: SketchDocument) throws {
        guard let index = manifest.items.firstIndex(where: { $0.id == itemId }) else {
            throw LeafRepositoryError.itemNotFound(itemId)
        }
        let rel = manifest.items[index].managedRelativePath ?? "Sketches/\(itemId.uuidString).json"
        manifest.items[index].managedRelativePath = rel
        let url = layout.url(forRelativePath: rel)
        let data = try encoder.encode(document)
        try data.write(to: url, options: [.atomic])

        manifest.items[index].updatedAt = Date()
        let derived = deriveSketchAutoTitle(from: document)
        if !derived.isEmpty {
            manifest.items[index].autoTitle = derived
        }
        manifest.items[index].summary = deriveSketchSummary(from: document)
        manifest.items[index].pixelWidth = Int(document.canvasSize.width)
        manifest.items[index].pixelHeight = Int(document.canvasSize.height)
        sketchTextCache[itemId] = document.searchableText
        try saveManifest()
    }

    // MARK: - Images (Managed Copy)

    @discardableResult
    public func addImage(
        data: Data,
        fileExtension: String = "png",
        originalFilename: String? = nil
    ) throws -> LeafItem {
        let id = UUID()
        let ext = fileExtension.isEmpty ? "png" : fileExtension.lowercased()
        let rel = "Assets/\(id.uuidString).\(ext)"
        let url = layout.url(forRelativePath: rel)
        try data.write(to: url, options: [.atomic])

        let dims = Self.imageDimensions(from: data)
        let now = Date()
        let trimmedFilename = originalFilename?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFilename = (trimmedFilename?.isEmpty == false) ? trimmedFilename : nil
        let autoTitle = cleanFilename.map { ($0 as NSString).deletingPathExtension } ?? L10n.t("kind.image")
        let summary: String
        if let dims = dims {
            summary = "\(Int(dims.width)) × \(Int(dims.height))"
        } else {
            summary = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        }

        let item = LeafItem(
            id: id,
            kind: .image,
            autoTitle: autoTitle,
            summary: summary,
            createdAt: now,
            updatedAt: now,
            managedRelativePath: rel,
            originalFilename: cleanFilename,
            fileSizeBytes: Int64(data.count),
            pixelWidth: dims.map { Int($0.width) },
            pixelHeight: dims.map { Int($0.height) }
        )
        manifest.items.append(item)
        try saveManifest()
        return item
    }

    // MARK: - Files & Folders (Managed Copy, size-limited)

    /// Maximum total size (bytes) of a file or folder that can be imported.
    public static let maxImportBytes: Int64 = 50 * 1024 * 1024

    /// Maximum size (bytes) for importing external text/markdown files directly as editable notes.
    public static let maxInlineTextImportBytes: Int64 = 2 * 1024 * 1024

    private static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "tif", "tiff", "bmp"
    ]

    private static let supportedTextExtensions: Set<String> = [
        "txt", "md", "markdown"
    ]

    /// Intelligently imports a dropped file/folder without modifying or deleting the source:
    /// - OneLeaf-exported sketch PNGs restore as editable `.sketch` cards.
    /// - Standard image files import as `.image` cards for full preview.
    /// - Small UTF-8 `.txt`/`.md` files import as editable `.note` cards.
    /// - All other files and folders copy into managed storage as `.file` cards.
    @discardableResult
    public func importExternalURL(_ url: URL) throws -> LeafItem {
        let source = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir) else {
            throw LeafRepositoryError.sourceFileUnavailable(source.path)
        }
        if isDir.boolValue {
            return try addFileOrFolder(url: source)
        }

        let size = LeafStorageLayout.computeItemSize(at: source) ?? 0
        guard size <= Self.maxImportBytes else {
            throw LeafRepositoryError.fileTooLarge(limitBytes: Self.maxImportBytes)
        }

        let ext = source.pathExtension.lowercased()
        let stem = (source.lastPathComponent as NSString).deletingPathExtension

        if Self.supportedImageExtensions.contains(ext),
           let data = try? Data(contentsOf: source),
           !data.isEmpty {
            if ext == "png", let sketchDoc = SketchRenderer.extractSketchMetadata(from: data) {
                let defaultNames: Set<String> = ["画板", "Sketch"]
                let customTitle = (!stem.isEmpty && !defaultNames.contains(stem)) ? stem : nil
                return try createSketch(document: sketchDoc, defaultTitle: nil, customTitle: customTitle)
            }
            if SketchRenderer.isDecodableImage(data: data) {
                return try addImage(data: data, fileExtension: ext, originalFilename: source.lastPathComponent)
            }
        }

        if Self.supportedTextExtensions.contains(ext),
           size <= Self.maxInlineTextImportBytes,
           let data = try? Data(contentsOf: source),
           let text = String(data: data, encoding: .utf8) {
            let derived = MarkdownAssist.deriveNoteTitleAndSummary(from: text)
            let genericNames: Set<String> = ["Note", "Untitled", "未命名"]
            let customTitle = (!stem.isEmpty && !genericNames.contains(stem) && stem != derived.title) ? stem : nil
            return try createNote(initialText: text, customTitle: customTitle)
        }

        return try addFileOrFolder(url: source)
    }

    /// Copies a file or folder into OneLeaf's managed storage. The original is never modified.
    @discardableResult
    public func addFileOrFolder(url: URL) throws -> LeafItem {
        let source = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw LeafRepositoryError.sourceFileUnavailable(source.path)
        }
        let size = LeafStorageLayout.computeItemSize(at: source) ?? 0
        guard size <= Self.maxImportBytes else {
            throw LeafRepositoryError.fileTooLarge(limitBytes: Self.maxImportBytes)
        }

        let id = UUID()
        let filename = source.lastPathComponent
        let rel = "Assets/\(id.uuidString)/\(filename)"
        let dest = layout.url(forRelativePath: rel)
        try FileManager.default.createDirectory(
            at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: source, to: dest)
        } catch {
            layout.safelyRemoveManagedRelativePath("Assets/\(id.uuidString)")
            throw error
        }

        let now = Date()
        let item = LeafItem(
            id: id,
            kind: .file,
            autoTitle: filename,
            summary: ByteCountFormatter.string(fromByteCount: size, countStyle: .file),
            createdAt: now,
            updatedAt: now,
            managedRelativePath: rel,
            originalFilename: filename,
            fileSizeBytes: size
        )
        manifest.items.append(item)
        try saveManifest()
        return item
    }

    public func fileStatus(for item: LeafItem) -> FileAvailabilityStatus {
        layout.resolveStatus(for: item)
    }

    // MARK: - Safe Deletion (NEVER deletes external originals)

    public func deleteItems(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let targets = manifest.items.filter { ids.contains($0.id) }

        for item in targets {
            // ONLY remove managed files strictly inside OneLeaf's storage root!
            if let rel = item.managedRelativePath {
                if item.kind == .file {
                    // Imported copies live in Assets/<uuid>/<name>; remove the whole <uuid> dir.
                    layout.safelyRemoveManagedRelativePath((rel as NSString).deletingLastPathComponent)
                } else {
                    layout.safelyRemoveManagedRelativePath(rel)
                    if item.kind == .note {
                        layout.safelyRemoveManagedRelativePath(LeafStorageLayout.noteFormatRelativePath(for: rel))
                    }
                }
            }
            noteTextCache.removeValue(forKey: item.id)
            noteFormatCache.removeValue(forKey: item.id)
            sketchTextCache.removeValue(forKey: item.id)
        }

        manifest.items.removeAll { ids.contains($0.id) }
        if let active = manifest.workspaceState.activeItemId, ids.contains(active) {
            manifest.workspaceState.activeItemId = sortedItems().first?.id
        }
        try saveManifest()
    }

    // MARK: - Settings & Workspace State

    public func updateSettings(_ transform: (inout AppSettings) -> Void) throws {
        transform(&manifest.settings)
        try saveManifest()
    }

    public func updateWorkspaceState(_ transform: (inout WorkspaceState) -> Void, persist: Bool = true) throws {
        let before = manifest.workspaceState
        transform(&manifest.workspaceState)
        if persist && manifest.workspaceState != before {
            try saveManifest()
        }
    }

    // MARK: - Helpers

    private func deriveSketchAutoTitle(from doc: SketchDocument) -> String {
        if let firstText = doc.elements.compactMap({ $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
            let line = firstText.components(separatedBy: .newlines).first ?? firstText
            if line.count > 28 {
                let idx = line.index(line.startIndex, offsetBy: 28)
                return String(line[..<idx]) + "…"
            }
            return line
        }
        return L10n.t("kind.sketch")
    }

    private func deriveSketchSummary(from doc: SketchDocument) -> String {
        let count = doc.visibleElements.count
        return count == 0 ? "" : String(format: L10n.t("sketch.object_count"), count)
    }

    public static func imageDimensions(from data: Data) -> SketchSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double,
              let h = props[kCGImagePropertyPixelHeight] as? Double,
              w > 0, h > 0 else {
            return nil
        }
        return SketchSize(width: w, height: h)
    }
}
