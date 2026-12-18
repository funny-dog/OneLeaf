import AppKit

public final class FloatingPanel: NSPanel {
    public var onEscapePressed: (() -> Void)?
    public var onCommandReturnPressed: (() -> Void)?
    public var onToggleSidebarPressed: (() -> Void)?
    public var onNewNotePressed: (() -> Void)?
    public var onNewSketchPressed: (() -> Void)?
    public var onPasteNewCardPressed: (() -> Void)?
    public var onFocusSearchPressed: (() -> Void)?
    public var onOpenSettingsPressed: (() -> Void)?
    public var onSelectAdjacentCard: ((Int) -> Void)?
    public var onRequestDeletePressed: (() -> Void)?

    public static let defaultSize = NSSize(width: 840, height: 580)
    public static let defaultCompactSize = NSSize(width: 640, height: 560)
    public static let minimumSize = NSSize(width: 560, height: 480)

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        self.isFloatingPanel = false
        self.level = .normal
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .utilityWindow
        self.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        self.minSize = Self.minimumSize
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true

        let emptyToolbar = NSToolbar(identifier: "OneLeafUnifiedCompactToolbar")
        emptyToolbar.showsBaselineSeparator = false
        self.toolbar = emptyToolbar
        self.toolbarStyle = .unifiedCompact
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    private var isEditingSingleLineField: Bool {
        guard let textView = firstResponder as? NSTextView else { return false }
        return textView.delegate is NSTextField
    }

    public override func cancelOperation(_ sender: Any?) {
        if isEditingSingleLineField {
            return
        }
        onEscapePressed?()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 53 && flags.isEmpty && attachedSheet == nil {
            if isEditingSingleLineField {
                return super.performKeyEquivalent(with: event)
            }
            onEscapePressed?()
            return true
        }

        if event.keyCode == 36 && flags == .command {
            onCommandReturnPressed?()
            return true
        }

        if event.keyCode == 42 && flags == .command {
            onToggleSidebarPressed?()
            return true
        }

        if event.keyCode == 45 && flags == .command {
            onNewNotePressed?()
            return true
        }

        if event.keyCode == 2 && flags == [.command, .shift] {
            onNewSketchPressed?()
            return true
        }

        // Global Cmd+V creates a new card whenever focus is NOT in an active text editor / search field.
        if event.keyCode == 9 && flags == .command {
            if !(firstResponder is NSTextView) {
                onPasteNewCardPressed?()
                return true
            }
        }

        // Cmd+K or Option+Cmd+F focuses sidebar search.
        if (event.keyCode == 40 && flags == .command) ||
           (event.keyCode == 3 && flags == [.command, .option]) {
            onFocusSearchPressed?()
            return true
        }

        if event.keyCode == 43 && flags == .command {
            onOpenSettingsPressed?()
            return true
        }

        if event.keyCode == 33 && flags == .command {
            onSelectAdjacentCard?(-1)
            return true
        }
        if event.keyCode == 30 && flags == .command {
            onSelectAdjacentCard?(1)
            return true
        }

        if event.keyCode == 51 && flags == .command {
            if isEditingSingleLineField {
                return super.performKeyEquivalent(with: event)
            }
            onRequestDeletePressed?()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }
}
