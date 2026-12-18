import SwiftUI
import AppKit
import OneLeafCore

public struct SketchEditorContainerView: View {
    @ObservedObject public var appState: AppState
    public let itemId: UUID
    public let item: LeafItem?

    @State private var activeTool: SketchTool = .pen
    @State private var selectedColorHex: String = "#000000"
    @State private var lineWidth: Double = 6.0
    @State private var fontSize: Double = 20.0
    @State private var canUndo: Bool = false
    @State private var canRedo: Bool = false
    @State private var hasElements: Bool = false
    @State private var isDraggingSlider: Bool = false
    @State private var isHoveringOverlay: Bool = false
    @State private var hoveredTool: String? = nil
    @State private var canvasCommand: SketchCanvasCommand? = nil

    private let palette: [String] = [
        "#000000", "#6B7280", "#DC2626", "#F97316",
        "#16A34A", "#2563EB", "#9333EA", "#DB2777"
    ]

    public init(appState: AppState, itemId: UUID, item: LeafItem?) {
        self.appState = appState
        self.itemId = itemId
        self.item = item
    }

    public var body: some View {
        let loadResult = appState.sketchDocumentResult(for: itemId)
        let adaptsToViewport = (item == nil)

        switch loadResult {
        case .loaded(let doc):
            GeometryReader { geo in
                ZStack {
                    NativeSketchCanvasView(
                        initialDocument: doc,
                        viewportSize: geo.size,
                        adaptsToViewport: adaptsToViewport,
                        activeTool: activeTool,
                        colorHex: selectedColorHex,
                        lineWidth: lineWidth,
                        fontSize: fontSize,
                        suppressHoverCursor: isHoveringOverlay || isDraggingSlider,
                        command: $canvasCommand,
                        onDocumentChanged: { updatedDoc in
                            appState.saveSketchDocument(itemId: itemId, document: updatedDoc)
                        },
                        onCanvasStateChanged: { u, r, hasEl in
                            if canUndo != u { canUndo = u }
                            if canRedo != r { canRedo = r }
                            if hasElements != hasEl { hasElements = hasEl }
                        }
                    )
                    .id(itemId)

                    VStack(spacing: 0) {
                        Group {
                            if geo.size.width >= 440 {
                                ZStack {
                                    topToolPill
                                        .onHover { isHoveringOverlay = $0 }
                                    HStack {
                                        Spacer()
                                        undoRedoControls
                                            .onHover { isHoveringOverlay = $0 }
                                    }
                                    .padding(.trailing, 14)
                                }
                            } else {
                                HStack(spacing: 8) {
                                    topToolPill
                                        .onHover { isHoveringOverlay = $0 }
                                    Spacer(minLength: 4)
                                    undoRedoControls
                                        .onHover { isHoveringOverlay = $0 }
                                }
                                .padding(.horizontal, 12)
                            }
                        }
                        .padding(.top, 12)
                        Spacer(minLength: 0)
                    }

                    HStack {
                        leftSizeSlider(availableHeight: geo.size.height)
                            .onHover { isHoveringOverlay = $0 }
                            .padding(.leading, 14)
                        Spacer()
                    }

                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        bottomColorPalette
                            .onHover { isHoveringOverlay = $0 }
                            .padding(.bottom, 14)
                    }
                }
                .background(Color.white)
            }
            .onAppear {
                hasElements = !doc.isEmpty
            }
            .onChange(of: itemId) { _ in
                canUndo = false
                canRedo = false
                hasElements = !doc.isEmpty
            }

        case .missing(let path), .unreadable(let path, _):
            if let item = item {
                UnavailableEditor(appState: appState, item: item, path: path)
            }
        }
    }

    // MARK: - Top Floating Pill

    private var topToolPill: some View {
        HStack(spacing: 4) {
            pillToolButton(id: "pen", symbol: "scribble", label: appState.t("sketch.tool.pen"), isSelected: activeTool == .pen) {
                activeTool = .pen
            }
            pillTextToolButton(id: "text", label: appState.t("sketch.tool.text"), isSelected: activeTool == .text) {
                activeTool = .text
            }
            pillToolButton(id: "arrow", symbol: "arrow.up.right", label: appState.t("sketch.tool.arrow"), isSelected: activeTool == .arrow) {
                activeTool = .arrow
            }
            pillToolButton(id: "rectangle", symbol: "rectangle", label: appState.t("sketch.tool.rectangle"), isSelected: activeTool == .rectangle) {
                activeTool = .rectangle
            }
            pillToolButton(id: "eraser", symbol: "eraser", label: appState.t("sketch.tool.eraser"), isSelected: activeTool == .eraser) {
                activeTool = .eraser
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.96))
                .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 3)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.black.opacity(0.07), lineWidth: 1)
        )
    }

    private func pillTextToolButton(
        id: String,
        label: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredTool == id
        return Button(action: action) {
            Text("T")
                .font(.system(size: 16, weight: isSelected ? .semibold : .regular, design: .serif))
                .foregroundColor(isSelected ? Color(hex: 0x111113) : (hovered ? Color(hex: 0x1F1F23) : Color(hex: 0x525258)))
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(
                        isSelected ? Color.black.opacity(0.09) : (hovered ? Color.black.opacity(0.045) : Color.clear)
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredTool = $0 ? id : nil }
        .help(label)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pillToolButton(
        id: String,
        symbol: String,
        label: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredTool == id
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? Color(hex: 0x111113) : (hovered ? Color(hex: 0x1F1F23) : Color(hex: 0x525258)))
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(
                        isSelected ? Color.black.opacity(0.09) : (hovered ? Color.black.opacity(0.045) : Color.clear)
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredTool = $0 ? id : nil }
        .help(label)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Top-Right Undo / Redo / Clear

    private var undoRedoControls: some View {
        HStack(spacing: 2) {
            floatingIconButton(id: "undo", symbol: "arrow.uturn.backward", enabled: canUndo, help: "⌘Z") {
                canvasCommand = .undo
            }
            floatingIconButton(id: "redo", symbol: "arrow.uturn.forward", enabled: canRedo, help: "⌘⇧Z") {
                canvasCommand = .redo
            }
            if hasElements {
                Rectangle()
                    .fill(Color.black.opacity(0.1))
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 4)
                clearCanvasButton
            }
        }
    }

    private var clearCanvasButton: some View {
        let hovered = hoveredTool == "clear"
        return Button {
            canvasCommand = .clearElements
        } label: {
            Text(appState.t("action.clear_canvas_short"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(hovered ? Color(hex: 0x1F1F23) : Color(hex: 0x525258))
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovered ? Color.black.opacity(0.06) : Color.white.opacity(0.001))
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hoveredTool = $0 ? "clear" : nil }
        .help(appState.t("action.clear_canvas"))
        .accessibilityLabel(Text(appState.t("action.clear_canvas")))
    }

    private func floatingIconButton(
        id: String,
        symbol: String,
        enabled: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredTool == id && enabled
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(enabled ? Color(hex: 0x3A3A3F) : Color.black.opacity(0.22))
                .frame(width: 32, height: 32)
                .background(
                    Circle().fill(hovered ? Color.black.opacity(0.06) : Color.white.opacity(0.001))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hoveredTool = $0 ? id : nil }
        .help(help)
    }

    // MARK: - Left Vertical Size Slider

    private func leftSizeSlider(availableHeight: CGFloat) -> some View {
        let trackHeight = min(176, max(96, availableHeight * 0.36))
        let isText = activeTool == .text
        let minVal: Double = isText ? 14.0 : 2.0
        let maxVal: Double = isText ? 44.0 : 24.0
        let currentVal = isText ? fontSize : lineWidth

        return HStack(spacing: 12) {
            VerticalSizeSlider(
                value: Binding(
                    get: { currentVal },
                    set: { newVal in
                        if isText { fontSize = newVal } else { lineWidth = newVal }
                    }
                ),
                range: minVal...maxVal,
                trackHeight: trackHeight,
                isDragging: $isDraggingSlider
            )
            .help(appState.t(isText ? "sketch.font_size" : "sketch.stroke_width"))

            if isDraggingSlider {
                sizePreviewBadge(isText: isText, value: currentVal)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeOut(duration: 0.14), value: isDraggingSlider)
    }

    @ViewBuilder
    private func sizePreviewBadge(isText: Bool, value: Double) -> some View {
        if isText {
            Text("Aa")
                .font(.system(size: CGFloat(min(30, max(12, value * 0.72))), weight: .semibold))
                .foregroundColor(Color(nsColor: NSColor(cgColor: SketchRenderer.cgColor(fromHex: selectedColorHex)) ?? .black))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(Color.white.opacity(0.96))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                )
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.1), lineWidth: 1))
        } else {
            let dotSize = activeTool == .eraser
                ? LeafSketchCanvasNSView.eraserDiameter(for: value)
                : CGFloat(max(6, value))
            let boxSize = max(34, dotSize + 8)
            ZStack {
                Circle()
                    .fill(
                        activeTool == .eraser
                            ? Color.white
                            : Color(nsColor: NSColor(cgColor: SketchRenderer.cgColor(fromHex: selectedColorHex)) ?? .black)
                    )
                    .frame(width: dotSize, height: dotSize)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .overlay(
                        Circle().stroke(Color.black.opacity(0.65), lineWidth: 0.9)
                            .padding(-1.5)
                    )
            }
            .frame(width: boxSize, height: boxSize)
        }
    }

    // MARK: - Bottom Floating Color Palette

    private var bottomColorPalette: some View {
        HStack(spacing: 8) {
            ForEach(palette, id: \.self) { hex in
                let isSelected = selectedColorHex.caseInsensitiveCompare(hex) == .orderedSame
                Button {
                    selectedColorHex = hex
                } label: {
                    Circle()
                        .fill(Color(nsColor: NSColor(cgColor: SketchRenderer.cgColor(fromHex: hex)) ?? .black))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 0.7))
                        .padding(3)
                        .overlay {
                            if isSelected {
                                Circle().strokeBorder(Color(hex: 0x1D64EC), lineWidth: 2)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }
}

// MARK: - Vertical Size Slider

private struct VerticalSizeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let trackHeight: CGFloat
    @Binding var isDragging: Bool

    private let thumbSize: CGFloat = 18

    private var normalized: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
    }

    var body: some View {
        let usableHeight = max(1, trackHeight - thumbSize)
        let thumbY = (1 - normalized) * usableHeight + thumbSize * 0.5

        ZStack {
            Capsule()
                .fill(Color.black.opacity(0.15))
                .frame(width: 2.5, height: trackHeight)

            Circle()
                .fill(Color.white)
                .frame(width: thumbSize, height: thumbSize)
                .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.14), radius: 3, x: 0, y: 1)
                .position(x: 14, y: thumbY)
        }
        .frame(width: 28, height: trackHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    if !isDragging { isDragging = true }
                    let clampedY = min(trackHeight - thumbSize * 0.5, max(thumbSize * 0.5, gesture.location.y))
                    let ratio = 1.0 - Double((clampedY - thumbSize * 0.5) / usableHeight)
                    value = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                }
                .onEnded { _ in
                    isDragging = false
                }
        )
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

// MARK: - Sketch Commands & Container

public enum SketchCanvasCommand: Equatable {
    case undo
    case redo
    case clearElements
}

private struct NativeSketchCanvasView: NSViewRepresentable {
    let initialDocument: SketchDocument
    let viewportSize: CGSize
    let adaptsToViewport: Bool
    let activeTool: SketchTool
    let colorHex: String
    let lineWidth: Double
    let fontSize: Double
    let suppressHoverCursor: Bool
    @Binding var command: SketchCanvasCommand?
    let onDocumentChanged: (SketchDocument) -> Bool
    let onCanvasStateChanged: (Bool, Bool, Bool) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.borderType = .noBorder

        var resolvedDocument = initialDocument
        if adaptsToViewport && resolvedDocument.isEmpty {
            resolvedDocument.canvasSize = SketchSize.adaptedToViewport(
                viewportSize,
                fallback: resolvedDocument.canvasSize
            )
        }

        let canvas = LeafSketchCanvasNSView(
            document: resolvedDocument,
            adaptsCanvasSizeToViewport: adaptsToViewport,
            onDocumentChanged: onDocumentChanged,
            onCanvasStateChanged: onCanvasStateChanged
        )
        scroll.documentView = canvas

        DispatchQueue.main.async { [weak canvas] in
            guard let canvas = canvas, let win = canvas.window else { return }
            if win.firstResponder == nil || win.firstResponder === win {
                win.makeFirstResponder(canvas)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let canvas = scroll.documentView as? LeafSketchCanvasNSView else { return }
        canvas.activeTool = activeTool
        canvas.strokeColorHex = colorHex
        canvas.lineWidthDidUpdate(lineWidth)
        canvas.textFontSize = fontSize
        canvas.suppressHoverCursor = suppressHoverCursor
        canvas.adaptsCanvasSizeToViewport = adaptsToViewport
        if adaptsToViewport {
            canvas.adaptToViewportSize(viewportSize)
        }

        if let cmd = command {
            DispatchQueue.main.async {
                self.command = nil
            }
            canvas.execute(command: cmd)
        }
    }
}

// MARK: - CoreGraphics Interactive Canvas NSView

final class LeafSketchCanvasNSView: NSView, NSTextViewDelegate {
    private let onDocumentChanged: (SketchDocument) -> Bool
    private let onCanvasStateChanged: (Bool, Bool, Bool) -> Void

    private var document: SketchDocument
    private var hasUnsavedDocumentChanges: Bool = false
    var adaptsCanvasSizeToViewport: Bool

    private var undoStack: [SketchDocument] = []
    private var redoStack: [SketchDocument] = []
    private var commitObserver: NSObjectProtocol?
    private var trackingAreaRef: NSTrackingArea?

    var activeTool: SketchTool = .pen {
        didSet {
            if activeTool != .text { commitInlineTextEditor() }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var strokeColorHex: String = "#000000" {
        didSet {
            if oldValue != strokeColorHex { needsDisplay = true }
        }
    }
    var strokeLineWidth: Double = 6.0 {
        didSet {
            if oldValue != strokeLineWidth { needsDisplay = true }
        }
    }
    var suppressHoverCursor: Bool = false {
        didSet {
            if oldValue != suppressHoverCursor {
                if suppressHoverCursor { hoverPoint = nil }
                needsDisplay = true
            }
        }
    }
    var textFontSize: Double = 20.0

    func lineWidthDidUpdate(_ width: Double) {
        if abs(strokeLineWidth - width) > 0.01 {
            strokeLineWidth = width
        }
    }

    static func eraserDiameter(for lineWidth: Double) -> CGFloat {
        max(12.0, CGFloat(lineWidth) * 2.5 + 5.0)
    }

    private var draftElement: SketchElement?
    private var dragStartPoint: CGPoint = .zero
    private var hoverPoint: CGPoint? = nil

    private var inlineTextView: NSTextView?
    private var editingTextElementId: UUID?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(
        document: SketchDocument,
        adaptsCanvasSizeToViewport: Bool,
        onDocumentChanged: @escaping (SketchDocument) -> Bool,
        onCanvasStateChanged: @escaping (Bool, Bool, Bool) -> Void
    ) {
        self.document = document
        self.adaptsCanvasSizeToViewport = adaptsCanvasSizeToViewport
        self.onDocumentChanged = onDocumentChanged
        self.onCanvasStateChanged = onCanvasStateChanged
        let initialFrame = NSRect(
            x: 0,
            y: 0,
            width: max(document.canvasSize.width, 1),
            height: max(document.canvasSize.height, 1)
        )
        super.init(frame: initialFrame)

        commitObserver = NotificationCenter.default.addObserver(
            forName: .oneLeafCommitActiveEditors,
            object: nil,
            queue: nil
        ) { [weak self] notif in
            guard let self = self else { return }
            let context = notif.object as? EditorCommitContext
            let hadInlineEditor = (self.inlineTextView != nil)
            if hadInlineEditor {
                self.commitInlineTextEditor()
            }
            if self.hasUnsavedDocumentChanges {
                if !hadInlineEditor {
                    _ = self.commitChange()
                }
                if self.hasUnsavedDocumentChanges {
                    context?.allSucceeded = false
                }
            }
        }
    }

    deinit {
        if let obs = commitObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        if activeTool == .pen || activeTool == .eraser {
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    private func syncFrameToDocumentSize() {
        let target = NSSize(
            width: max(document.canvasSize.width, 1),
            height: max(document.canvasSize.height, 1)
        )
        if frame.size != target {
            setFrameSize(target)
        }
    }

    func adaptToViewportSize(_ viewportSize: CGSize) {
        guard adaptsCanvasSizeToViewport else { return }
        guard document.isEmpty, draftElement == nil, inlineTextView == nil else { return }
        let adapted = SketchSize.adaptedToViewport(viewportSize, fallback: document.canvasSize)
        if abs(document.canvasSize.width - adapted.width) < 0.5 &&
           abs(document.canvasSize.height - adapted.height) < 0.5 {
            syncFrameToDocumentSize()
            return
        }
        document.canvasSize = adapted
        syncFrameToDocumentSize()
        needsDisplay = true
    }

    private func pushUndoSnapshot() {
        undoStack.append(document)
        if undoStack.count > 80 { undoStack.removeFirst() }
        redoStack.removeAll()
        notifyUndoState()
    }

    private func notifyUndoState() {
        onCanvasStateChanged(!undoStack.isEmpty, !redoStack.isEmpty, !document.isEmpty)
    }

    @discardableResult
    private func commitChange() -> Bool {
        syncFrameToDocumentSize()
        needsDisplay = true
        notifyUndoState()
        let saved = onDocumentChanged(document)
        hasUnsavedDocumentChanges = !saved
        return saved
    }

    func execute(command: SketchCanvasCommand) {
        commitInlineTextEditor()
        switch command {
        case .undo:
            performUndo()
        case .redo:
            performRedo()
        case .clearElements:
            guard !document.elements.isEmpty else { return }
            pushUndoSnapshot()
            document.elements.removeAll()
            commitChange()
        }
    }

    private func performUndo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document)
        document = prev
        commitChange()
    }

    private func performRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        commitChange()
    }

    @objc func undo(_ sender: Any?) { performUndo() }
    @objc func redo(_ sender: Any?) { performRedo() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(bounds)

        let needsLayer = document.hasEraserStrokes || draftElement?.kind == .eraser
        if needsLayer {
            ctx.beginTransparencyLayer(in: dirtyRect, auxiliaryInfo: nil)
        }
        for element in document.elements {
            SketchRenderer.drawElement(element, in: ctx)
        }
        if let draft = draftElement {
            SketchRenderer.drawElement(draft, in: ctx)
        }
        if needsLayer {
            ctx.endTransparencyLayer()
        }

        if !suppressHoverCursor, let pt = hoverPoint, inlineTextView == nil {
            drawBrushCursorPreview(at: pt, in: ctx)
        }
    }

    private func drawBrushCursorPreview(at pt: CGPoint, in ctx: CGContext) {
        if activeTool == .pen {
            let diameter = max(6.0, CGFloat(strokeLineWidth))
            let r = diameter * 0.5
            let innerRect = CGRect(x: pt.x - r, y: pt.y - r, width: diameter, height: diameter)
            let outerRect = innerRect.insetBy(dx: -1.8, dy: -1.8)

            ctx.saveGState()
            ctx.setFillColor(SketchRenderer.cgColor(fromHex: strokeColorHex))
            ctx.fillEllipse(in: innerRect)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: innerRect.insetBy(dx: -0.6, dy: -0.6))
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: outerRect)
            ctx.restoreGState()
        } else if activeTool == .eraser {
            let diameter = Self.eraserDiameter(for: strokeLineWidth)
            let radius = diameter * 0.5
            let rect = CGRect(x: pt.x - radius, y: pt.y - radius, width: diameter, height: diameter)
            ctx.saveGState()
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.6).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        if inlineTextView != nil {
            commitInlineTextEditor()
        }

        switch activeTool {
        case .pen:
            draftElement = SketchElement(kind: .freehand, colorHex: strokeColorHex, lineWidth: strokeLineWidth, points: [SketchPoint(pt)])
            needsDisplay = true

        case .arrow:
            draftElement = SketchElement(kind: .arrow, colorHex: strokeColorHex, lineWidth: strokeLineWidth, startPoint: SketchPoint(pt), endPoint: SketchPoint(pt))
            needsDisplay = true

        case .rectangle:
            draftElement = SketchElement(kind: .rectangle, colorHex: strokeColorHex, lineWidth: strokeLineWidth, rect: SketchRect(x: pt.x, y: pt.y, width: 1, height: 1))
            dragStartPoint = pt
            needsDisplay = true

        case .eraser:
            guard !document.visibleElements.isEmpty else { return }
            draftElement = SketchElement(
                kind: .eraser,
                colorHex: "#000000",
                lineWidth: Double(Self.eraserDiameter(for: strokeLineWidth)),
                points: [SketchPoint(pt)]
            )
            needsDisplay = true

        case .text:
            if let hit = hitTestElement(at: pt), hit.kind == .text {
                beginInlineTextEditor(existing: hit, at: hit.rect?.cgRect.origin ?? pt)
            } else {
                beginInlineTextEditor(existing: nil, at: pt)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt

        switch activeTool {
        case .pen:
            guard var el = draftElement else { return }
            if let last = el.points?.last?.cgPoint, hypot(pt.x - last.x, pt.y - last.y) < 1.5 { return }
            el.points?.append(SketchPoint(pt))
            draftElement = el
            needsDisplay = true

        case .arrow:
            guard var el = draftElement else { return }
            el.endPoint = SketchPoint(pt)
            draftElement = el
            needsDisplay = true

        case .rectangle:
            guard var el = draftElement else { return }
            let rect = CGRect(
                x: min(dragStartPoint.x, pt.x),
                y: min(dragStartPoint.y, pt.y),
                width: abs(pt.x - dragStartPoint.x),
                height: abs(pt.y - dragStartPoint.y)
            )
            el.rect = SketchRect(rect)
            draftElement = el
            needsDisplay = true

        case .eraser:
            guard var el = draftElement else { return }
            if let last = el.points?.last?.cgPoint, hypot(pt.x - last.x, pt.y - last.y) < 1.5 { return }
            el.points?.append(SketchPoint(pt))
            draftElement = el
            needsDisplay = true

        case .text:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch activeTool {
        case .pen, .arrow, .rectangle:
            if let finished = draftElement {
                draftElement = nil
                pushUndoSnapshot()
                document.elements.append(finished)
                commitChange()
            }
        case .eraser:
            guard let finished = draftElement else { return }
            draftElement = nil
            guard eraserStrokeIntersectsAnyVisibleElement(finished) else {
                needsDisplay = true
                return
            }
            pushUndoSnapshot()
            document.elements.append(finished)
            if !SketchRenderer.hasVisibleContent(in: document) {
                document.elements.removeAll()
            }
            commitChange()
        case .text:
            break
        }
    }

    private func beginInlineTextEditor(existing: SketchElement?, at origin: CGPoint) {
        commitInlineTextEditor()
        editingTextElementId = existing?.id

        let initialRect = existing?.rect?.cgRect ?? CGRect(x: origin.x, y: origin.y - 12, width: 220, height: 40)
        let tv = NSTextView(frame: initialRect)
        tv.delegate = self
        tv.font = NSFont.systemFont(ofSize: CGFloat(existing?.fontSize ?? textFontSize), weight: .medium)
        tv.textColor = NSColor(cgColor: SketchRenderer.cgColor(fromHex: existing?.colorHex ?? strokeColorHex)) ?? .black
        tv.backgroundColor = NSColor.white.withAlphaComponent(0.95)
        tv.drawsBackground = true
        tv.wantsLayer = true
        tv.layer?.cornerRadius = 5
        tv.layer?.borderWidth = 1.0
        tv.layer?.borderColor = NSColor.controlAccentColor.cgColor
        tv.string = existing?.text ?? ""
        tv.isRichText = false

        addSubview(tv)
        inlineTextView = tv
        window?.makeFirstResponder(tv)
    }

    func commitInlineTextEditor() {
        guard let tv = inlineTextView else { return }
        let rawText = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let frame = tv.frame
        tv.removeFromSuperview()
        inlineTextView = nil

        if rawText.isEmpty {
            if let existingId = editingTextElementId {
                pushUndoSnapshot()
                document.elements.removeAll { $0.id == existingId }
                commitChange()
            }
            editingTextElementId = nil
            return
        }

        let fs = existingFontSize()
        let font = NSFont.systemFont(ofSize: CGFloat(fs), weight: .medium)
        let maxW = max(frame.width, 160)
        let measured = (rawText as NSString).boundingRect(
            with: NSSize(width: maxW, height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let fitted = CGRect(
            x: frame.origin.x,
            y: frame.origin.y,
            width: max(60, ceil(measured.width) + 16),
            height: max(28, ceil(measured.height) + 10)
        )

        pushUndoSnapshot()
        if let existingId = editingTextElementId,
           let idx = document.elements.firstIndex(where: { $0.id == existingId }) {
            document.elements[idx].text = rawText
            document.elements[idx].rect = SketchRect(fitted)
        } else {
            let el = SketchElement(
                kind: .text,
                colorHex: strokeColorHex,
                lineWidth: 1,
                rect: SketchRect(fitted),
                text: rawText,
                fontSize: textFontSize
            )
            document.elements.append(el)
        }
        editingTextElementId = nil
        commitChange()
    }

    private func existingFontSize() -> Double {
        if let id = editingTextElementId, let el = document.elements.first(where: { $0.id == id }) {
            return el.fontSize ?? textFontSize
        }
        return textFontSize
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) { return false }
            commitInlineTextEditor()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitInlineTextEditor()
            return true
        }
        return false
    }

    private func eraserStrokeIntersectsAnyVisibleElement(_ eraser: SketchElement) -> Bool {
        guard let pts = eraser.points, !pts.isEmpty else { return false }
        let radius = CGFloat(max(eraser.lineWidth, 1.0)) * 0.5
        let eraserBounds = eraser.boundingBox

        for el in document.visibleElements {
            guard el.boundingBox.intersects(eraserBounds) else { continue }
            for i in 0..<pts.count {
                let p = pts[i].cgPoint
                if element(el, isHitAt: p, tolerance: radius) {
                    return true
                }
                if i + 1 < pts.count {
                    let q = pts[i + 1].cgPoint
                    let dist = hypot(q.x - p.x, q.y - p.y)
                    let step = max(radius * 0.5, 4.0)
                    if dist > step {
                        let steps = Int(ceil(dist / step))
                        for s in 1..<steps {
                            let t = CGFloat(s) / CGFloat(steps)
                            let mid = CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
                            if element(el, isHitAt: mid, tolerance: radius) {
                                return true
                            }
                        }
                    }
                }
            }
        }
        return false
    }

    private func hitTestElement(at pt: CGPoint) -> SketchElement? {
        for el in document.elements.reversed() {
            if element(el, isHitAt: pt, tolerance: 9) { return el }
        }
        return nil
    }

    private func element(_ el: SketchElement, isHitAt pt: CGPoint, tolerance: CGFloat) -> Bool {
        switch el.kind {
        case .eraser:
            return false
        case .freehand:
            guard let pts = el.points, !pts.isEmpty else { return false }
            let threshold = tolerance + CGFloat(el.lineWidth) * 0.5
            if pts.count == 1 { return hypot(pt.x - pts[0].cgPoint.x, pt.y - pts[0].cgPoint.y) <= threshold }
            for i in 0..<(pts.count - 1) {
                if distancePointToSegment(pt, pts[i].cgPoint, pts[i + 1].cgPoint) <= threshold { return true }
            }
            return false
        case .arrow:
            guard let s = el.startPoint?.cgPoint, let e = el.endPoint?.cgPoint else { return false }
            return distancePointToSegment(pt, s, e) <= tolerance + CGFloat(el.lineWidth) * 0.5
        case .rectangle:
            guard let r = el.rect?.cgRect else { return false }
            let outer = r.insetBy(dx: -tolerance, dy: -tolerance)
            let inner = r.insetBy(dx: tolerance, dy: tolerance)
            if outer.contains(pt) {
                if inner.isEmpty || inner.width <= 0 || inner.height <= 0 { return true }
                return !inner.contains(pt)
            }
            return false
        case .text:
            return el.boundingBox.insetBy(dx: -4, dy: -4).contains(pt)
        }
    }

    private func distancePointToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
