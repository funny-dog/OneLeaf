import XCTest
@testable import OneLeafCore

final class DataSafetyRegressionTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafSafetyRegression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testCorruptedSketchAndMissingNoteAreNotPrunedOrReusedOrExportedEmpty() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot.appendingPathComponent("corrupt_test", isDirectory: true))
        let note = try repo.createOrReuseEmptyNote(initialText: "Important text")
        let sketch = try repo.createSketch(document: SketchDocument(elements: [
            SketchElement(kind: .rectangle, rect: SketchRect(x: 10, y: 10, width: 50, height: 50))
        ]))
        let realEmptyNote = try repo.createOrReuseEmptyNote(initialText: "")

        let noteURL = repo.layout.url(forRelativePath: try XCTUnwrap(note.managedRelativePath))
        let sketchURL = repo.layout.url(forRelativePath: try XCTUnwrap(sketch.managedRelativePath))
        try FileManager.default.removeItem(at: noteURL)
        try Data("{CORRUPTED_JSON".utf8).write(to: sketchURL)

        let reloaded = try LeafRepository(baseDirectory: repo.layout.baseDirectory)

        if case .missing = reloaded.readNoteTextResult(for: note.id) {
            // Expected
        } else {
            XCTFail("Expected .missing for deleted note file")
        }

        if case .unreadable = reloaded.loadSketchDocumentResult(for: sketch.id) {
            // Expected
        } else {
            XCTFail("Expected .unreadable for corrupted sketch JSON")
        }

        XCTAssertFalse(reloaded.isEffectivelyEmptyNote(try XCTUnwrap(reloaded.item(for: note.id))))
        XCTAssertFalse(reloaded.isEffectivelyEmptySketch(try XCTUnwrap(reloaded.item(for: sketch.id))))
        XCTAssertTrue(reloaded.isEffectivelyEmptyNote(try XCTUnwrap(reloaded.item(for: realEmptyNote.id))))

        // Pruning MUST remove ONLY the genuinely empty note and keep BOTH damaged items intact
        let pruned = try reloaded.pruneEmptyTransientDrafts(excluding: nil)
        XCTAssertEqual(pruned, [realEmptyNote.id])
        XCTAssertNotNil(reloaded.item(for: note.id))
        XCTAssertNotNil(reloaded.item(for: sketch.id))
        XCTAssertEqual(try Data(contentsOf: sketchURL), Data("{CORRUPTED_JSON".utf8))

        // Exporting damaged note/sketch MUST throw rather than silently writing empty files
        let outDir = tempRoot.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ExportEngine.materializeItem(try XCTUnwrap(reloaded.item(for: note.id)), toExactURL: outDir.appendingPathComponent("n.txt"), repository: reloaded))
        XCTAssertThrowsError(try ExportEngine.materializeItem(try XCTUnwrap(reloaded.item(for: sketch.id)), toExactURL: outDir.appendingPathComponent("s.png"), repository: reloaded))
    }

    func testNoteSaveSchedulerFlushRunsOnceAndNeverOverwritesNewerEdit() {
        let itemId = UUID()
        var committed: [NoteSaveScheduler.PendingSave] = []
        let scheduler = NoteSaveScheduler(delay: 0.08, queue: .main) { entry in
            committed.append(entry)
            return true
        }

        scheduler.schedule(itemId: itemId, text: "first", noteState: NoteEditorState(cursorLocation: 5))
        XCTAssertTrue(scheduler.flushAll())
        XCTAssertEqual(committed.map(\.text), ["first"])

        scheduler.schedule(itemId: itemId, text: "second", noteState: NoteEditorState(cursorLocation: 6))

        let exp = expectation(description: "wait past debounce window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        XCTAssertEqual(committed.map(\.text), ["first", "second"])
        XCTAssertEqual(committed.last?.noteState.cursorLocation, 6)
    }

    func testNoteSaveSchedulerRetainsFailedSaveAndCommitsOnRetry() {
        let itemId = UUID()
        var shouldFail = true
        var committed: [String] = []
        let scheduler = NoteSaveScheduler(delay: 0.05, queue: .main) { entry in
            if shouldFail { return false }
            committed.append(entry.text)
            return true
        }

        scheduler.schedule(itemId: itemId, text: "unsaved draft v1", noteState: NoteEditorState(cursorLocation: 10))
        XCTAssertFalse(scheduler.flushAll())
        XCTAssertTrue(scheduler.hasPendingSaves)
        XCTAssertEqual(scheduler.pendingSave(for: itemId)?.text, "unsaved draft v1")
        XCTAssertTrue(committed.isEmpty)

        scheduler.retainFailedSave(itemId: itemId, text: "unsaved draft v2", noteState: NoteEditorState(cursorLocation: 16))
        XCTAssertEqual(scheduler.pendingSave(for: itemId)?.text, "unsaved draft v2")

        shouldFail = false
        XCTAssertTrue(scheduler.flushAll())
        XCTAssertFalse(scheduler.hasPendingSaves)
        XCTAssertEqual(committed, ["unsaved draft v2"])
    }

    func testLegacyManifestWithRemovedFieldsDecodesCleanly() throws {
        let legacyDir = tempRoot.appendingPathComponent("legacy_compat", isDirectory: true)
        let layout = LeafStorageLayout(baseDirectory: legacyDir)
        try layout.ensureDirectoriesExist()

        let noteId = UUID()
        try "Legacy note body".write(
            to: layout.notesDirectory.appendingPathComponent("\(noteId.uuidString).txt"),
            atomically: true,
            encoding: .utf8
        )

        let legacyFolderId = UUID()
        let legacyLinkId = UUID()
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "groups": [{ "id": "\(UUID().uuidString)", "name": "Old Group", "createdAt": "2025-01-01T00:00:00Z", "updatedAt": "2025-01-01T00:00:00Z" }],
          "items": [{
            "id": "\(noteId.uuidString)",
            "kind": "note",
            "customTitle": "Old Custom",
            "autoTitle": "Legacy note body",
            "summary": "",
            "createdAt": "2025-01-01T00:00:00Z",
            "updatedAt": "2025-01-01T00:00:00Z",
            "isPinned": true,
            "groupId": "\(UUID().uuidString)",
            "storageMode": "managedCopy",
            "managedRelativePath": "Notes/\(noteId.uuidString).txt"
          }, {
            "id": "\(legacyFolderId.uuidString)",
            "kind": "folder",
            "autoTitle": "Legacy Folder",
            "summary": "",
            "createdAt": "2025-01-01T00:00:00Z",
            "updatedAt": "2025-01-01T00:00:00Z"
          }, {
            "id": "\(legacyLinkId.uuidString)",
            "kind": "link",
            "autoTitle": "Old Link",
            "summary": "https://example.com",
            "urlString": "https://example.com",
            "createdAt": "2025-01-01T00:00:00Z",
            "updatedAt": "2025-01-01T00:00:00Z"
          }],
          "settings": {
            "toggleMainShortcut": { "keyCode": 49, "modifiers": 2048 },
            "expirationPolicy": "days30",
            "edgeShelfPlacement": "right",
            "hideEdgeShelfInFullscreen": true,
            "language": "zhHans",
            "defaultNoteExportFormat": "markdown",
            "floatMainWindowOnTop": false
          },
          "workspaceState": {
            "activeItemId": "\(noteId.uuidString)",
            "isSidebarCollapsed": false
          }
        }
        """
        try Data(legacyJSON.utf8).write(to: layout.manifestURL)

        let repo = try LeafRepository(baseDirectory: legacyDir)
        XCTAssertEqual(repo.items.count, 2)
        XCTAssertEqual(repo.item(for: legacyFolderId)?.kind, .file)
        XCTAssertNil(repo.item(for: legacyLinkId))
        XCTAssertEqual(repo.readNoteText(for: noteId), "Legacy note body")
        XCTAssertEqual(repo.settings.toggleMainShortcut, .defaultToggleMain)
        XCTAssertFalse(repo.settings.automaticallyCheckAndInstallUpdates)
    }

    func testKeyShortcutValidationAndFunctionKeyNames() {
        // Standalone F1-F20 function keys are valid global shortcuts and have display names
        let functionKeySamples: [(UInt32, String)] = [
            (122, "F1"), (96, "F5"), (109, "F10"), (111, "F12"),
            (105, "F13"), (106, "F16"), (64, "F17"), (90, "F20")
        ]
        for (code, expectedName) in functionKeySamples {
            XCTAssertTrue(KeyShortcut.isFunctionKey(code))
            XCTAssertTrue(KeyShortcut.isValidGlobalShortcut(keyCode: code, modifiers: 0))
            XCTAssertTrue(KeyShortcut.isValidGlobalShortcut(keyCode: code, modifiers: 512)) // Shift + F*
            XCTAssertEqual(KeyShortcut.keyCodeName(code), expectedName)
            XCTAssertEqual(KeyShortcut(keyCode: code, modifiers: 0).displayString, expectedName)
        }

        // Regular keys require Command, Option, or Control (Shift alone is rejected)
        XCTAssertFalse(KeyShortcut.isFunctionKey(49)) // Space
        XCTAssertFalse(KeyShortcut.isValidGlobalShortcut(keyCode: 49, modifiers: 0))
        XCTAssertFalse(KeyShortcut.isValidGlobalShortcut(keyCode: 49, modifiers: 512)) // Shift only
        XCTAssertFalse(KeyShortcut.isValidGlobalShortcut(keyCode: 0, modifiers: 0))   // A
        XCTAssertTrue(KeyShortcut.isValidGlobalShortcut(keyCode: 49, modifiers: 2048)) // Option + Space
        XCTAssertTrue(KeyShortcut.isValidGlobalShortcut(keyCode: 0, modifiers: 256))   // Command + A
        XCTAssertTrue(KeyShortcut.isValidGlobalShortcut(keyCode: 0, modifiers: 4096))  // Control + A
    }
}
