import SwiftUI
import AppKit
import OneLeafCore

public enum NoteFormatCommand: Equatable {
    case setParagraphStyle(NoteParagraphStyle)
    case toggleBold
    case toggleItalic
    case toggleUnderline
    case toggleStrikethrough
    case toggleList(NoteListKind)
    case adjustFontSize(delta: Int)
}

@MainActor
public final class NoteFormatController: ObservableObject {
    @Published public private(set) var state = NoteFormatState()
    @Published public var isPopoverPresented = false

    public var boundItemId: UUID?
    public var onApplyCommand: ((UUID, NoteFormatCommand) -> Void)?
    public var onRestoreFocus: ((UUID) -> Void)?

    public init() {}

    public func updateState(_ newState: NoteFormatState, for itemId: UUID) {
        guard boundItemId == itemId || boundItemId == nil else { return }
        if state != newState {
            state = newState
        }
    }

    public func bind(itemId: UUID, initialState: NoteFormatState = NoteFormatState()) {
        boundItemId = itemId
        if state != initialState {
            state = initialState
        }
    }

    public func unbind(itemId: UUID) {
        if boundItemId == itemId {
            boundItemId = nil
            isPopoverPresented = false
        }
    }

    public func send(_ command: NoteFormatCommand, for itemId: UUID) {
        onApplyCommand?(itemId, command)
    }

    public func restoreEditorFocus(for itemId: UUID) {
        onRestoreFocus?(itemId)
    }
}

struct NoteFormatToolbarButton: View {
    @ObservedObject var appState: AppState
    @ObservedObject var controller: NoteFormatController
    let itemId: UUID
    @State private var hover = false

    var body: some View {
        let isActive = controller.isPopoverPresented
        let label = appState.t("action.format_text")
        Button {
            controller.isPopoverPresented.toggle()
        } label: {
            Text("Aa")
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(-0.3)
                .foregroundColor(isActive ? OL.accent : (hover ? .primary : OL.muted))
                .frame(width: OL.toolButtonSize, height: OL.toolButtonSize)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? OL.selection : (hover ? OL.hover : .clear))
                )
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help(label)
        .accessibilityLabel(Text(label))
        .popover(isPresented: $controller.isPopoverPresented, arrowEdge: .bottom) {
            NoteFormatPopoverView(
                appState: appState,
                controller: controller,
                itemId: itemId
            )
        }
        .onChange(of: controller.isPopoverPresented) { isPresented in
            if !isPresented {
                DispatchQueue.main.async {
                    controller.restoreEditorFocus(for: itemId)
                }
            }
        }
        .onChange(of: itemId) { _ in
            controller.isPopoverPresented = false
        }
    }
}

struct NoteFormatPopoverView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var controller: NoteFormatController
    let itemId: UUID

    private var state: NoteFormatState { controller.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Row 1: Paragraph styles (Title / Heading / Subheading / Body)
            HStack(spacing: 4) {
                paragraphButton(.title, titleKey: "format.title", previewSize: 16, previewWeight: .bold)
                paragraphButton(.heading, titleKey: "format.heading", previewSize: 14, previewWeight: .semibold)
                paragraphButton(.subheading, titleKey: "format.subheading", previewSize: 12.5, previewWeight: .semibold)
                paragraphButton(.body, titleKey: "format.body", previewSize: 11.5, previewWeight: .regular)
            }

            LeafDivider()

            // Row 2: Character styles (Bold / Italic / Underline / Strikethrough)
            HStack(spacing: 5) {
                charStyleButton(
                    systemName: "bold",
                    label: appState.t("format.bold"),
                    shortcut: "⌘B",
                    isActive: state.isBold
                ) {
                    controller.send(.toggleBold, for: itemId)
                }
                charStyleButton(
                    systemName: "italic",
                    label: appState.t("format.italic"),
                    shortcut: "⌘I",
                    isActive: state.isItalic
                ) {
                    controller.send(.toggleItalic, for: itemId)
                }
                charStyleButton(
                    systemName: "underline",
                    label: appState.t("format.underline"),
                    shortcut: "⌘U",
                    isActive: state.isUnderline
                ) {
                    controller.send(.toggleUnderline, for: itemId)
                }
                charStyleButton(
                    systemName: "strikethrough",
                    label: appState.t("format.strikethrough"),
                    shortcut: nil,
                    isActive: state.isStrikethrough
                ) {
                    controller.send(.toggleStrikethrough, for: itemId)
                }
            }

            // Row 3: Lists (Bullet / Ordered / Checklist)
            HStack(spacing: 5) {
                listStyleButton(
                    systemName: "list.bullet",
                    label: appState.t("format.bullet_list"),
                    shortcut: nil,
                    isActive: state.activeListKind == .bullet
                ) {
                    controller.send(.toggleList(.bullet), for: itemId)
                }
                listStyleButton(
                    systemName: "list.number",
                    label: appState.t("format.ordered_list"),
                    shortcut: nil,
                    isActive: state.activeListKind == .ordered
                ) {
                    controller.send(.toggleList(.ordered), for: itemId)
                }
                listStyleButton(
                    systemName: "checklist",
                    label: appState.t("format.checklist"),
                    shortcut: "⌘L",
                    isActive: state.activeListKind == .checklist
                ) {
                    controller.send(.toggleList(.checklist), for: itemId)
                }
            }

            LeafDivider()

            // Row 4: Font size stepper (10...48pt, step 1pt)
            HStack(spacing: 8) {
                Text(appState.t("format.font_size"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(OL.muted)

                Spacer(minLength: 8)

                sizeStepButton(
                    systemName: "minus",
                    label: appState.t("format.decrease_size"),
                    disabled: state.fontSize <= Int(NoteCharacterAttributes.minFontSize)
                ) {
                    controller.send(.adjustFontSize(delta: -1), for: itemId)
                }

                Text(String(format: appState.t("format.size_pt"), state.fontSize))
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundColor(.primary)
                    .frame(minWidth: 46)
                    .accessibilityLabel(Text("\(appState.t("format.font_size")) \(String(format: appState.t("format.size_pt"), state.fontSize))"))

                sizeStepButton(
                    systemName: "plus",
                    label: appState.t("format.increase_size"),
                    disabled: state.fontSize >= Int(NoteCharacterAttributes.maxFontSize)
                ) {
                    controller.send(.adjustFontSize(delta: 1), for: itemId)
                }
            }
        }
        .padding(12)
        .frame(width: 268)
        .background(OL.surface)
    }

    private func paragraphButton(
        _ style: NoteParagraphStyle,
        titleKey: String,
        previewSize: CGFloat,
        previewWeight: Font.Weight
    ) -> some View {
        let isActive = state.paragraphStyle == style
        let label = appState.t(titleKey)
        return Button {
            controller.send(.setParagraphStyle(style), for: itemId)
        } label: {
            Text(label)
                .font(.system(size: previewSize, weight: previewWeight))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(isActive ? OL.accent : .primary)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? OL.selection : OL.fieldFill.opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isActive ? OL.accent.opacity(0.35) : Color.clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func charStyleButton(
        systemName: String,
        label: String,
        shortcut: String?,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let help = shortcut.map { "\(label) (\($0))" } ?? label
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(isActive ? OL.accent : .primary)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? OL.selection : OL.fieldFill.opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isActive ? OL.accent.opacity(0.35) : Color.clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func listStyleButton(
        systemName: String,
        label: String,
        shortcut: String?,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let help = shortcut.map { "\(label) (\($0))" } ?? label
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(isActive ? OL.accent : .primary)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? OL.selection : OL.fieldFill.opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isActive ? OL.accent.opacity(0.35) : Color.clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func sizeStepButton(
        systemName: String,
        label: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(disabled ? OL.muted.opacity(0.5) : .primary)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(OL.fieldFill.opacity(disabled ? 0.35 : 0.7))
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(label)
        .accessibilityLabel(Text(label))
    }
}
