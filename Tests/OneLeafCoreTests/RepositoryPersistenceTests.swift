import XCTest
@testable import OneLeafCore

final class RepositoryPersistenceTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testNotePersistenceAndCursorRestorationAcrossRestart() throws {
        let repo1 = try LeafRepository(baseDirectory: tempRoot)
        let note = try repo1.createOrReuseEmptyNote(initialText: "# Launch Checklist\n- [ ] Ship v1")
        try repo1.updateNoteText(
            itemId: note.id,
            text: "# Launch Checklist\n- [ ] Ship v1\n- [x] Verify tests",
            noteState: NoteEditorState(cursorLocation: 28, selectionLength: 4)
        )
        try repo1.updateWorkspaceState { state in
            state.activeItemId = note.id
            state.isSidebarCollapsed = true
        }

        let repo2 = try LeafRepository(baseDirectory: tempRoot)
        XCTAssertEqual(repo2.workspaceState.activeItemId, note.id)
        XCTAssertTrue(repo2.workspaceState.isSidebarCollapsed)

        let restored = try XCTUnwrap(repo2.item(for: note.id))
        XCTAssertEqual(restored.autoTitle, "Launch Checklist")
        XCTAssertEqual(restored.noteState, NoteEditorState(cursorLocation: 28, selectionLength: 4))
        XCTAssertEqual(repo2.readNoteText(for: note.id), "# Launch Checklist\n- [ ] Ship v1\n- [x] Verify tests")
    }

    func testEmptyDraftReuseAndPruningPreventsBlankClutter() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)
        let n1 = try repo.createOrReuseEmptyNote()
        let n2 = try repo.createOrReuseEmptyNote()
        XCTAssertEqual(n1.id, n2.id, "Empty unpinned untitled note should be reused instead of duplicating")
        XCTAssertEqual(repo.items.count, 1)

        let filled = try repo.createOrReuseEmptyNote(initialText: "Real content")
        let pruned = try repo.pruneEmptyTransientDrafts(excluding: filled.id)
        XCTAssertEqual(pruned, [n1.id])
        XCTAssertEqual(repo.items.map { $0.id }, [filled.id])
    }

    func testSearchAcrossContentTitleFilenameAndUpdatedSort() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)

        let note1 = try repo.createOrReuseEmptyNote(initialText: "Alpha body\nContains secret-token-42")
        let note2 = try repo.createOrReuseEmptyNote(initialText: "Beta note")
        try repo.updateNoteText(itemId: note2.id, text: "Beta note updated")

        let file = tempRoot.appendingPathComponent("quarterly-report.txt")
        try "summary".write(to: file, atomically: true, encoding: .utf8)
        let fileItem = try repo.addFileOrFolder(url: file)

        let sorted = repo.sortedItems()
        XCTAssertEqual(sorted.first?.id, fileItem.id, "Most recently updated item must sort first")

        XCTAssertEqual(repo.filteredItems(query: "secret-token-42").map { $0.id }, [note1.id])
        XCTAssertEqual(repo.filteredItems(query: "quarterly-report").map { $0.id }, [fileItem.id])
        XCTAssertEqual(repo.filteredItems(query: "Beta").map { $0.id }, [note2.id])
    }

    func testCustomTitleOverridesAutoTitleAndSimpleDefaultTitles() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)

        // Simple default title for sketch without text (no timestamp clutter)
        let sketch = try repo.createSketch(document: SketchDocument(elements: [
            SketchElement(kind: .rectangle, rect: SketchRect(x: 10, y: 10, width: 60, height: 40))
        ]))
        XCTAssertEqual(sketch.displayTitle, L10n.t("kind.sketch"))

        // Simple default title for pasted image without filename
        let pngData = try XCTUnwrap(SketchRenderer.renderPNGData(document: SketchDocument(elements: [
            SketchElement(kind: .rectangle, rect: SketchRect(x: 10, y: 10, width: 40, height: 40))
        ])))
        let image = try repo.addImage(data: pngData, fileExtension: "png", originalFilename: nil)
        XCTAssertEqual(image.displayTitle, L10n.t("kind.image"))

        // Renaming sets customTitle, persists across restart, wins over autoTitle, and is searchable
        try repo.updateCustomTitle(itemId: sketch.id, title: "登录流程")
        let renamedSketch = try XCTUnwrap(repo.item(for: sketch.id))
        XCTAssertEqual(renamedSketch.displayTitle, "登录流程")
        XCTAssertEqual(repo.filteredItems(query: "登录流程").map { $0.id }, [sketch.id])

        // Updating sketch content preserves customTitle
        try repo.saveSketchDocument(itemId: sketch.id, document: SketchDocument(elements: [
            SketchElement(kind: .text, rect: SketchRect(x: 10, y: 10, width: 100, height: 30), text: "画布文字")
        ]))
        XCTAssertEqual(repo.item(for: sketch.id)?.displayTitle, "登录流程")
        XCTAssertEqual(ExportEngine.preferredExportFilename(for: try XCTUnwrap(repo.item(for: sketch.id)), repository: repo).baseName, "登录流程")

        // Clearing customTitle falls back to concise autoTitle
        try repo.updateCustomTitle(itemId: sketch.id, title: "   ")
        XCTAssertNil(repo.item(for: sketch.id)?.customTitle)
        XCTAssertEqual(repo.item(for: sketch.id)?.displayTitle, "画布文字")

        // Named empty note is not pruned as transient blank draft
        let note = try repo.createOrReuseEmptyNote()
        try repo.updateCustomTitle(itemId: note.id, title: "会议纪要")
        XCTAssertFalse(repo.isEffectivelyEmptyNote(try XCTUnwrap(repo.item(for: note.id))))

        // Restart persistence check
        let reloaded = try LeafRepository(baseDirectory: tempRoot)
        XCTAssertEqual(reloaded.item(for: note.id)?.displayTitle, "会议纪要")
    }

    func testFilterByKindAndCombinedSearch() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)

        let note = try repo.createOrReuseEmptyNote(initialText: "Roadmap draft")
        let sketch = try repo.createSketch(document: SketchDocument(elements: [
            SketchElement(kind: .text, rect: SketchRect(x: 10, y: 10, width: 120, height: 30), text: "Roadmap diagram")
        ]))
        let pngData = try XCTUnwrap(SketchRenderer.renderPNGData(document: SketchDocument(elements: [
            SketchElement(kind: .rectangle, rect: SketchRect(x: 10, y: 10, width: 40, height: 40))
        ])))
        let image = try repo.addImage(data: pngData, fileExtension: "png", originalFilename: "roadmap-shot.png")
        let fileURL = tempRoot.appendingPathComponent("roadmap-spec.pdf")
        try Data("pdf".utf8).write(to: fileURL)
        let file = try repo.addFileOrFolder(url: fileURL)

        XCTAssertEqual(Set(repo.filteredItems(kind: nil).map(\.id)), Set([note.id, sketch.id, image.id, file.id]))
        XCTAssertEqual(repo.filteredItems(kind: .note).map(\.id), [note.id])
        XCTAssertEqual(repo.filteredItems(kind: .sketch).map(\.id), [sketch.id])
        XCTAssertEqual(repo.filteredItems(kind: .image).map(\.id), [image.id])
        XCTAssertEqual(repo.filteredItems(kind: .file).map(\.id), [file.id])

        // Combined kind + query filter
        XCTAssertEqual(repo.filteredItems(query: "roadmap", kind: .sketch).map(\.id), [sketch.id])
        XCTAssertEqual(repo.filteredItems(query: "roadmap", kind: .image).map(\.id), [image.id])
        XCTAssertTrue(repo.filteredItems(query: "diagram", kind: .note).isEmpty)
    }
}
