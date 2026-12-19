import Foundation

public struct LeafStorageLayout: Sendable {
    public let baseDirectory: URL
    public let manifestURL: URL
    public let notesDirectory: URL
    public let sketchesDirectory: URL
    public let assetsDirectory: URL

    public init(baseDirectory: URL) {
        let standardized = baseDirectory.standardizedFileURL
        self.baseDirectory = standardized
        self.manifestURL = standardized.appendingPathComponent("manifest.json", isDirectory: false)
        self.notesDirectory = standardized.appendingPathComponent("Notes", isDirectory: true)
        self.sketchesDirectory = standardized.appendingPathComponent("Sketches", isDirectory: true)
        self.assetsDirectory = standardized.appendingPathComponent("Assets", isDirectory: true)
    }

    public static func defaultBaseDirectory() -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("OneLeaf", isDirectory: true)
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        for dir in [baseDirectory, notesDirectory, sketchesDirectory, assetsDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public func url(forRelativePath relativePath: String) -> URL {
        baseDirectory.appendingPathComponent(relativePath)
    }

    /// Derives the sidecar formatting metadata relative path for a plain text note file.
    public static func noteFormatRelativePath(for noteRelativePath: String) -> String {
        let base = (noteRelativePath as NSString).deletingPathExtension
        return "\(base).format.json"
    }

    /// Strict containment check to guarantee OneLeaf NEVER deletes any external user file.
    public func isPathStrictlyInsideManagedStorage(_ candidate: URL) -> Bool {
        let resolvedBase = baseDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = resolvedBase.hasSuffix("/") ? resolvedBase : resolvedBase + "/"
        return resolvedCandidate.hasPrefix(prefix) && resolvedCandidate != resolvedBase
    }

    public func safelyRemoveManagedRelativePath(_ relativePath: String) {
        let target = url(forRelativePath: relativePath)
        guard isPathStrictlyInsideManagedStorage(target) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            try? fm.removeItem(at: target)
        }
    }

    public func resolveStatus(for item: LeafItem) -> FileAvailabilityStatus {
        guard let rel = item.managedRelativePath else {
            return .missing(originalPath: "")
        }
        let target = url(forRelativePath: rel)
        return FileManager.default.fileExists(atPath: target.path)
            ? .available(target)
            : .missing(originalPath: target.path)
    }

    public static func computeItemSize(at url: URL) -> Int64? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let sz = values.fileSize {
                total += Int64(sz)
            }
        }
        return total
    }
}
