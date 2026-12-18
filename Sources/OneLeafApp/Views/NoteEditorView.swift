import SwiftUI
import AppKit
import OneLeafCore

public struct NoteEditorContainerView: View {
    @ObservedObject public var appState: AppState
    public let item: LeafItem

    public init(appState: AppState, item: LeafItem) {
        self.appState = appState
        self.item = item
    }

    public var body: some View {
        let loadResult = appState.noteTextResult(for: item.id)

        switch loadResult {
        case .loaded(let diskText):
            let pending = appState.pendingNoteSave(for: item.id)
            let text = pending?.text ?? diskText
            NativeNoteEditorView(
                itemId: item.id,
                initialText: text,
                committedText: diskText,
                initialState: pending?.noteState ?? item.noteState ?? NoteEditorState(),
                placeholder: appState.t("note.placeholder"),
                isDirty: { currentText in
                    appState.isNoteTextDirty(itemId: item.id, currentText: currentText)
                },
                onTextChanged: { newText, noteState in
                    appState.updateNoteText(itemId: item.id, text: newText, noteState: noteState)
                },
                onImmediateCommit: { newText, noteState in
                    appState.saveNoteImmediately(itemId: item.id, text: newText, noteState: noteState)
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
    let committedText: String
    let initialState: NoteEditorState
    let placeholder: String
    let isDirty: (String) -> Bool
    let onTextChanged: (String, NoteEditorState) -> Void
    let onImmediateCommit: (String, NoteEditorState) -> Bool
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
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 26, height: 22)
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
        textView.onTextProgrammaticallyEdited = { [weak textView] in
            guard let tv = textView else { return }
            context.coordinator.notifyChange(from: tv)
        }

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.loadItem(id: itemId, text: initialText, committedText: committedText, state: initialState)
        context.coordinator.registerObservers()

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.placeholderText = placeholder

        if context.coordinator.loadedItemId != itemId {
            context.coordinator.loadItem(id: itemId, text: initialText, committedText: committedText, state: initialState)
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeNoteEditorView
        weak var textView: LeafTextView?
        var loadedItemId: UUID?
        private var isApplyingProgrammaticChange = false
        private var lastCommittedText: String = ""
        private var checklistObserver: NSObjectProtocol?
        private var commitObserver: NSObjectProtocol?

        init(_ parent: NativeNoteEditorView) {
            self.parent = parent
        }

        deinit {
            if let obs = checklistObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = commitObserver { NotificationCenter.default.removeObserver(obs) }
        }

        func registerObservers() {
            checklistObserver = NotificationCenter.default.addObserver(
                forName: .oneLeafToggleChecklist,
                object: nil,
                queue: .main
            ) { [weak self] notif in
                guard let self = self,
                      let targetId = notif.object as? UUID,
                      targetId == self.loadedItemId,
                      let tv = self.textView else { return }
                tv.toggleChecklistAtCurrentLine()
            }

            commitObserver = NotificationCenter.default.addObserver(
                forName: .oneLeafCommitActiveEditors,
                object: nil,
                queue: nil
            ) { [weak self] notif in
                guard let self = self, let tv = self.textView else { return }
                let context = notif.object as? EditorCommitContext
                let currentText = tv.string
                guard currentText != self.lastCommittedText || self.parent.isDirty(currentText) else { return }
                let range = tv.selectedRange()
                let saved = self.parent.onImmediateCommit(
                    currentText,
                    NoteEditorState(cursorLocation: range.location, selectionLength: range.length)
                )
                if saved {
                    self.lastCommittedText = currentText
                } else {
                    context?.allSucceeded = false
                    context?.failedNoteItemIds.insert(self.parent.itemId)
                }
            }
        }

        func loadItem(id: UUID, text: String, committedText: String, state: NoteEditorState) {
            guard let tv = textView else { return }
            isApplyingProgrammaticChange = true
            loadedItemId = id
            lastCommittedText = committedText
            tv.string = text
            tv.undoManager?.removeAllActions()
            tv.applyLightweightMarkdownStyling()

            let length = (text as NSString).length
            let loc = max(0, min(state.cursorLocation, length))
            let selLen = max(0, min(state.selectionLength, length - loc))
            tv.setSelectedRange(NSRange(location: loc, length: selLen))
            tv.scrollRangeToVisible(NSRange(location: loc, length: selLen))
            tv.needsDisplay = true
            isApplyingProgrammaticChange = false
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let tv = textView else { return }
            notifyChange(from: tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingProgrammaticChange, let tv = textView else { return }
            let range = tv.selectedRange()
            parent.onSelectionChanged(NoteEditorState(cursorLocation: range.location, selectionLength: range.length))
        }

        func notifyChange(from tv: LeafTextView) {
            tv.applyLightweightMarkdownStyling()
            let range = tv.selectedRange()
            parent.onTextChanged(
                tv.string,
                NoteEditorState(cursorLocation: range.location, selectionLength: range.length)
            )
        }
    }
}

final class LeafTextView: NSTextView {
    static let baseFont = NSFont.systemFont(ofSize: 15, weight: .regular)
    static let boldFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 13.0, weight: .regular)

    var placeholderText: String = "" {
        didSet { needsDisplay = true }
    }
    var onInterceptPasteboard: ((NSPasteboard) -> Void)?
    var onTextProgrammaticallyEdited: (() -> Void)?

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

    /// Always copy RAW plain text without introducing rich-text or link formatting.
    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else { return }
        let selected = (string as NSString).substring(with: range)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(selected, forType: .string)
    }

    /// Intercept pasted images or file URLs -> create independent inbox cards without interrupting text editing.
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

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "l" {
            toggleChecklistAtCurrentLine()
            return true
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
                onTextProgrammaticallyEdited?()
            }
            return
        }
        super.insertNewline(sender)
    }

    func toggleChecklistAtCurrentLine() {
        toggleChecklist(at: selectedRange().location)
    }

    private func toggleChecklist(at cursorLocation: Int) {
        let edit = MarkdownAssist.toggleChecklistOnCurrentLine(in: string, cursorLocation: cursorLocation)
        if shouldChangeText(in: edit.replaceRange, replacementString: edit.replacementText) {
            replaceCharacters(in: edit.replaceRange, with: edit.replacementText)
            didChangeText()
            setSelectedRange(NSRange(location: edit.newCursorLocation, length: 0))
            onTextProgrammaticallyEdited?()
        }
    }

    /// Lightweight visual Markdown & link styling on NSTextStorage without mutating underlying raw plain text.
    func applyLightweightMarkdownStyling() {
        // Never rewrite NSTextStorage attributes while IME composition is active.
        guard !hasMarkedText(), let storage = textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6.0
        paragraph.paragraphSpacing = 3.0

        storage.beginEditing()
        storage.setAttributes([
            .font: Self.baseFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ], range: fullRange)

        let text = storage.string
        let nsText = text as NSString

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
                storage.addAttributes([
                    .font: Self.monoFont,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .backgroundColor: codeBg
                ], range: lineRange)
                codeRanges.append(lineRange)
                inCodeBlock.toggle()
            } else if inCodeBlock {
                storage.addAttributes([
                    .font: Self.monoFont,
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: codeBg
                ], range: lineRange)
                codeRanges.append(lineRange)
            } else {
                if let hMatch = Self.headingRegex.firstMatch(in: lineStr, range: localFull) {
                    let level = hMatch.range(at: 1).length
                    let fontSize: CGFloat = level == 1 ? 21 : (level == 2 ? 18 : 16)
                    let headingFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
                    storage.addAttribute(.font, value: headingFont, range: lineRange)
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
                    storage.addAttribute(.font, value: Self.monoFont, range: markerRange)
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
                    storage.addAttribute(.font, value: Self.monoFont, range: markerRange)
                }
            }

            pos = NSMaxRange(lineRange)
        }

        func isInsideCode(_ range: NSRange) -> Bool {
            codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }

        for match in Self.inlineCodeRegex.matches(in: text, range: fullRange) where !isInsideCode(match.range) {
            storage.addAttributes([
                .font: Self.monoFont,
                .backgroundColor: codeBg
            ], range: match.range)
            codeRanges.append(match.range)
        }

        for match in Self.boldRegex.matches(in: text, range: fullRange) where !isInsideCode(match.range) {
            let contentRange = match.range(at: 1)
            let leftMarker = NSRange(location: match.range.location, length: 2)
            let rightMarker = NSRange(location: NSMaxRange(match.range) - 2, length: 2)
            storage.addAttribute(.font, value: Self.boldFont, range: contentRange)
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
    }

    private static let headingRegex = try! NSRegularExpression(pattern: #"^(#{1,6})\s+"#)
    private static let quoteRegex = try! NSRegularExpression(pattern: #"^\s*>\s+"#)
    private static let openTaskRegex = try! NSRegularExpression(pattern: #"^\s*[\-\*\+]\s+\[ \]\s+"#)
    private static let doneTaskRegex = try! NSRegularExpression(pattern: #"^\s*[\-\*\+]\s+\[[xX]\]\s+"#)
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let boldRegex = try! NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*"#)
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}
