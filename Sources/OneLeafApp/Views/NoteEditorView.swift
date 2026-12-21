import SwiftUI
import AppKit
import OneLeafCore

extension NSAttributedString.Key {
    static let oneLeafParagraphStyle = NSAttributedString.Key("oneLeaf.paragraphStyle")
    static let oneLeafFontSize = NSAttributedString.Key("oneLeaf.fontSize")
    static let oneLeafBold = NSAttributedString.Key("oneLeaf.bold")
    static let oneLeafItalic = NSAttributedString.Key("oneLeaf.italic")
    static let oneLeafUnderline = NSAttributedString.Key("oneLeaf.underline")
    static let oneLeafStrikethrough = NSAttributedString.Key("oneLeaf.strikethrough")

    static let oneLeafAllSemanticKeys: [NSAttributedString.Key] = [
        .oneLeafParagraphStyle,
        .oneLeafFontSize,
        .oneLeafBold,
        .oneLeafItalic,
        .oneLeafUnderline,
        .oneLeafStrikethrough
    ]

    static let oneLeafCharSemanticKeys: [NSAttributedString.Key] = [
        .oneLeafFontSize,
        .oneLeafBold,
        .oneLeafItalic,
        .oneLeafUnderline,
        .oneLeafStrikethrough
    ]
}

public struct NoteEditorContainerView: View {
    @ObservedObject public var appState: AppState
    public let item: LeafItem

    public init(appState: AppState, item: LeafItem) {
        self.appState = appState
        self.item = item
    }

    public var body: some View {
        let loadResult = appState.noteContentResult(for: item.id)

        switch loadResult {
        case .loaded(let diskContent):
            let pending = appState.pendingNoteSave(for: item.id)
            let text = pending?.text ?? diskContent.text
            let format = pending != nil ? pending?.format : diskContent.format
            NativeNoteEditorView(
                itemId: item.id,
                initialText: text,
                initialFormat: format,
                committedText: diskContent.text,
                committedFormat: diskContent.format,
                initialState: pending?.noteState ?? item.noteState ?? NoteEditorState(),
                placeholder: appState.t("note.placeholder"),
                formatController: appState.noteFormatController,
                isDirty: { currentText, currentFormat in
                    appState.isNoteDirty(itemId: item.id, currentText: currentText, currentFormat: currentFormat)
                },
                onContentChanged: { newText, newFormat, noteState in
                    appState.updateNoteText(itemId: item.id, text: newText, format: newFormat, noteState: noteState)
                },
                onImmediateCommit: { newText, newFormat, noteState in
                    appState.saveNoteImmediately(itemId: item.id, text: newText, format: newFormat, noteState: noteState)
                },
                onSelectionChanged: { noteState in
                    appState.updateNoteCursorOnly(itemId: item.id, noteState: noteState)
                },
                onInterceptNonTextPasteboard: { pb in
                    _ = appState.ingestPasteboard(pb, whileEditingNoteId: item.id)
                }
            )
            .background(OL.paper)

        case .missing(let path), .unreadable(let path, _):
            UnavailableEditor(appState: appState, item: item, path: path)
        }
    }
}

private struct NativeNoteEditorView: NSViewRepresentable {
    let itemId: UUID
    let initialText: String
    let initialFormat: NoteFormatDocument?
    let committedText: String
    let committedFormat: NoteFormatDocument?
    let initialState: NoteEditorState
    let placeholder: String
    let formatController: NoteFormatController
    let isDirty: (String, NoteFormatDocument?) -> Bool
    let onContentChanged: (String, NoteFormatDocument?, NoteEditorState) -> Void
    let onImmediateCommit: (String, NoteFormatDocument?, NoteEditorState) -> Bool
    let onSelectionChanged: (NoteEditorState) -> Void
    let onInterceptNonTextPasteboard: (NSPasteboard) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = LeafTextView()
        textView.delegate = context.coordinator
        // Keep isRichText enabled so NSTextStorage can hold per-run font sizes and semantic attributes.
        // External rich-text/HTML/RTF/attachment paste & copy remain strictly blocked inside LeafTextView.
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.usesInspectorBar = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 26, height: 22)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.font = LeafTextView.baseFont
        textView.textColor = .labelColor
        textView.insertionPointColor = NSColor(OL.accent)
        textView.linkTextAttributes = [
            .foregroundColor: NSColor(OL.accent),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        textView.onInterceptPasteboard = { pb in
            context.coordinator.parent.onInterceptNonTextPasteboard(pb)
        }
        textView.onContentProgrammaticallyChanged = { [weak textView] in
            guard let tv = textView else { return }
            context.coordinator.notifyChange(from: tv)
        }
        textView.onFormatStateChanged = { [weak coordinator = context.coordinator] state in
            guard let coordinator, let id = coordinator.loadedItemId else { return }
            let controller = coordinator.parent.formatController
            DispatchQueue.main.async {
                controller.updateState(state, for: id)
            }
        }

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.loadItem(
            id: itemId,
            text: initialText,
            format: initialFormat,
            committedText: committedText,
            committedFormat: committedFormat,
            state: initialState
        )
        context.coordinator.registerObservers()
        context.coordinator.bindFormatController()

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.placeholderText = placeholder
        context.coordinator.bindFormatController()

        if context.coordinator.loadedItemId != itemId {
            context.coordinator.loadItem(
                id: itemId,
                text: initialText,
                format: initialFormat,
                committedText: committedText,
                committedFormat: committedFormat,
                state: initialState
            )
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.unbindFormatController()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeNoteEditorView
        weak var textView: LeafTextView?
        var loadedItemId: UUID?
        private var isApplyingProgrammaticChange = false
        private var lastCommittedText: String = ""
        private var lastCommittedFormat: NoteFormatDocument?
        private var lastSelectedRange: NSRange = NSRange(location: 0, length: 0)
        private var commitObserver: NSObjectProtocol?
        private var undoObserver: NSObjectProtocol?
        private var redoObserver: NSObjectProtocol?

        init(_ parent: NativeNoteEditorView) {
            self.parent = parent
        }

        deinit {
            if let obs = commitObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = undoObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = redoObserver { NotificationCenter.default.removeObserver(obs) }
        }

        @MainActor
        func bindFormatController() {
            let controller = parent.formatController
            controller.onApplyCommand = { [weak self] targetId, command in
                guard let self, targetId == self.loadedItemId, let tv = self.textView else { return }
                tv.applyFormatCommand(command)
            }
            controller.onRestoreFocus = { [weak self] targetId in
                guard let self, targetId == self.loadedItemId, let tv = self.textView else { return }
                tv.window?.makeFirstResponder(tv)
            }
        }

        func unbindFormatController() {
            if let id = loadedItemId {
                let controller = parent.formatController
                DispatchQueue.main.async {
                    controller.unbind(itemId: id)
                }
            }
        }

        func registerObservers() {
            commitObserver = NotificationCenter.default.addObserver(
                forName: .oneLeafCommitActiveEditors,
                object: nil,
                queue: nil
            ) { [weak self] notif in
                guard let self = self, let tv = self.textView else { return }
                let context = notif.object as? EditorCommitContext
                let currentText = tv.string
                let currentFormat = tv.extractFormatDocument()
                let textChanged = currentText != self.lastCommittedText
                let formatChanged = !NoteFormatDocument.semanticallyEqual(currentFormat, self.lastCommittedFormat)
                guard textChanged || formatChanged || self.parent.isDirty(currentText, currentFormat) else { return }
                let range = tv.selectedRange()
                let saved = self.parent.onImmediateCommit(
                    currentText,
                    currentFormat,
                    NoteEditorState(cursorLocation: range.location, selectionLength: range.length)
                )
                if saved {
                    self.lastCommittedText = currentText
                    self.lastCommittedFormat = currentFormat
                } else {
                    context?.allSucceeded = false
                    context?.failedNoteItemIds.insert(self.parent.itemId)
                }
            }

            undoObserver = NotificationCenter.default.addObserver(
                forName: .NSUndoManagerDidUndoChange,
                object: nil,
                queue: .main
            ) { [weak self] notif in
                self?.handleUndoRedoNotification(notif)
            }

            redoObserver = NotificationCenter.default.addObserver(
                forName: .NSUndoManagerDidRedoChange,
                object: nil,
                queue: .main
            ) { [weak self] notif in
                self?.handleUndoRedoNotification(notif)
            }
        }

        private func handleUndoRedoNotification(_ notif: Notification) {
            guard !isApplyingProgrammaticChange,
                  let tv = textView,
                  let um = notif.object as? UndoManager,
                  um === tv.undoManager else { return }
            tv.applyLightweightMarkdownStyling()
            tv.notifyFormatStateChanged()
            notifyChange(from: tv)
        }

        func loadItem(
            id: UUID,
            text: String,
            format: NoteFormatDocument?,
            committedText: String,
            committedFormat: NoteFormatDocument?,
            state: NoteEditorState
        ) {
            guard let tv = textView else { return }
            isApplyingProgrammaticChange = true
            loadedItemId = id
            lastCommittedText = committedText
            lastCommittedFormat = committedFormat
            tv.undoManager?.removeAllActions()
            tv.loadPlainText(text, format: format)

            let length = (text as NSString).length
            let loc = max(0, min(state.cursorLocation, length))
            let selLen = max(0, min(state.selectionLength, length - loc))
            let targetRange = NSRange(location: loc, length: selLen)
            tv.setSelectedRange(targetRange)
            lastSelectedRange = targetRange
            tv.syncTypingAttributesFromSelection()
            tv.scrollRangeToVisible(targetRange)
            tv.needsDisplay = true

            let snapshot = tv.currentFormatState()
            let controller = parent.formatController
            DispatchQueue.main.async {
                controller.bind(itemId: id, initialState: snapshot)
            }
            isApplyingProgrammaticChange = false
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let tv = textView else { return }
            if tv.hasMarkedText() {
                return
            }
            notifyChange(from: tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let tv = textView else { return }
            let range = tv.selectedRange()
            if range != lastSelectedRange {
                lastSelectedRange = range
                tv.syncTypingAttributesFromSelection()
            }
            parent.onSelectionChanged(NoteEditorState(cursorLocation: range.location, selectionLength: range.length))
            tv.notifyFormatStateChanged()
        }

        func notifyChange(from tv: LeafTextView) {
            guard !tv.hasMarkedText() else { return }
            tv.applyLightweightMarkdownStyling()
            let range = tv.selectedRange()
            lastSelectedRange = range
            tv.notifyFormatStateChanged()
            let format = tv.extractFormatDocument()
            parent.onContentChanged(
                tv.string,
                format,
                NoteEditorState(cursorLocation: range.location, selectionLength: range.length)
            )
        }
    }
}

final class LeafTextView: NSTextView {
    static let baseFont = NSFont.systemFont(ofSize: CGFloat(NoteParagraphStyle.body.defaultFontSize), weight: .regular)
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 13.0, weight: .regular)

    var placeholderText: String = "" {
        didSet { needsDisplay = true }
    }
    var onInterceptPasteboard: ((NSPasteboard) -> Void)?
    var onContentProgrammaticallyChanged: (() -> Void)?
    var onFormatStateChanged: ((NoteFormatState) -> Void)?

    private var isRestoringUndo = false

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    convenience init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(containerSize: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        self.init(frame: .zero, textContainer: container)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.baseFont,
                .foregroundColor: NSColor.secondaryLabelColor
            ]
            let inset = textContainerInset
            let rect = NSRect(
                x: inset.width + 2,
                y: inset.height,
                width: max(0, bounds.width - inset.width * 2),
                height: 28
            )
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    // MARK: - Plain Text Safety Boundary

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    /// Always copy RAW plain text without introducing rich-text or link formatting.
    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else { return }
        let selected = (string as NSString).substring(with: range)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(selected, forType: .string)
    }

    override func cut(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else { return }
        copy(sender)
        delete(sender)
    }

    private static let legacyStringPasteboardType = NSPasteboard.PasteboardType("NSStringPboardType")

    /// Intercept pasted images or file URLs -> create independent inbox cards without interrupting text editing.
    /// Text pastes always strip external RTF/HTML/font/attachment styling.
    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let hasFileURLs = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false
        let hasImage = pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
        let hasPlainText = (pb.string(forType: .string)?.isEmpty == false)

        if hasFileURLs || (hasImage && !hasPlainText) {
            onInterceptPasteboard?(pb)
            return
        }
        pasteAsPlainText(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        let pb = NSPasteboard.general
        guard let text = Self.extractPlainText(from: pb, includeURLFallback: true) else { return }
        _ = insertPlainText(text)
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        // AppKit's NSTextView paste/drag pipeline uses legacy "NSStringPboardType" alongside ".string".
        guard type == .string || type == Self.legacyStringPasteboardType else { return false }
        guard let text = Self.extractPlainText(from: pboard, includeURLFallback: false) else { return false }
        return insertPlainText(text)
    }

    private static func extractPlainText(from pb: NSPasteboard, includeURLFallback: Bool) -> String? {
        if let str = pb.string(forType: .string), !str.isEmpty {
            return str
        }
        if let legacy = pb.string(forType: legacyStringPasteboardType), !legacy.isEmpty {
            return legacy
        }
        if includeURLFallback, let urlStr = pb.string(forType: .URL), !urlStr.isEmpty {
            return urlStr
        }
        return nil
    }

    private func insertPlainText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: text) else { return false }
        replaceCharacters(in: range, with: text)
        didChangeText()
        scrollRangeToVisible(selectedRange())
        return true
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL {
            NSWorkspace.shared.open(url)
            return
        }
        if let str = link as? String, let url = URL(string: str) {
            NSWorkspace.shared.open(url)
            return
        }
        super.clicked(onLink: link, at: charIndex)
    }

    /// Click directly on `- [ ]` or `- [x]` checkbox marker to toggle completion state.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
           !hasMarkedText(),
           let charIdx = clickedCharacterIndex(for: event) {
            let nsText = string as NSString
            if charIdx < nsText.length {
                let lineRange = nsText.lineRange(for: NSRange(location: charIdx, length: 0))
                let lineStr = nsText.substring(with: lineRange)
                let localRange = NSRange(location: 0, length: (lineStr as NSString).length)
                let match = Self.openTaskRegex.firstMatch(in: lineStr, range: localRange)
                    ?? Self.doneTaskRegex.firstMatch(in: lineStr, range: localRange)
                if let match = match {
                    let markerEnd = lineRange.location + match.range.length
                    if charIdx >= lineRange.location && charIdx < markerEnd {
                        toggleChecklist(at: lineRange.location)
                        return
                    }
                }
            }
        }
        super.mouseDown(with: event)
    }

    private func clickedCharacterIndex(for event: NSEvent) -> Int? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let localPoint = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: localPoint.x - origin.x, y: localPoint.y - origin.y)
        var fraction: CGFloat = 0
        let glyphIdx = lm.glyphIndex(for: containerPoint, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -4, dy: -2).contains(containerPoint) else { return nil }
        return lm.characterIndexForGlyph(at: glyphIdx)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if DragOutHelper.shared.isInternalDragActive {
            return []
        }
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return .copy
        }
        if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if DragOutHelper.shared.isInternalDragActive {
            return false
        }
        let pb = sender.draggingPasteboard
        let hasFiles = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false
        let hasImage = pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
        if hasFiles || hasImage {
            onInterceptPasteboard?(pb)
            return true
        }
        return super.performDragOperation(sender)
    }

    // MARK: - Keyboard Shortcuts & Return Key

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "l":
                toggleChecklistAtCurrentLine()
                return true
            case "b":
                applyFormatCommand(.toggleBold)
                return true
            case "i":
                applyFormatCommand(.toggleItalic)
                return true
            case "u":
                applyFormatCommand(.toggleUnderline)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        if hasMarkedText() {
            super.insertNewline(sender)
            return
        }
        let sel = selectedRange()
        if sel.length == 0, let edit = MarkdownAssist.handleReturnKey(in: string, cursorLocation: sel.location) {
            if shouldChangeText(in: edit.replaceRange, replacementString: edit.replacementText) {
                replaceCharacters(in: edit.replaceRange, with: edit.replacementText)
                didChangeText()
                setSelectedRange(NSRange(location: edit.newCursorLocation, length: 0))
                onContentProgrammaticallyChanged?()
            }
            return
        }

        let nsText = string as NSString
        let currentParaStyle = paragraphStyle(at: sel.location)
        let lineRange = nsText.lineRange(for: NSRange(location: min(sel.location, nsText.length), length: 0))
        let cursorAtLineStart = (sel.location == lineRange.location)
        let wasHeading = (currentParaStyle != .body)

        super.insertNewline(sender)

        if wasHeading && !hasMarkedText(), let storage = textStorage {
            let newSel = selectedRange()
            let updatedText = storage.string as NSString
            if cursorAtLineStart {
                // Pressing Return at the start of a heading leaves an empty body line above, keeping the heading text.
                let insertedNewlineRange = NSRange(location: lineRange.location, length: min(1, updatedText.length - lineRange.location))
                if insertedNewlineRange.length > 0 {
                    registerSemanticUndo(for: insertedNewlineRange, actionName: "Paragraph Style")
                    storage.beginEditing()
                    for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
                        storage.removeAttribute(key, range: insertedNewlineRange)
                    }
                    storage.endEditing()
                }
            } else {
                // Pressing Return inside or at the end of a heading switches the next paragraph to body.
                let targetLineRange = updatedText.lineRange(for: NSRange(location: min(newSel.location, updatedText.length), length: 0))
                if targetLineRange.length > 0 {
                    registerSemanticUndo(for: targetLineRange, actionName: "Paragraph Style")
                    storage.beginEditing()
                    for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
                        storage.removeAttribute(key, range: targetLineRange)
                    }
                    storage.endEditing()
                }
                resetTypingAttributesToBody()
            }
            applyLightweightMarkdownStyling()
            notifyFormatStateChanged()
            onContentProgrammaticallyChanged?()
        }
    }

    // MARK: - List Commands

    func toggleChecklistAtCurrentLine() {
        toggleChecklist(at: selectedRange().location)
    }

    private func toggleChecklist(at cursorLocation: Int) {
        let edit = MarkdownAssist.toggleChecklistOnCurrentLine(in: string, cursorLocation: cursorLocation)
        if shouldChangeText(in: edit.replaceRange, replacementString: edit.replacementText) {
            replaceCharacters(in: edit.replaceRange, with: edit.replacementText)
            didChangeText()
            setSelectedRange(NSRange(location: edit.newCursorLocation, length: 0))
            onContentProgrammaticallyChanged?()
        }
    }

    func toggleList(kind: NoteListKind) {
        guard !hasMarkedText() else { return }
        let sel = selectedRange()
        let edit = MarkdownAssist.toggleList(kind: kind, in: string, selectedRange: sel)
        if shouldChangeText(in: edit.replaceRange, replacementString: edit.replacementText) {
            replaceCharacters(in: edit.replaceRange, with: edit.replacementText)
            didChangeText()
            setSelectedRange(NSRange(location: edit.newCursorLocation, length: 0))
            onContentProgrammaticallyChanged?()
        }
    }

    // MARK: - Loading & Extracting Semantic Format

    func loadPlainText(_ text: String, format: NoteFormatDocument?) {
        guard let storage = textStorage else { return }
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        let fullRange = NSRange(location: 0, length: storage.length)
        if fullRange.length > 0 {
            storage.setAttributes([
                .font: Self.baseFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: Self.makeParagraphStyle(for: .body)
            ], range: fullRange)
        }

        if let format, format.isValid(for: text) {
            for run in format.paragraphStyles where run.style != .body {
                let r = NSRange(location: run.location, length: run.length)
                if NSMaxRange(r) <= storage.length {
                    storage.addAttribute(.oneLeafParagraphStyle, value: run.style.rawValue, range: r)
                }
            }
            for run in format.characterStyles {
                let r = NSRange(location: run.location, length: run.length)
                guard NSMaxRange(r) <= storage.length else { continue }
                let attrs = run.attributes
                if let fontSize = attrs.fontSize {
                    storage.addAttribute(.oneLeafFontSize, value: NSNumber(value: fontSize), range: r)
                }
                if let isBold = attrs.isBold {
                    storage.addAttribute(.oneLeafBold, value: NSNumber(value: isBold), range: r)
                }
                if attrs.isItalic {
                    storage.addAttribute(.oneLeafItalic, value: NSNumber(value: true), range: r)
                }
                if attrs.isUnderline {
                    storage.addAttribute(.oneLeafUnderline, value: NSNumber(value: true), range: r)
                }
                if attrs.isStrikethrough {
                    storage.addAttribute(.oneLeafStrikethrough, value: NSNumber(value: true), range: r)
                }
            }
        }
        storage.endEditing()
        resetTypingAttributesToBody()
        applyLightweightMarkdownStyling()
    }

    func extractFormatDocument() -> NoteFormatDocument? {
        guard let storage = textStorage else { return nil }
        let text = storage.string
        let length = storage.length
        guard length > 0 else { return nil }

        var paragraphRuns: [NoteParagraphStyleRun] = []
        storage.enumerateAttribute(.oneLeafParagraphStyle, in: NSRange(location: 0, length: length), options: []) { value, range, _ in
            guard let raw = value as? String,
                  let style = NoteParagraphStyle(rawValue: raw),
                  style != .body else { return }
            paragraphRuns.append(NoteParagraphStyleRun(location: range.location, length: range.length, style: style))
        }

        var charRuns: [NoteCharacterStyleRun] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { attrs, range, _ in
            let charAttrs = NoteCharacterAttributes(
                fontSize: (attrs[.oneLeafFontSize] as? NSNumber)?.doubleValue,
                isBold: (attrs[.oneLeafBold] as? NSNumber)?.boolValue,
                isItalic: (attrs[.oneLeafItalic] as? NSNumber)?.boolValue ?? false,
                isUnderline: (attrs[.oneLeafUnderline] as? NSNumber)?.boolValue ?? false,
                isStrikethrough: (attrs[.oneLeafStrikethrough] as? NSNumber)?.boolValue ?? false
            )
            if !charAttrs.isEmpty {
                charRuns.append(NoteCharacterStyleRun(location: range.location, length: range.length, attributes: charAttrs))
            }
        }

        return NoteFormatDocument.build(for: text, paragraphStyles: paragraphRuns, characterStyles: charRuns)
    }

    // MARK: - Formatting Commands

    func applyFormatCommand(_ command: NoteFormatCommand) {
        guard !hasMarkedText() else { return }
        switch command {
        case .setParagraphStyle(let style):
            applyParagraphStyle(style)
        case .toggleBold:
            toggleBold()
        case .toggleItalic:
            toggleBooleanAttribute(.oneLeafItalic, actionName: "Italic")
        case .toggleUnderline:
            toggleBooleanAttribute(.oneLeafUnderline, actionName: "Underline")
        case .toggleStrikethrough:
            toggleBooleanAttribute(.oneLeafStrikethrough, actionName: "Strikethrough")
        case .toggleList(let kind):
            toggleList(kind: kind)
        case .adjustFontSize(let delta):
            adjustFontSize(delta: delta)
        }
    }

    private func applyParagraphStyle(_ style: NoteParagraphStyle) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let lineRange = targetParagraphRange(for: sel, in: storage.string as NSString)

        if lineRange.length == 0 {
            // Empty line or trailing empty line at end of document: update typingAttributes.
            var attrs = typingAttributes
            if style == .body {
                attrs.removeValue(forKey: .oneLeafParagraphStyle)
            } else {
                attrs[.oneLeafParagraphStyle] = style.rawValue
            }
            attrs.removeValue(forKey: .oneLeafFontSize)
            attrs.removeValue(forKey: .oneLeafBold)
            typingAttributes = buildVisualAttributes(from: attrs, sampleText: nil)
            notifyFormatStateChanged()
            return
        }

        registerSemanticUndo(for: lineRange, actionName: "Paragraph Style")
        storage.beginEditing()
        if style == .body {
            storage.removeAttribute(.oneLeafParagraphStyle, range: lineRange)
        } else {
            storage.addAttribute(.oneLeafParagraphStyle, value: style.rawValue, range: lineRange)
        }
        // Reset explicit font size and bold overrides so the chosen paragraph preset takes immediate effect.
        storage.removeAttribute(.oneLeafFontSize, range: lineRange)
        storage.removeAttribute(.oneLeafBold, range: lineRange)
        storage.endEditing()

        applyLightweightMarkdownStyling()
        if sel.length == 0 {
            syncTypingAttributesFromSelection()
        }
        notifyFormatStateChanged()
        onContentProgrammaticallyChanged?()
    }

    private func toggleBold() {
        guard let storage = textStorage else { return }
        let sel = selectedRange()

        if sel.length == 0 {
            var attrs = typingAttributes
            let currentEffective = effectiveBold(from: attrs)
            let newBold = !currentEffective
            let paraStyle = paragraphStyle(from: attrs)
            if newBold == paraStyle.isDefaultBold {
                attrs.removeValue(forKey: .oneLeafBold)
            } else {
                attrs[.oneLeafBold] = NSNumber(value: newBold)
            }
            typingAttributes = buildVisualAttributes(from: attrs, sampleText: nil)
            notifyFormatStateChanged()
            return
        }

        let allBold = isEntireRangeBold(sel, in: storage)
        let targetBold = !allBold

        var updates: [(NSRange, Bool)] = []
        var pos = sel.location
        let end = NSMaxRange(sel)
        while pos < end {
            var runRange = NSRange(location: 0, length: 0)
            let paraRaw = storage.attribute(.oneLeafParagraphStyle, at: pos, longestEffectiveRange: &runRange, in: sel) as? String
            let paraStyle = paraRaw.flatMap(NoteParagraphStyle.init(rawValue:)) ?? .body
            let clampedLen = min(end, NSMaxRange(runRange)) - pos
            let applyRange = NSRange(location: pos, length: clampedLen)
            updates.append((applyRange, targetBold == paraStyle.isDefaultBold))
            pos = NSMaxRange(applyRange)
        }

        registerSemanticUndo(for: sel, actionName: "Bold")
        storage.beginEditing()
        for (applyRange, shouldRemoveOverride) in updates {
            if shouldRemoveOverride {
                storage.removeAttribute(.oneLeafBold, range: applyRange)
            } else {
                storage.addAttribute(.oneLeafBold, value: NSNumber(value: targetBold), range: applyRange)
            }
        }
        storage.endEditing()

        applyLightweightMarkdownStyling()
        notifyFormatStateChanged()
        onContentProgrammaticallyChanged?()
    }

    private func toggleBooleanAttribute(_ key: NSAttributedString.Key, actionName: String) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()

        if sel.length == 0 {
            var attrs = typingAttributes
            let current = (attrs[key] as? NSNumber)?.boolValue ?? false
            if current {
                attrs.removeValue(forKey: key)
            } else {
                attrs[key] = NSNumber(value: true)
            }
            typingAttributes = buildVisualAttributes(from: attrs, sampleText: nil)
            notifyFormatStateChanged()
            return
        }

        var allEnabled = true
        storage.enumerateAttribute(key, in: sel, options: []) { value, _, stop in
            if (value as? NSNumber)?.boolValue != true {
                allEnabled = false
                stop.pointee = true
            }
        }
        let enable = !allEnabled

        registerSemanticUndo(for: sel, actionName: actionName)
        storage.beginEditing()
        if enable {
            storage.addAttribute(key, value: NSNumber(value: true), range: sel)
        } else {
            storage.removeAttribute(key, range: sel)
        }
        storage.endEditing()

        applyLightweightMarkdownStyling()
        notifyFormatStateChanged()
        onContentProgrammaticallyChanged?()
    }

    private func adjustFontSize(delta: Int) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let currentSize = currentFormatState().fontSize
        let nextSize = min(
            Int(NoteCharacterAttributes.maxFontSize),
            max(Int(NoteCharacterAttributes.minFontSize), currentSize + delta)
        )
        guard nextSize != currentSize else { return }

        if sel.length == 0 {
            var attrs = typingAttributes
            let paraStyle = paragraphStyle(from: attrs)
            if Double(nextSize) == paraStyle.defaultFontSize {
                attrs.removeValue(forKey: .oneLeafFontSize)
            } else {
                attrs[.oneLeafFontSize] = NSNumber(value: Double(nextSize))
            }
            typingAttributes = buildVisualAttributes(from: attrs, sampleText: nil)
            notifyFormatStateChanged()
            return
        }

        registerSemanticUndo(for: sel, actionName: "Font Size")
        storage.beginEditing()
        storage.addAttribute(.oneLeafFontSize, value: NSNumber(value: Double(nextSize)), range: sel)
        storage.endEditing()

        applyLightweightMarkdownStyling()
        notifyFormatStateChanged()
        onContentProgrammaticallyChanged?()
    }

    // MARK: - Undo / Redo for Semantic Formatting

    private struct SemanticSnapshot {
        let range: NSRange
        let runs: [(NSRange, [NSAttributedString.Key: Any])]
    }

    private func registerSemanticUndo(for range: NSRange, actionName: String) {
        guard let storage = textStorage, let um = undoManager, range.length > 0 else { return }
        let clamped = NSRange(
            location: max(0, min(range.location, storage.length)),
            length: max(0, min(range.length, storage.length - max(0, min(range.location, storage.length))))
        )
        guard clamped.length > 0 else { return }

        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: clamped, options: []) { attrs, runRange, _ in
            var semantic: [NSAttributedString.Key: Any] = [:]
            for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
                if let val = attrs[key] {
                    semantic[key] = val
                }
            }
            runs.append((runRange, semantic))
        }
        let snapshot = SemanticSnapshot(range: clamped, runs: runs)

        um.registerUndo(withTarget: self) { target in
            target.restoreSemanticSnapshot(snapshot, actionName: actionName)
        }
        if !isRestoringUndo {
            um.setActionName(actionName)
        }
    }

    private func restoreSemanticSnapshot(_ snapshot: SemanticSnapshot, actionName: String) {
        guard let storage = textStorage else { return }
        let prev = isRestoringUndo
        isRestoringUndo = true
        registerSemanticUndo(for: snapshot.range, actionName: actionName)

        storage.beginEditing()
        for (runRange, semantic) in snapshot.runs {
            guard runRange.location >= 0, NSMaxRange(runRange) <= storage.length else { continue }
            for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
                if let value = semantic[key] {
                    storage.addAttribute(key, value: value, range: runRange)
                } else {
                    storage.removeAttribute(key, range: runRange)
                }
            }
        }
        storage.endEditing()

        applyLightweightMarkdownStyling()
        syncTypingAttributesFromSelection()
        notifyFormatStateChanged()
        onContentProgrammaticallyChanged?()
        isRestoringUndo = prev
    }

    // MARK: - Format State Inspection

    func currentFormatState() -> NoteFormatState {
        let sel = selectedRange()
        let listKind = MarkdownAssist.currentListKind(in: string, selectedRange: sel)

        guard let storage = textStorage else {
            return NoteFormatState(activeListKind: listKind)
        }

        if sel.length == 0 {
            let attrs = typingAttributes
            let para = paragraphStyle(from: attrs)
            let size = (attrs[.oneLeafFontSize] as? NSNumber)?.doubleValue ?? para.defaultFontSize
            return NoteFormatState(
                paragraphStyle: para,
                isBold: effectiveBold(from: attrs),
                isItalic: (attrs[.oneLeafItalic] as? NSNumber)?.boolValue ?? false,
                isUnderline: (attrs[.oneLeafUnderline] as? NSNumber)?.boolValue ?? false,
                isStrikethrough: (attrs[.oneLeafStrikethrough] as? NSNumber)?.boolValue ?? false,
                fontSize: Int(NoteCharacterAttributes.clampFontSize(size)),
                activeListKind: listKind
            )
        }

        let safeLoc = max(0, min(sel.location, max(0, storage.length - 1)))
        let attrs = storage.length > 0 ? storage.attributes(at: safeLoc, effectiveRange: nil) : [:]
        let para = paragraphStyle(from: attrs)
        let size = (attrs[.oneLeafFontSize] as? NSNumber)?.doubleValue ?? para.defaultFontSize

        let allBold = isEntireRangeBold(sel, in: storage)
        let allItalic = isEntireRangeTrue(sel, key: .oneLeafItalic, in: storage)
        let allUnderline = isEntireRangeTrue(sel, key: .oneLeafUnderline, in: storage)
        let allStrike = isEntireRangeTrue(sel, key: .oneLeafStrikethrough, in: storage)

        return NoteFormatState(
            paragraphStyle: para,
            isBold: allBold,
            isItalic: allItalic,
            isUnderline: allUnderline,
            isStrikethrough: allStrike,
            fontSize: Int(NoteCharacterAttributes.clampFontSize(size)),
            activeListKind: listKind
        )
    }

    func notifyFormatStateChanged() {
        onFormatStateChanged?(currentFormatState())
    }

    func syncTypingAttributesFromSelection() {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        if storage.length == 0 {
            resetTypingAttributesToBody()
            return
        }

        let sampleIndex: Int?
        if sel.length > 0 {
            sampleIndex = min(sel.location, storage.length - 1)
        } else if sel.location == storage.length {
            // Cursor at the very end of the document: inherit previous character ONLY if it's on the same paragraph (not after '\n').
            let prev = sel.location - 1
            let prevChar = (storage.string as NSString).character(at: prev)
            sampleIndex = (prevChar == 0x0A) ? nil : prev
        } else if sel.location > 0 {
            let lineStart = (storage.string as NSString).lineRange(for: NSRange(location: sel.location, length: 0)).location
            sampleIndex = (sel.location > lineStart) ? (sel.location - 1) : sel.location
        } else {
            sampleIndex = 0
        }

        guard let idx = sampleIndex, idx >= 0, idx < storage.length else {
            resetTypingAttributesToBody()
            return
        }

        let existing = storage.attributes(at: idx, effectiveRange: nil)
        var semantic: [NSAttributedString.Key: Any] = [:]
        for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
            if let val = existing[key] {
                semantic[key] = val
            }
        }
        typingAttributes = buildVisualAttributes(from: semantic, sampleText: nil)
    }

    private func resetTypingAttributesToBody() {
        typingAttributes = buildVisualAttributes(from: [:], sampleText: nil)
    }

    // MARK: - Visual Styling Pass (Preserves User Rich-Text Attributes!)

    /// Recomputes visual AppKit attributes from semantic rich-text attributes first,
    /// then layers lightweight Markdown hints ONLY where the user has not set explicit overrides.
    func applyLightweightMarkdownStyling() {
        // Never rewrite NSTextStorage attributes while IME composition is active.
        guard !hasMarkedText(), let storage = textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        guard fullRange.length > 0 else { return }

        let savedTyping = typingAttributes

        let text = storage.string
        let nsText = text as NSString

        // Snapshot semantic runs before mutating storage to avoid modifying during enumeration.
        var visualRuns: [(range: NSRange, attrs: [NSAttributedString.Key: Any], isItalic: Bool, font: NSFont)] = []
        storage.enumerateAttributes(in: fullRange, options: []) { attrs, runRange, _ in
            var semantic: [NSAttributedString.Key: Any] = [:]
            for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
                if let val = attrs[key] {
                    semantic[key] = val
                }
            }
            let paraStyle = self.paragraphStyle(from: semantic)
            let isItalic = (semantic[.oneLeafItalic] as? NSNumber)?.boolValue ?? false
            let isUnderline = (semantic[.oneLeafUnderline] as? NSNumber)?.boolValue ?? false
            let isStrike = (semantic[.oneLeafStrikethrough] as? NSNumber)?.boolValue ?? false
            let font = self.resolvedFont(from: semantic)

            var visual = semantic
            visual[.font] = font
            visual[.foregroundColor] = NSColor.labelColor
            visual[.paragraphStyle] = Self.makeParagraphStyle(for: paraStyle)
            if isUnderline {
                visual[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if isStrike {
                visual[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            visualRuns.append((range: runRange, attrs: visual, isItalic: isItalic, font: font))
        }

        storage.beginEditing()

        // Pass 1: Apply base visual attributes strictly derived from semantic user attributes.
        for run in visualRuns {
            storage.setAttributes(run.attrs, range: run.range)
            if run.isItalic {
                self.applyCJKItalicObliquenessIfNeeded(storage: storage, range: run.range, font: run.font)
            }
        }

        // Pass 2: Layer lightweight Markdown visual aids for legacy notes without overwriting user styles.
        let codeBg = NSColor.quaternaryLabelColor.withAlphaComponent(0.28)
        var codeRanges: [NSRange] = []
        var inCodeBlock = false
        var pos = 0

        while pos < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: pos, length: 0))
            let lineStr = nsText.substring(with: lineRange)
            let trimmed = lineStr.trimmingCharacters(in: .whitespacesAndNewlines)
            let localFull = NSRange(location: 0, length: (lineStr as NSString).length)

            if trimmed.hasPrefix("```") {
                storage.addAttribute(.backgroundColor, value: codeBg, range: lineRange)
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: lineRange)
                if !hasExplicitFontOverride(in: storage, range: lineRange) {
                    storage.addAttribute(.font, value: Self.monoFont, range: lineRange)
                }
                codeRanges.append(lineRange)
                inCodeBlock.toggle()
            } else if inCodeBlock {
                storage.addAttribute(.backgroundColor, value: codeBg, range: lineRange)
                if !hasExplicitFontOverride(in: storage, range: lineRange) {
                    storage.addAttribute(.font, value: Self.monoFont, range: lineRange)
                }
                codeRanges.append(lineRange)
            } else {
                let hasUserParagraphStyle = storage.attribute(.oneLeafParagraphStyle, at: lineRange.location, effectiveRange: nil) != nil

                if !hasUserParagraphStyle, let hMatch = Self.headingRegex.firstMatch(in: lineStr, range: localFull) {
                    let level = hMatch.range(at: 1).length
                    let fontSize: CGFloat = level == 1 ? 21 : (level == 2 ? 18 : 16)
                    let headingFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
                    if !hasExplicitFontOverride(in: storage, range: lineRange) {
                        storage.addAttribute(.font, value: headingFont, range: lineRange)
                    }
                    let markerRange = NSRange(location: lineRange.location + hMatch.range(at: 1).location, length: hMatch.range(at: 1).length)
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: markerRange)
                } else if let qMatch = Self.quoteRegex.firstMatch(in: lineStr, range: localFull) {
                    let markerRange = NSRange(location: lineRange.location, length: qMatch.range.length)
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: markerRange)
                    if lineRange.length > qMatch.range.length {
                        let bodyRange = NSRange(location: lineRange.location + qMatch.range.length, length: lineRange.length - qMatch.range.length)
                        storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: bodyRange)
                    }
                } else if let doneMatch = Self.doneTaskRegex.firstMatch(in: lineStr, range: localFull) {
                    let markerEnd = doneMatch.range.length
                    let markerRange = NSRange(location: lineRange.location, length: markerEnd)
                    storage.addAttribute(.foregroundColor, value: NSColor(OL.accent), range: markerRange)
                    if !hasExplicitFontOverride(in: storage, range: markerRange) {
                        storage.addAttribute(.font, value: Self.monoFont, range: markerRange)
                    }
                    if lineRange.length > markerEnd {
                        let bodyRange = NSRange(location: lineRange.location + markerEnd, length: lineRange.length - markerEnd)
                        storage.addAttributes([
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .strikethroughStyle: NSUnderlineStyle.single.rawValue
                        ], range: bodyRange)
                    }
                } else if let openMatch = Self.openTaskRegex.firstMatch(in: lineStr, range: localFull) {
                    let markerRange = NSRange(location: lineRange.location, length: openMatch.range.length)
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: markerRange)
                    if !hasExplicitFontOverride(in: storage, range: markerRange) {
                        storage.addAttribute(.font, value: Self.monoFont, range: markerRange)
                    }
                }
            }

            pos = NSMaxRange(lineRange)
        }

        func isInsideCode(_ range: NSRange) -> Bool {
            codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }

        for match in Self.inlineCodeRegex.matches(in: text, range: fullRange) where !isInsideCode(match.range) {
            storage.addAttribute(.backgroundColor, value: codeBg, range: match.range)
            if !hasExplicitFontOverride(in: storage, range: match.range) {
                storage.addAttribute(.font, value: Self.monoFont, range: match.range)
            }
            codeRanges.append(match.range)
        }

        for match in Self.boldRegex.matches(in: text, range: fullRange) where !isInsideCode(match.range) {
            let contentRange = match.range(at: 1)
            let leftMarker = NSRange(location: match.range.location, length: 2)
            let rightMarker = NSRange(location: NSMaxRange(match.range) - 2, length: 2)
            if !hasExplicitFontOverride(in: storage, range: contentRange) {
                let para = paragraphStyle(at: contentRange.location)
                let size = CGFloat(para.defaultFontSize)
                let boldFont = NSFont.systemFont(ofSize: size, weight: .semibold)
                storage.addAttribute(.font, value: boldFont, range: contentRange)
            }
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: leftMarker)
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: rightMarker)
        }

        if let detector = Self.linkDetector {
            for match in detector.matches(in: text, options: [], range: fullRange) {
                guard let url = match.url,
                      let scheme = url.scheme?.lowercased(),
                      (scheme == "http" || scheme == "https"),
                      !isInsideCode(match.range) else { continue }
                storage.addAttribute(.link, value: url, range: match.range)
            }
        }

        storage.endEditing()

        if selectedRange().length == 0 {
            typingAttributes = savedTyping
        }
    }

    // MARK: - Attribute Helpers

    private func buildVisualAttributes(from semantic: [NSAttributedString.Key: Any], sampleText: String?) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [:]
        for key in NSAttributedString.Key.oneLeafAllSemanticKeys {
            if let val = semantic[key] {
                result[key] = val
            }
        }
        let para = paragraphStyle(from: result)
        let font = resolvedFont(from: result)
        result[.font] = font
        result[.foregroundColor] = NSColor.labelColor
        result[.paragraphStyle] = Self.makeParagraphStyle(for: para)

        if (result[.oneLeafItalic] as? NSNumber)?.boolValue == true {
            let needsOblique = !font.fontDescriptor.symbolicTraits.contains(.italic) ||
                (sampleText?.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) ?? false)
            if needsOblique {
                result[.obliqueness] = NSNumber(value: 0.18)
            }
        }
        if (result[.oneLeafUnderline] as? NSNumber)?.boolValue == true {
            result[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if (result[.oneLeafStrikethrough] as? NSNumber)?.boolValue == true {
            result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return result
    }

    private func applyCJKItalicObliquenessIfNeeded(storage: NSTextStorage, range: NSRange, font: NSFont) {
        let fontHasItalic = font.fontDescriptor.symbolicTraits.contains(.italic)
        if !fontHasItalic {
            storage.addAttribute(.obliqueness, value: NSNumber(value: 0.18), range: range)
            return
        }
        let nsText = storage.string as NSString
        var runStart: Int?
        var i = range.location
        let end = NSMaxRange(range)
        while i < end {
            let unit = nsText.character(at: i)
            let isCJKOrWide = unit >= 0x2E80
            if isCJKOrWide {
                if runStart == nil { runStart = i }
            } else if let start = runStart {
                storage.addAttribute(.obliqueness, value: NSNumber(value: 0.18), range: NSRange(location: start, length: i - start))
                runStart = nil
            }
            i += 1
        }
        if let start = runStart {
            storage.addAttribute(.obliqueness, value: NSNumber(value: 0.18), range: NSRange(location: start, length: end - start))
        }
    }

    private func resolvedFont(from attrs: [NSAttributedString.Key: Any]) -> NSFont {
        let para = paragraphStyle(from: attrs)
        let size = CGFloat(NoteCharacterAttributes.clampFontSize(
            (attrs[.oneLeafFontSize] as? NSNumber)?.doubleValue ?? para.defaultFontSize
        ))
        let boldOverride = (attrs[.oneLeafBold] as? NSNumber)?.boolValue
        let isItalic = (attrs[.oneLeafItalic] as? NSNumber)?.boolValue ?? false

        let weight: NSFont.Weight
        if let boldOverride {
            weight = boldOverride ? .bold : .regular
        } else if para.usesBoldWeight {
            weight = .bold
        } else if para.usesSemiboldWeight {
            weight = .semibold
        } else {
            weight = .regular
        }

        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if isItalic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    private func paragraphStyle(from attrs: [NSAttributedString.Key: Any]) -> NoteParagraphStyle {
        if let raw = attrs[.oneLeafParagraphStyle] as? String,
           let style = NoteParagraphStyle(rawValue: raw) {
            return style
        }
        return .body
    }

    private func paragraphStyle(at location: Int) -> NoteParagraphStyle {
        guard let storage = textStorage, storage.length > 0 else {
            return paragraphStyle(from: typingAttributes)
        }
        let safeLoc = max(0, min(location, storage.length - 1))
        if location == storage.length && safeLoc >= 0 {
            let prevChar = (storage.string as NSString).character(at: safeLoc)
            if prevChar == 0x0A {
                return paragraphStyle(from: typingAttributes)
            }
        }
        if let raw = storage.attribute(.oneLeafParagraphStyle, at: safeLoc, effectiveRange: nil) as? String,
           let style = NoteParagraphStyle(rawValue: raw) {
            return style
        }
        return .body
    }

    private func effectiveBold(from attrs: [NSAttributedString.Key: Any]) -> Bool {
        if let explicit = (attrs[.oneLeafBold] as? NSNumber)?.boolValue {
            return explicit
        }
        return paragraphStyle(from: attrs).isDefaultBold
    }

    private func isEntireRangeBold(_ range: NSRange, in storage: NSTextStorage) -> Bool {
        var allBold = true
        storage.enumerateAttributes(in: range, options: []) { attrs, _, stop in
            if !self.effectiveBold(from: attrs) {
                allBold = false
                stop.pointee = true
            }
        }
        return allBold
    }

    private func isEntireRangeTrue(_ range: NSRange, key: NSAttributedString.Key, in storage: NSTextStorage) -> Bool {
        var allTrue = true
        storage.enumerateAttribute(key, in: range, options: []) { value, _, stop in
            if (value as? NSNumber)?.boolValue != true {
                allTrue = false
                stop.pointee = true
            }
        }
        return allTrue
    }

    private func hasExplicitFontOverride(in storage: NSTextStorage, range: NSRange) -> Bool {
        var found = false
        storage.enumerateAttributes(in: range, options: []) { attrs, _, stop in
            if attrs[.oneLeafFontSize] != nil || attrs[.oneLeafBold] != nil || attrs[.oneLeafItalic] != nil || attrs[.oneLeafParagraphStyle] != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private func targetParagraphRange(for sel: NSRange, in nsText: NSString) -> NSRange {
        let length = nsText.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        let safeLoc = max(0, min(sel.location, length))
        var safeLen = max(0, min(sel.length, length - safeLoc))
        // When selection ends right after a newline, don't accidentally include the following untouched paragraph.
        if safeLen > 0 {
            let lastChar = nsText.character(at: safeLoc + safeLen - 1)
            if lastChar == 0x0A {
                safeLen -= 1
            }
        }
        return nsText.lineRange(for: NSRange(location: safeLoc, length: safeLen))
    }

    private static func makeParagraphStyle(for style: NoteParagraphStyle) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        switch style {
        case .title:
            p.lineSpacing = 5.0
            p.paragraphSpacing = 6.0
        case .heading:
            p.lineSpacing = 5.0
            p.paragraphSpacing = 5.0
        case .subheading:
            p.lineSpacing = 5.0
            p.paragraphSpacing = 4.0
        case .body:
            p.lineSpacing = 6.0
            p.paragraphSpacing = 3.0
        }
        return p
    }

    private static let headingRegex = try! NSRegularExpression(pattern: #"^(#{1,6})\s+"#)
    private static let quoteRegex = try! NSRegularExpression(pattern: #"^\s*>\s+"#)
    private static let openTaskRegex = try! NSRegularExpression(pattern: #"^\s*[\-\*\+]\s+\[ \]\s+"#)
    private static let doneTaskRegex = try! NSRegularExpression(pattern: #"^\s*[\-\*\+]\s+\[[xX]\]\s+"#)
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let boldRegex = try! NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*"#)
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}
