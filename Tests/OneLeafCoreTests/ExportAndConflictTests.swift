import XCTest
@testable import OneLeafCore

final class ExportAndConflictTests: XCTestCase {
    private var tempRoot: URL!
    private var appDir: URL!
    private var exportDir: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafExportTest-\(UUID().uuidString)", isDirectory: true)
        appDir = tempRoot.appendingPathComponent("AppData", isDirectory: true)
        exportDir = tempRoot.appendingPathComponent("ExportDest", isDirectory: true)
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testDuplicateFilenameSafeNumberingNeverOverwrites() throws {
        let repo = try LeafRepository(baseDirectory: appDir)
        let note = try repo.createOrReuseEmptyNote(initialText: "# Meeting Notes\nAction items")

        let first = try ExportEngine.exportItem(note, to: exportDir, repository: repo)
        let second = try ExportEngine.exportItem(note, to: exportDir, repository: repo)
        let third = try ExportEngine.exportItem(note, to: exportDir, repository: repo)

        XCTAssertEqual(first.lastPathComponent, "Meeting Notes.md")
        XCTAssertEqual(second.lastPathComponent, "Meeting Notes (2).md")
        XCTAssertEqual(third.lastPathComponent, "Meeting Notes (3).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))
    }

    func testExportAllItemKindsUsesCopySemantics() throws {
        let repo = try LeafRepository(baseDirectory: appDir)
        let externalFile = tempRoot.appendingPathComponent("brief.txt")
        try "external brief".write(to: externalFile, atomically: true, encoding: .utf8)

        let note = try repo.createOrReuseEmptyNote(initialText: "Plain note content")
        let sketch = try repo.createSketch(document: SketchDocument(elements: [
            SketchElement(kind: .rectangle, colorHex: "#2563EB", lineWidth: 3, rect: SketchRect(x: 20, y: 20, width: 100, height: 80))
        ]), defaultTitle: "Wireframe")
        let fileCard = try repo.addFileOrFolder(url: externalFile)

        let noteURL = try ExportEngine.exportItem(note, to: exportDir, repository: repo)
        let sketchURL = try ExportEngine.exportItem(sketch, to: exportDir, repository: repo)
        let fileURL = try ExportEngine.exportItem(fileCard, to: exportDir, repository: repo)

        XCTAssertEqual(noteURL.lastPathComponent, "Plain note content.txt")
        XCTAssertEqual(sketchURL.lastPathComponent, "Wireframe.png")
        XCTAssertEqual(fileURL.lastPathComponent, "brief.txt")

        // Copy semantics: external original and in-app cards remain completely intact
        XCTAssertTrue(FileManager.default.fileExists(atPath: externalFile.path))
        XCTAssertEqual(repo.items.count, 3)
    }

    func testSanitizeFilenameStripsForbiddenCharacters() {
        XCTAssertEqual(ExportEngine.sanitizeFilename("a/b:c\\d\ne"), "a-b-c-d-e")
        XCTAssertEqual(ExportEngine.sanitizeFilename("...hidden"), "hidden")
        XCTAssertEqual(ExportEngine.sanitizeFilename("   "), "Untitled")
    }
}
