import SwiftUI
import AppKit
import OneLeafCore

struct CardDragHandle: View {
    @ObservedObject var appState: AppState
    let item: LeafItem

    var body: some View {
        Image(systemName: OL.icon(for: item.kind))
            .font(.system(size: OL.toolIconSize, weight: .medium))
            .foregroundColor(OL.color(for: item.kind))
            .frame(width: 26, height: OL.toolButtonSize)
            .overlay {
                NativeDraggableSurface(item: { item }, appState: appState) {
                    Color.clear
                }
            }
            .help(appState.t("action.drag_handle"))
            .accessibilityLabel(Text(appState.t("action.drag_handle")))
    }
}

/// Click-to-edit single-line title control modeled after macOS Notes / Finder inline renaming.
struct EditableTitleView: View {
    let targetId: UUID
    let displayTitle: String
    let editableInitialText: String
    let placeholder: String
    let renameHint: String
    let onCommit: (String) -> Void

    @State private var isEditing = false
    @State private var isHovered = false
    @State private var draftText = ""

    var body: some View {
        Group {
            if isEditing {
                InlineTitleTextField(
                    text: $draftText,
                    placeholder: placeholder,
                    onCommit: { finalText in
                        isEditing = false
                        onCommit(finalText)
                    },
                    onCancel: {
                        isEditing = false
                    }
                )
                .frame(height: 18)
                .padding(.horizontal, 7)
                .frame(minWidth: 96, idealWidth: 180, maxWidth: 280, minHeight: 24, maxHeight: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(OL.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(OL.accent.opacity(0.65), lineWidth: 1)
                )
            } else {
                Button {
                    beginEditing()
                } label: {
                    Text(displayTitle.isEmpty ? placeholder : displayTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(displayTitle.isEmpty ? OL.muted : .primary)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isHovered ? OL.hover : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help(renameHint)
                .accessibilityLabel(Text(displayTitle.isEmpty ? placeholder : displayTitle))
                .accessibilityHint(Text(renameHint))
            }
        }
        .onChange(of: targetId) { _ in
            isEditing = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .oneLeafRenameActiveItem)) { notif in
            if let requestedId = notif.object as? UUID, requestedId != targetId {
                return
            }
            beginEditing()
        }
    }

    private func beginEditing() {
        draftText = editableInitialText
        isEditing = true
    }
}

private struct InlineTitleTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false

        context.coordinator.textField = field
        context.coordinator.registerCommitObserver()

        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
            if !field.stringValue.isEmpty {
                field.currentEditor()?.selectAll(nil)
            }
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.placeholderString = placeholder
        if nsView.currentEditor() == nil && nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineTitleTextField
        weak var textField: NSTextField?
        private var finished = false
        private var commitObserver: NSObjectProtocol?

        init(_ parent: InlineTitleTextField) {
            self.parent = parent
        }

        deinit {
            if let obs = commitObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        func registerCommitObserver() {
            commitObserver = NotificationCenter.default.addObserver(
                forName: .oneLeafCommitActiveEditors,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.finishCommit()
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            finishCommit()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if textView.hasMarkedText() { return false }
                finishCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if textView.hasMarkedText() { return false }
                finishCancel()
                return true
            }
            return false
        }

        private func finishCommit() {
            guard !finished else { return }
            finished = true
            let value = textField?.stringValue ?? parent.text
            parent.text = value
            parent.onCommit(value)
        }

        private func finishCancel() {
            guard !finished else { return }
            finished = true
            parent.onCancel()
        }
    }
}

/// Top-level two-button switcher for creating / switching between note and sketch.
struct CreateModeSwitcher: View {
    @ObservedObject var appState: AppState
    @State private var hoveredTarget: Target? = nil

    private enum Target {
        case note
        case sketch
    }

    static let width: CGFloat = 62

    private var isSketchActive: Bool {
        appState.unsavedSketchDraft != nil || appState.activeItem?.kind == .sketch
    }

    private var isNoteActive: Bool {
        appState.unsavedSketchDraft == nil && appState.activeItem?.kind == .note
    }

    var body: some View {
        HStack(spacing: 2) {
            segment(
                target: .note,
                systemName: "square.and.pencil",
                helpText: "\(appState.t("action.new_note")) (⌘N)",
                label: appState.t("action.new_note"),
                isActive: isNoteActive
            ) {
                appState.createNewNote()
            }
            segment(
                target: .sketch,
                systemName: "scribble",
                helpText: "\(appState.t("action.new_sketch")) (⇧⌘D)",
                label: appState.t("action.new_sketch"),
                isActive: isSketchActive
            ) {
                appState.createNewSketch()
            }
        }
        .padding(2)
        .frame(height: OL.toolButtonSize)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(OL.fieldFill.opacity(0.75))
        )
    }

    private func segment(
        target: Target,
        systemName: String,
        helpText: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredTarget == target
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(isActive ? OL.accent : (isHovered ? .primary : OL.muted))
                .frame(width: 28, height: OL.toolButtonSize - 4)
                .contentShape(Rectangle())
                .background {
                    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                    if isActive {
                        shape.fill(OL.rowSelection)
                            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 0.5)
                            .overlay(shape.strokeBorder(OL.hairline.opacity(0.8), lineWidth: 0.75))
                    } else if isHovered {
                        shape.fill(OL.hover)
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                if hovering {
                    hoveredTarget = target
                } else if hoveredTarget == target {
                    hoveredTarget = nil
                }
            }
        }
        .help(helpText)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
