import SwiftUI
import AppKit
import OneLeafCore

/// Wraps any SwiftUI row or preview card so the entire surface supports natural mouse drag-out
/// to Finder or other apps (strict copy semantics) without interfering with clicks or context menus.
public struct NativeDraggableSurface<Content: View>: NSViewRepresentable {
    public let itemProvider: () -> LeafItem
    public let appState: AppState
    public let onClick: ((Int) -> Void)?
    public let content: Content

    public init(
        item: @escaping () -> LeafItem,
        appState: AppState,
        onClick: ((Int) -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.itemProvider = item
        self.appState = appState
        self.onClick = onClick
        self.content = content()
    }

    public func makeNSView(context: Context) -> DraggableSurfaceNSView<Content> {
        let view = DraggableSurfaceNSView(rootView: content)
        view.configure(itemProvider: itemProvider, appState: appState, onClick: onClick)
        return view
    }

    public func updateNSView(_ nsView: DraggableSurfaceNSView<Content>, context: Context) {
        nsView.update(rootView: content, itemProvider: itemProvider, appState: appState, onClick: onClick)
    }
}

public final class DraggableSurfaceNSView<Content: View>: NSView {
    private let hostingView: NSHostingView<Content>
    private var itemProvider: (() -> LeafItem)?
    private weak var appState: AppState?
    private var onClick: ((Int) -> Void)?
    private var mouseDownEvent: NSEvent?
    private var didStartDrag = false

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        itemProvider: @escaping () -> LeafItem,
        appState: AppState,
        onClick: ((Int) -> Void)?
    ) {
        self.itemProvider = itemProvider
        self.appState = appState
        self.onClick = onClick
    }

    func update(
        rootView: Content,
        itemProvider: @escaping () -> LeafItem,
        appState: AppState,
        onClick: ((Int) -> Void)?
    ) {
        hostingView.rootView = rootView
        self.itemProvider = itemProvider
        self.appState = appState
        self.onClick = onClick
    }

    public override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        didStartDrag = false
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent, !didStartDrag, let state = appState, let provider = itemProvider else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) >= 5 else { return }

        didStartDrag = true
        mouseDownEvent = nil

        MainActor.assumeIsolated {
            guard state.commitAllPendingEdits() else { return }
            let item = provider()
            DragOutHelper.shared.beginDragSession(
                item: item,
                repository: state.repository,
                from: self,
                event: down,
                onMovedOut: { [weak state] in
                    state?.removeItemAfterMoveOut(id: item.id)
                },
                onFailure: { [weak state] failure in
                    Task { @MainActor in
                        state?.reportDragFailure(failure)
                    }
                }
            )
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownEvent = nil
            didStartDrag = false
        }
        guard !didStartDrag else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            onClick?(event.clickCount)
        }
    }
}
