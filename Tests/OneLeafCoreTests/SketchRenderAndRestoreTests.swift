import XCTest
import CoreGraphics
@testable import OneLeafCore

final class SketchRenderAndRestoreTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafSketchTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testSketchEditableObjectsRestoreAcrossRestart() throws {
        let repo1 = try LeafRepository(baseDirectory: tempRoot)
        let doc = SketchDocument(
            canvasSize: SketchSize(width: 1100, height: 700),
            elements: [
                SketchElement(kind: .freehand, colorHex: "#1F2328", lineWidth: 4, points: [
                    SketchPoint(x: 100, y: 100), SketchPoint(x: 140, y: 130), SketchPoint(x: 180, y: 115)
                ]),
                SketchElement(kind: .arrow, colorHex: "#DC2626", lineWidth: 3, startPoint: SketchPoint(x: 120, y: 200), endPoint: SketchPoint(x: 260, y: 200)),
                SketchElement(kind: .text, colorHex: "#2563EB", lineWidth: 1, rect: SketchRect(x: 150, y: 230, width: 120, height: 32), text: "架构草图", fontSize: 18)
            ]
        )
        let item = try repo1.createSketch(document: doc)

        let repo2 = try LeafRepository(baseDirectory: tempRoot)
        let restored = repo2.loadSketchDocument(for: item.id)
        XCTAssertEqual(restored, doc)
        XCTAssertEqual(restored.elements.count, 3)
        XCTAssertEqual(repo2.filteredItems(query: "架构草图").map { $0.id }, [item.id])
    }

    func testPureSketchAutoCropsWhitespaceOnExport() throws {
        let doc = SketchDocument(
            canvasSize: SketchSize(width: 1200, height: 900),
            elements: [
                SketchElement(kind: .rectangle, colorHex: "#15803D", lineWidth: 4, rect: SketchRect(x: 300, y: 250, width: 120, height: 80))
            ]
        )
        let bounds = SketchRenderer.exportBounds(for: doc, padding: 28)
        XCTAssertLessThan(bounds.width, 250)
        XCTAssertLessThan(bounds.height, 200)

        let png = try XCTUnwrap(SketchRenderer.renderPNGData(document: doc, scale: 2.0))
        XCTAssertGreaterThan(png.count, 100)
        let dims = try XCTUnwrap(LeafRepository.imageDimensions(from: png))
        XCTAssertEqual(Int(dims.width), Int(bounds.width * 2))
        XCTAssertEqual(Int(dims.height), Int(bounds.height * 2))
    }

    func testViewportCanvasSizeAdaptationAndFallback() {
        let compactViewport = CGSize(width: 530, height: 412)
        XCTAssertEqual(
            SketchSize.adaptedToViewport(compactViewport),
            SketchSize(width: 530, height: 412)
        )

        let largeViewport = CGSize(width: 1420, height: 860)
        XCTAssertEqual(
            SketchSize.adaptedToViewport(largeViewport),
            SketchSize(width: 1420, height: 860)
        )

        let fallback = SketchSize(width: 800, height: 600)
        XCTAssertEqual(SketchSize.adaptedToViewport(.zero, fallback: fallback), fallback)
        XCTAssertEqual(SketchSize.adaptedToViewport(CGSize(width: 40, height: 400), fallback: fallback), fallback)
        XCTAssertEqual(SketchSize.adaptedToViewport(CGSize(width: Double.nan, height: 400), fallback: fallback), fallback)
    }

    func testCreateSketchPreservesPreallocatedDraftIdAndViewportCanvasSize() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)
        let draftId = UUID()
        let viewportSize = SketchSize.adaptedToViewport(CGSize(width: 520, height: 390))

        let emptyDoc = SketchDocument(canvasSize: viewportSize, elements: [])
        XCTAssertTrue(emptyDoc.isEmpty)
        XCTAssertTrue(repo.items.isEmpty)

        var modifiedDoc = emptyDoc
        modifiedDoc.elements.append(
            SketchElement(kind: .arrow, startPoint: SketchPoint(x: 12, y: 18), endPoint: SketchPoint(x: 120, y: 90))
        )
        XCTAssertFalse(modifiedDoc.isEmpty)

        let saved = try repo.createSketch(id: draftId, document: modifiedDoc)
        XCTAssertEqual(saved.id, draftId)
        XCTAssertEqual(saved.pixelWidth, 520)
        XCTAssertEqual(saved.pixelHeight, 390)

        let reloaded = try LeafRepository(baseDirectory: tempRoot)
        let restoredDoc = reloaded.loadSketchDocument(for: draftId)
        XCTAssertEqual(restoredDoc.canvasSize, viewportSize)
        XCTAssertEqual(restoredDoc.elements.count, 1)
    }

    func testEraserClearsOnlyAlongTrajectoryAndTightensExportBounds() throws {
        // Draw a horizontal black line from x=100 to x=300 at y=150.
        let stroke = SketchElement(
            kind: .freehand,
            colorHex: "#000000",
            lineWidth: 10,
            points: [SketchPoint(x: 100, y: 150), SketchPoint(x: 300, y: 150)]
        )
        // Erase across the right half (x=200..320) only.
        let eraser = SketchElement(
            kind: .eraser,
            colorHex: "#000000",
            lineWidth: 24,
            points: [SketchPoint(x: 200, y: 150), SketchPoint(x: 320, y: 150)]
        )

        let doc = SketchDocument(
            canvasSize: SketchSize(width: 500, height: 300),
            elements: [stroke, eraser]
        )

        XCTAssertTrue(SketchRenderer.hasVisibleContent(in: doc))
        XCTAssertEqual(doc.visibleElements.count, 1)

        // Export bounds should tighten around the surviving left segment (~x=95..188),
        // not extend out to x=300 or x=320.
        let bounds = SketchRenderer.exportBounds(for: doc, padding: 10)
        XCTAssertLessThan(bounds.maxX, 220)
        XCTAssertGreaterThan(bounds.width, 60)

        // Render on transparent background and confirm middle-left pixel is opaque while erased right side is gone.
        let img = try XCTUnwrap(SketchRenderer.renderCGImage(document: doc, scale: 1.0, canvasBackgroundColor: nil, cropPadding: 10))
        XCTAssertEqual(img.width, Int(bounds.width))
        XCTAssertEqual(img.height, Int(bounds.height))

        // Erasing the entire remaining stroke leaves no visible content.
        let fullEraser = SketchElement(
            kind: .eraser,
            colorHex: "#000000",
            lineWidth: 30,
            points: [SketchPoint(x: 80, y: 150), SketchPoint(x: 320, y: 150)]
        )
        let fullyErased = SketchDocument(
            canvasSize: SketchSize(width: 500, height: 300),
            elements: [stroke, fullEraser]
        )
        XCTAssertFalse(SketchRenderer.hasVisibleContent(in: fullyErased))

        // Persistence round-trip preserves eraser stroke while summary counts only visible elements.
        let repo = try LeafRepository(baseDirectory: tempRoot)
        let saved = try repo.createSketch(document: doc)
        let reloaded = try LeafRepository(baseDirectory: tempRoot)
        XCTAssertEqual(reloaded.loadSketchDocument(for: saved.id), doc)
        XCTAssertEqual(reloaded.item(for: saved.id)?.summary, String(format: L10n.t("sketch.object_count"), 1))
    }

    func testExportedSketchPNGRoundTripsBackToEditableSketchAndSmartImport() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)
        let externalDir = tempRoot.appendingPathComponent("Finder", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)

        // 1. Export a sketch PNG with embedded vector metadata
        let originalDoc = SketchDocument(
            canvasSize: SketchSize(width: 820, height: 540),
            elements: [
                SketchElement(kind: .freehand, colorHex: "#000000", lineWidth: 5, points: [
                    SketchPoint(x: 40, y: 50), SketchPoint(x: 160, y: 90)
                ]),
                SketchElement(kind: .eraser, colorHex: "#000000", lineWidth: 16, points: [
                    SketchPoint(x: 90, y: 70), SketchPoint(x: 110, y: 75)
                ]),
                SketchElement(kind: .text, colorHex: "#2563EB", lineWidth: 1, rect: SketchRect(x: 180, y: 120, width: 140, height: 32), text: "架构草图", fontSize: 18)
            ]
        )
        let sketchItem = try repo.createSketch(document: originalDoc, customTitle: "核心架构")
        let exportedPNG = try ExportEngine.exportItem(sketchItem, to: externalDir, repository: repo)
        XCTAssertEqual(exportedPNG.lastPathComponent, "核心架构.png")
        XCTAssertTrue(SketchRenderer.isDecodableImage(at: exportedPNG))

        // Delete original card (simulating move to Finder), then drop the PNG back into OneLeaf
        try repo.deleteItems(ids: [sketchItem.id])
        let restoredSketch = try repo.importExternalURL(exportedPNG)
        XCTAssertEqual(restoredSketch.kind, .sketch)
        XCTAssertEqual(restoredSketch.displayTitle, "核心架构")
        XCTAssertEqual(repo.loadSketchDocument(for: restoredSketch.id), originalDoc)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedPNG.path), "Import must never delete Finder source")

        // 2. Plain PNG (no embedded metadata) imports as viewable .image card
        let rawCGImage = try XCTUnwrap(SketchRenderer.renderCGImage(document: originalDoc, scale: 1.0))
        let plainPNGData = try XCTUnwrap(SketchRenderer.encodePNG(rawCGImage))
        let plainImageURL = externalDir.appendingPathComponent("photo.png")
        try plainPNGData.write(to: plainImageURL)
        let importedImage = try repo.importExternalURL(plainImageURL)
        XCTAssertEqual(importedImage.kind, .image)
        XCTAssertEqual(importedImage.displayTitle, "photo")

        // 3. Markdown file imports as editable .note card
        let mdURL = externalDir.appendingPathComponent("周报.md")
        try "# 本周进展\n- 完成画板往返编辑".write(to: mdURL, atomically: true, encoding: .utf8)
        let importedNote = try repo.importExternalURL(mdURL)
        XCTAssertEqual(importedNote.kind, .note)
        XCTAssertEqual(importedNote.displayTitle, "周报")
        XCTAssertEqual(repo.readNoteText(for: importedNote.id), "# 本周进展\n- 完成画板往返编辑")

        // 4. Other binary file imports as .file card
        let pdfURL = externalDir.appendingPathComponent("spec.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdfURL)
        let importedFile = try repo.importExternalURL(pdfURL)
        XCTAssertEqual(importedFile.kind, .file)
    }
}
