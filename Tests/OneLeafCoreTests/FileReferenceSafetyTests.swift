import XCTest
@testable import OneLeafCore

final class FileReferenceSafetyTests: XCTestCase {
    private var tempRoot: URL!
    private var appDir: URL!
    private var externalDir: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafRefTest-\(UUID().uuidString)", isDirectory: true)
        appDir = tempRoot.appendingPathComponent("AppData", isDirectory: true)
        externalDir = tempRoot.appendingPathComponent("ExternalUserFiles", isDirectory: true)
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testImportCopiesFileAndDeletionNeverDeletesOriginal() throws {
        let repo = try LeafRepository(baseDirectory: appDir)
        let origFile = externalDir.appendingPathComponent("important-contract.txt")
        try "DO NOT DELETE".write(to: origFile, atomically: true, encoding: .utf8)

        let item = try repo.addFileOrFolder(url: origFile)
        let rel = try XCTUnwrap(item.managedRelativePath)
        let copy = LeafStorageLayout(baseDirectory: appDir).url(forRelativePath: rel)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(repo.fileStatus(for: item).isAvailable)

        // Source removal does not affect the managed copy
        try FileManager.default.removeItem(at: origFile)
        XCTAssertTrue(repo.fileStatus(for: item).isAvailable)

        try repo.deleteItems(ids: [item.id])
        XCTAssertTrue(repo.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path))
    }

    func testImportFolderAndOversizeRejected() throws {
        let repo = try LeafRepository(baseDirectory: appDir)
        let dir = externalDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: dir.appendingPathComponent("a.txt"))
        let item = try repo.addFileOrFolder(url: dir)
        XCTAssertEqual(item.kind, .file)

        let big = externalDir.appendingPathComponent("big.bin")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let h = try FileHandle(forWritingTo: big)
        try h.truncate(atOffset: UInt64(LeafRepository.maxImportBytes) + 1)
        try h.close()
        XCTAssertThrowsError(try repo.addFileOrFolder(url: big))
        XCTAssertEqual(repo.items.count, 1)
    }

    func testPathContainmentBlocksExternalAndTraversalPaths() throws {
        let layout = LeafStorageLayout(baseDirectory: appDir)
        try layout.ensureDirectoriesExist()

        let inside = layout.notesDirectory.appendingPathComponent("test.txt")
        XCTAssertTrue(layout.isPathStrictlyInsideManagedStorage(inside))
        XCTAssertFalse(layout.isPathStrictlyInsideManagedStorage(appDir))
        XCTAssertFalse(layout.isPathStrictlyInsideManagedStorage(externalDir.appendingPathComponent("a.txt")))

        let traversal = layout.baseDirectory.appendingPathComponent("../ExternalUserFiles/escape.txt")
        XCTAssertFalse(layout.isPathStrictlyInsideManagedStorage(traversal))
    }
}
