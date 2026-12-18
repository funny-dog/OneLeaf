import Foundation
import AppKit
import OneLeafCore

/// Manages native drag-out sessions to Finder and other apps.
/// All dragged items are materialized into an isolated DragStaging directory so deleting
/// OneLeaf's managed card upon a Finder move never races with Finder's async file I/O.
public final class DragOutHelper: NSObject, NSDraggingSource {
    public static let shared = DragOutHelper()

    private struct ActiveDragSession {
        let itemId: UUID
        let stagedURL: URL
        let sessionDir: URL
        let onMovedOut: @MainActor () -> Void
    }

    private var activeSessions: [ObjectIdentifier: ActiveDragSession] = [:]

    /// Tracks whether OneLeaf itself initiated the active drag (prevents self-drop inside OneLeaf).
    public var isInternalDragActive: Bool {
        !activeSessions.isEmpty
    }

    private static var stagingRoot: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("OneLeaf/DragStaging", isDirectory: true)
    }

    public static func cleanupOldStagingSessions() {
        let root = stagingRoot
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            let cutoff = Date().addingTimeInterval(-3600)
            for entry in entries {
                let mod = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoff {
                    try? fm.removeItem(at: entry)
                }
            }
        }
    }

    public struct PreparedDrag {
        public let url: URL
        public let sessionDir: URL
    }

    public static func prepareDrag(
        for item: LeafItem,
        repository: LeafRepository
    ) -> Result<PreparedDrag, ExportItemFailure> {
        cleanupOldStagingSessions()
        let sessionDir = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let title = item.displayTitle.isEmpty ? item.kind.rawValue : item.displayTitle

        switch item.kind {
        case .image:
            guard let rel = item.managedRelativePath else {
                return .failure(ExportItemFailure(itemId: item.id, itemTitle: title, reason: "Image missing"))
            }
            let managed = repository.layout.url(forRelativePath: rel)
            guard FileManager.default.fileExists(atPath: managed.path),
                  SketchRenderer.isDecodableImage(at: managed) else {
                return .failure(ExportItemFailure(itemId: item.id, itemTitle: title, reason: "Image missing or corrupted"))
            }
            do {
                let exported = try ExportEngine.exportItem(item, to: sessionDir, repository: repository)
                return .success(PreparedDrag(url: exported, sessionDir: sessionDir))
            } catch {
                return .failure(ExportItemFailure(itemId: item.id, itemTitle: title, reason: error.localizedDescription))
            }

        case .note, .sketch, .file:
            do {
                let exported = try ExportEngine.exportItem(item, to: sessionDir, repository: repository)
                return .success(PreparedDrag(url: exported, sessionDir: sessionDir))
            } catch {
                return .failure(ExportItemFailure(itemId: item.id, itemTitle: title, reason: error.localizedDescription))
            }
        }
    }

    public func beginDragSession(
        item: LeafItem,
        repository: LeafRepository,
        from view: NSView,
        event: NSEvent,
        onMovedOut: (@MainActor () -> Void)? = nil,
        onFailure: ((ExportItemFailure) -> Void)? = nil
    ) {
        let prepared: PreparedDrag
        switch Self.prepareDrag(for: item, repository: repository) {
        case .success(let value):
            prepared = value
        case .failure(let failure):
            onFailure?(failure)
            return
        }

        let url = prepared.url
        let pbItem = NSPasteboardItem()
        pbItem.setString(url.absoluteString, forType: .fileURL)

        switch item.kind {
        case .note:
            if case .loaded(let text) = repository.readNoteTextResult(for: item.id) {
                pbItem.setString(text, forType: .string)
            }
        case .sketch, .image:
            if let pngData = try? Data(contentsOf: url) {
                pbItem.setData(pngData, forType: .png)
            }
        case .file:
            break
        }

        let point = view.convert(event.locationInWindow, from: nil)
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 40, height: 40)
        dragItem.setDraggingFrame(NSRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40), contents: icon)

        let session = view.beginDraggingSession(with: [dragItem], event: event, source: self)
        activeSessions[ObjectIdentifier(session)] = ActiveDragSession(
            itemId: item.id,
            stagedURL: url,
            sessionDir: prepared.sessionDir,
            onMovedOut: onMovedOut ?? {}
        )
    }

    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .withinApplication:
            return []
        case .outsideApplication:
            // Use .copy so Finder creates a fresh file in the destination (preserving Quick Look thumbnails
            // instead of renaming out of ~/Library/Caches), while OneLeaf removes its managed copy upon drop.
            return .copy
        @unknown default:
            return .copy
        }
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let active = activeSessions.removeValue(forKey: ObjectIdentifier(session)) else {
            return
        }

        if operation.contains(.delete) {
            try? FileManager.default.removeItem(at: active.sessionDir)
            Task { @MainActor in active.onMovedOut() }
            return
        }

        // Remove OneLeaf's managed card when dropped into Finder (unless the user explicitly holds Option to keep a copy).
        // Keep the DragStaging file intact until cleanupOldStagingSessions() so Finder's async copy finishes safely.
        let dropPoint = NSEvent.mouseLocation
        if operation.contains(.copy),
           !NSEvent.modifierFlags.contains(.option),
           (Self.isDropPointOverFinder(dropPoint) || Self.isDropPointOverFinder(screenPoint)) {
            Task { @MainActor in active.onMovedOut() }
        }
    }

    private static func isDropPointOverFinder(_ screenPoint: NSPoint) -> Bool {
        guard let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height else {
            return false
        }
        let cgPoint = CGPoint(x: screenPoint.x, y: primaryHeight - screenPoint.y)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for entry in list {
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            // Ignore floating system UI / drag image overlays above normal windows.
            guard layer <= 0 else { continue }
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID else { continue }
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.contains(cgPoint) else {
                continue
            }
            let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            return bundleId == "com.apple.finder"
        }
        return false
    }
}
