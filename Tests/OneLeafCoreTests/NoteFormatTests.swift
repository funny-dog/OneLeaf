import XCTest
@testable import OneLeafCore

final class NoteFormatTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafNoteFormatTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testParagraphStyleDefaultsAndFontSizeClamping() {
        XCTAssertEqual(NoteParagraphStyle.title.defaultFontSize, 24)
        XCTAssertTrue(NoteParagraphStyle.title.usesBoldWeight)
        XCTAssertEqual(NoteParagraphStyle.heading.defaultFontSize, 20)
        XCTAssertTrue(NoteParagraphStyle.heading.usesSemiboldWeight)
        XCTAssertEqual(NoteParagraphStyle.subheading.defaultFontSize, 17)
        XCTAssertTrue(NoteParagraphStyle.subheading.usesSemiboldWeight)
        XCTAssertEqual(NoteParagraphStyle.body.defaultFontSize, 15)
        XCTAssertFalse(NoteParagraphStyle.body.isDefaultBold)

        XCTAssertEqual(NoteCharacterAttributes.clampFontSize(5), 10)
        XCTAssertEqual(NoteCharacterAttributes.clampFontSize(100), 48)
        XCTAssertEqual(NoteCharacterAttributes.clampFontSize(18.4), 18)
        XCTAssertEqual(NoteCharacterAttributes.clampFontSize(.nan), 15)
    }

    func testNormalizationMergesAdjacentRunsAndDropsDefaults() {
        let text = "你好 👋 World"
        let totalLen = (text as NSString).length

        let format = NoteFormatDocument.build(
            for: text,
            paragraphStyles: [
                NoteParagraphStyleRun(location: 0, length: 2, style: .title),
                NoteParagraphStyleRun(location: 2, length: 1, style: .title),
                NoteParagraphStyleRun(location: 3, length: 2, style: .body)
            ],
            characterStyles: [
                NoteCharacterStyleRun(location: 3, length: 2, attributes: NoteCharacterAttributes(isBold: true)),
                NoteCharacterStyleRun(location: 5, length: 1, attributes: NoteCharacterAttributes(isBold: true)),
                NoteCharacterStyleRun(location: 6, length: 2, attributes: NoteCharacterAttributes()),
                NoteCharacterStyleRun(location: 50, length: 5, attributes: NoteCharacterAttributes(isItalic: true))
            ]
        )

        let doc = try! XCTUnwrap(format)
        XCTAssertEqual(doc.textUTF16Length, totalLen)
        XCTAssertTrue(doc.isValid(for: text))
        XCTAssertEqual(doc.paragraphStyles, [NoteParagraphStyleRun(location: 0, length: 3, style: .title)])
        XCTAssertEqual(doc.characterStyles, [
            NoteCharacterStyleRun(location: 3, length: 3, attributes: NoteCharacterAttributes(isBold: true))
        ])

        // All defaults produce nil (pure plain text, no sidecar needed).
        let empty = NoteFormatDocument.build(
            for: text,
            paragraphStyles: [NoteParagraphStyleRun(location: 0, length: totalLen, style: .body)],
            characterStyles: [NoteCharacterStyleRun(location: 0, length: totalLen, attributes: NoteCharacterAttributes())]
        )
        XCTAssertNil(empty)
    }

    func testChineseAndEmojiUTF16PersistenceAcrossRestart() throws {
        let repo1 = try LeafRepository(baseDirectory: tempRoot)
        let text = "标题🙂\n中文与🎉混排测试"
        let ns = text as NSString
        let firstLine = ns.lineRange(for: NSRange(location: 0, length: 0))
        let emojiRange = ns.range(of: "🎉")
        XCTAssertEqual(emojiRange.length, 2, "Emoji should span 2 UTF-16 code units")

        let note = try repo1.createNote(initialText: text)
        let format = try XCTUnwrap(NoteFormatDocument.build(
            for: text,
            paragraphStyles: [NoteParagraphStyleRun(location: firstLine.location, length: firstLine.length, style: .title)],
            characterStyles: [
                NoteCharacterStyleRun(
                    location: emojiRange.location,
                    length: emojiRange.length,
                    attributes: NoteCharacterAttributes(fontSize: 28, isBold: true, isItalic: true, isUnderline: true, isStrikethrough: true)
                )
            ]
        ))

        // Save format change without changing text.
        try repo1.updateNoteText(
            itemId: note.id,
            text: text,
            format: format,
            noteState: NoteEditorState(cursorLocation: emojiRange.location, selectionLength: emojiRange.length)
        )

        // Reload fresh repository to simulate app restart.
        let repo2 = try LeafRepository(baseDirectory: tempRoot)
        let loaded = repo2.readNoteContentResult(for: note.id)
        guard case .loaded(let content) = loaded else {
            return XCTFail("Expected loaded note content")
        }
        XCTAssertEqual(content.text, text)
        XCTAssertEqual(content.format, format)
        XCTAssertEqual(repo2.cachedNoteFormat(for: note.id), format)

        // Underlying .txt file remains pure UTF-8 with no Markdown/HTML markers inserted.
        let txtURL = repo2.layout.url(forRelativePath: try XCTUnwrap(note.managedRelativePath))
        XCTAssertEqual(try String(contentsOf: txtURL, encoding: .utf8), text)

        // Clearing format removes sidecar file cleanly.
        try repo2.updateNoteText(itemId: note.id, text: text, format: nil)
        let formatURL = repo2.layout.url(forRelativePath: LeafStorageLayout.noteFormatRelativePath(for: try XCTUnwrap(note.managedRelativePath)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: formatURL.path))
        XCTAssertNil(repo2.cachedNoteFormat(for: note.id))
    }

    func testCorruptedOrMismatchedFormatFallsBackToPlainText() throws {
        let repo1 = try LeafRepository(baseDirectory: tempRoot)
        let text = "Keep this intact\nSecond line"
        let note = try repo1.createNote(initialText: text)
        let format = try XCTUnwrap(NoteFormatDocument.build(
            for: text,
            paragraphStyles: [NoteParagraphStyleRun(location: 0, length: 17, style: .heading)],
            characterStyles: []
        ))
        try repo1.updateNoteText(itemId: note.id, text: text, format: format)

        let rel = try XCTUnwrap(note.managedRelativePath)
        let formatURL = repo1.layout.url(forRelativePath: LeafStorageLayout.noteFormatRelativePath(for: rel))
        let txtURL = repo1.layout.url(forRelativePath: rel)

        // Case 1: Corrupted JSON sidecar.
        try Data("{BROKEN_FORMAT".utf8).write(to: formatURL)
        let reloaded1 = try LeafRepository(baseDirectory: tempRoot)
        guard case .loaded(let c1) = reloaded1.readNoteContentResult(for: note.id) else {
            return XCTFail("Expected plain text recovery on corrupted format JSON")
        }
        XCTAssertEqual(c1.text, text)
        XCTAssertNil(c1.format)

        // Case 2: Valid format JSON but external edit modified the .txt file.
        try repo1.updateNoteText(itemId: note.id, text: text, format: format)
        let externallyEdited = "Externally changed text!"
        try externallyEdited.write(to: txtURL, atomically: true, encoding: .utf8)
        let reloaded2 = try LeafRepository(baseDirectory: tempRoot)
        guard case .loaded(let c2) = reloaded2.readNoteContentResult(for: note.id) else {
            return XCTFail("Expected plain text recovery on mismatched text hash")
        }
        XCTAssertEqual(c2.text, externallyEdited)
        XCTAssertNil(c2.format)

        // Case 3: Deleting note cleans up sidecar format file as well.
        try reloaded2.deleteItems(ids: [note.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: formatURL.path))
    }

    func testLegacyPlainTextNoteLoadsWithoutMigration() throws {
        let repo = try LeafRepository(baseDirectory: tempRoot)
        let note = try repo.createNote(initialText: "# Legacy\n- [ ] Task")
        guard case .loaded(let content) = repo.readNoteContentResult(for: note.id) else {
            return XCTFail("Expected loaded legacy note")
        }
        XCTAssertEqual(content.text, "# Legacy\n- [ ] Task")
        XCTAssertNil(content.format)
    }

    func testListDetectionAndToggleConversions() {
        let plain = "First\nSecond"
        XCTAssertNil(MarkdownAssist.currentListKind(in: plain, selectedRange: NSRange(location: 0, length: 0)))

        // Convert multi-line selection to bullet list.
        let bulletRes = MarkdownAssist.toggleList(kind: .bullet, in: plain, selectedRange: NSRange(location: 0, length: (plain as NSString).length))
        XCTAssertEqual(bulletRes.replacementText, "- First\n- Second")
        XCTAssertEqual(
            MarkdownAssist.currentListKind(in: bulletRes.replacementText, selectedRange: NSRange(location: 0, length: (bulletRes.replacementText as NSString).length)),
            .bullet
        )

        // Convert bullet list to ordered list.
        let orderedRes = MarkdownAssist.toggleList(kind: .ordered, in: bulletRes.replacementText, selectedRange: NSRange(location: 0, length: (bulletRes.replacementText as NSString).length))
        XCTAssertEqual(orderedRes.replacementText, "1. First\n2. Second")
        XCTAssertEqual(
            MarkdownAssist.currentListKind(in: orderedRes.replacementText, selectedRange: NSRange(location: 0, length: 3)),
            .ordered
        )

        // Convert ordered list to checklist.
        let checkRes = MarkdownAssist.toggleList(kind: .checklist, in: orderedRes.replacementText, selectedRange: NSRange(location: 0, length: (orderedRes.replacementText as NSString).length))
        XCTAssertEqual(checkRes.replacementText, "- [ ] First\n- [ ] Second")
        XCTAssertEqual(
            MarkdownAssist.currentListKind(in: checkRes.replacementText, selectedRange: NSRange(location: 0, length: 6)),
            .checklist
        )

        // Toggle same kind again removes list prefixes.
        let clearedRes = MarkdownAssist.toggleList(kind: .checklist, in: checkRes.replacementText, selectedRange: NSRange(location: 0, length: (checkRes.replacementText as NSString).length))
        XCTAssertEqual(clearedRes.replacementText, "First\nSecond")
    }

    func testSaveSchedulerPreservesFormatOnFormatOnlyEdit() {
        let itemId = UUID()
        let text = "Only format changed"
        let format = NoteFormatDocument.build(
            for: text,
            paragraphStyles: [NoteParagraphStyleRun(location: 0, length: (text as NSString).length, style: .title)],
            characterStyles: []
        )
        var captured: NoteSaveScheduler.PendingSave?
        let scheduler = NoteSaveScheduler(delay: 0.05, queue: .main) { entry in
            captured = entry
            return true
        }
        scheduler.schedule(itemId: itemId, text: text, format: format, noteState: NoteEditorState(cursorLocation: 4))
        XCTAssertTrue(scheduler.flushAll())
        XCTAssertEqual(captured?.text, text)
        XCTAssertEqual(captured?.format, format)
    }

    func testFormatAndTextLocalizationKeysExist() {
        let keys = [
            "action.format_text",
            "format.title",
            "format.heading",
            "format.subheading",
            "format.body",
            "format.bold",
            "format.italic",
            "format.underline",
            "format.strikethrough",
            "format.bullet_list",
            "format.ordered_list",
            "format.checklist",
            "format.font_size",
            "format.decrease_size",
            "format.increase_size",
            "format.size_pt"
        ]
        for key in keys {
            XCTAssertNotEqual(L10n.t(key), key, "Missing localization for \(key)")
        }
    }
}
