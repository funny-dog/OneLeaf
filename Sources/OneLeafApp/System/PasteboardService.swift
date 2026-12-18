import Foundation
import AppKit
import UniformTypeIdentifiers
import OneLeafCore

public enum PasteboardService {
    /// Ingests dropped files, images, or plain text (including URLs) into OneLeaf.
    public static func ingestPasteboard(_ pb: NSPasteboard, into repository: LeafRepository) throws -> [LeafItem] {
        var created: [LeafItem] = []

        // 1. File URLs (Finder file/folder drops)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            var lastError: Error?
            for url in urls {
                do {
                    let item = try repository.importExternalURL(url)
                    created.append(item)
                } catch {
                    lastError = error
                }
            }
            if !created.isEmpty { return created }
            if let err = lastError { throw err }
        }

        // 2. Direct Image data (screenshots, dragged images, or copied OneLeaf sketches)
        if let pngData = extractImagePNGData(from: pb) {
            if let sketchDoc = SketchRenderer.extractSketchMetadata(from: pngData) {
                let item = try repository.createSketch(document: sketchDoc)
                created.append(item)
                return created
            }
            let item = try repository.addImage(data: pngData, fileExtension: "png", originalFilename: nil)
            created.append(item)
            return created
        }

        // 3. Plain text (or web URL dropped as text)
        if let str = pb.string(forType: .string), !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = try repository.createOrReuseEmptyNote(initialText: str)
            created.append(item)
            return created
        }

        if let urlStr = pb.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines), !urlStr.isEmpty {
            let item = try repository.createOrReuseEmptyNote(initialText: urlStr)
            created.append(item)
            return created
        }

        return created
    }

    public static func extractImagePNGData(from pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png), !png.isEmpty {
            return png
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        if let images = pb.readObjects(forClasses: [NSImage.self]) as? [NSImage],
           let image = images.first,
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }

    /// Copies a single item cleanly to the system clipboard.
    /// - Notes ALWAYS copy raw plain text (zero rich-text formatting).
    /// - Sketches render crisp 2x auto-cropped PNG.
    /// - Never silently copies blank content when a note or sketch file is missing/corrupted.
    public static func copyItem(_ item: LeafItem, repository: LeafRepository) -> ExportItemFailure? {
        let pb = NSPasteboard.general
        let title = item.displayTitle.isEmpty ? item.kind.rawValue : item.displayTitle

        func failure(_ reason: String) -> ExportItemFailure {
            ExportItemFailure(itemId: item.id, itemTitle: title, reason: reason)
        }

        switch item.kind {
        case .note:
            guard case .loaded(let text) = repository.readNoteTextResult(for: item.id) else {
                return failure("Note unavailable")
            }
            pb.clearContents()
            return pb.setString(text, forType: .string) ? nil : failure("Pasteboard write failed")

        case .sketch:
            guard case .loaded(let doc) = repository.loadSketchDocumentResult(for: item.id) else {
                return failure("Sketch unavailable")
            }
            guard let pngData = SketchRenderer.renderPNGData(document: doc, scale: 2.0) else {
                return failure("Sketch render failed")
            }
            pb.clearContents()
            pb.setData(pngData, forType: .png)
            if let img = NSImage(data: pngData), let tiff = img.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
            return nil

        case .image:
            guard let rel = item.managedRelativePath else {
                return failure("Image missing")
            }
            let url = repository.layout.url(forRelativePath: rel)
            guard SketchRenderer.isDecodableImage(at: url),
                  let data = try? Data(contentsOf: url), !data.isEmpty else {
                return failure("Image corrupted or missing")
            }
            pb.clearContents()
            pb.setData(data, forType: .png)
            if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
            pb.writeObjects([url as NSURL])
            return nil

        case .file:
            let status = repository.fileStatus(for: item)
            guard let url = status.resolvedURL else {
                return failure("Source unavailable")
            }
            pb.clearContents()
            return pb.writeObjects([url as NSURL]) ? nil : failure("Pasteboard write failed")
        }
    }
}
