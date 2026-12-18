import SwiftUI
import AppKit
import UniformTypeIdentifiers
import OneLeafCore

public struct MainWorkspaceView: View {
    @ObservedObject public var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isWindowDropTargeted = false

    public var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 630
            let sidebarWidth: CGFloat = compact ? 238 : min(268, max(224, geo.size.width * 0.28))
            let sidebarVisible = !appState.isSidebarCollapsed
            let inset = sidebarVisible && !compact ? sidebarWidth : 0
            let available = geo.size.width - inset

            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    titleBar(width: available, standalone: inset == 0)
                    contentStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .leafSurface()
                        .padding(.leading, inset == 0 ? 10 : 2)
                        .padding([.trailing, .bottom], 10)
                }
                .padding(.leading, inset)
                .accessibilityHidden(compact && sidebarVisible)

                if sidebarVisible {
                    if compact {
                        Color.black.opacity(0.23)
                            .onTapGesture { appState.toggleSidebar() }
                            .transition(.opacity)
                    }
                    InboxSidebarView(appState: appState, autoCollapseOnSelect: compact)
                        .frame(width: sidebarWidth)
                        .background {
                            if compact {
                                OL.backdrop.shadow(color: .black.opacity(0.16), radius: 12, x: 4)
                            }
                        }
                        .transition(.move(edge: .leading))
                }
            }
            .background(OL.backdrop)
            .overlay(alignment: .bottomTrailing) {
                if let toast = appState.toast {
                    toastBannerView(toast)
                        .padding(18)
                        .transition(.opacity)
                }
            }
            .overlay {
                if isWindowDropTargeted && !DragOutHelper.shared.isInternalDragActive {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(OL.paper.opacity(0.92))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(OL.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                            VStack(spacing: 10) {
                                Image(systemName: "tray.and.arrow.down").font(.system(size: 32))
                                Text(appState.t("action.drop")).font(.headline)
                            }
                            .foregroundColor(OL.accent)
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: appState.isSidebarCollapsed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: appState.toast)
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(OL.accent)
        .onDrop(of: [.fileURL, .image, .url, .plainText], isTargeted: $isWindowDropTargeted) { providers in
            handleExternalDrop(providers: providers)
        }
        .alert(
            appState.t("delete.confirm_title"),
            isPresented: Binding(
                get: { appState.pendingDeleteId != nil },
                set: { if !$0 { appState.pendingDeleteId = nil } }
            )
        ) {
            Button(appState.t("action.cancel"), role: .cancel) {
                appState.pendingDeleteId = nil
            }
            Button(appState.t("action.delete"), role: .destructive) {
                appState.confirmPendingDelete()
            }
        } message: {
            Text(appState.t("delete.confirm_message"))
        }
    }

    private func titleBar(width: CGFloat, standalone: Bool) -> some View {
        let leadingUsed: CGFloat = (standalone ? 78 + OL.toolButtonSize + 5 : 8) + CreateModeSwitcher.width + 5
        let room = width - leadingUsed
        return HStack(spacing: 5) {
            if standalone {
                OLIconButton(
                    systemName: "sidebar.left",
                    helpText: "\(appState.t("sidebar.inbox")) (⌘\\)"
                ) { appState.toggleSidebar() }
            }
            CreateModeSwitcher(appState: appState)

            if let active = appState.activeItem {
                if room >= 292 {
                    CardDragHandle(appState: appState, item: active)
                }
                let fallbackTitle = active.kind == .note
                    ? appState.t("note.untitled")
                    : appState.t("kind.\(active.kind.rawValue)")
                EditableTitleView(
                    targetId: active.id,
                    displayTitle: active.displayTitle,
                    editableInitialText: active.displayTitle,
                    placeholder: fallbackTitle,
                    renameHint: appState.t("action.rename_hint")
                ) { newTitle in
                    appState.renameItem(id: active.id, title: newTitle)
                }
                Spacer(minLength: 0)
            } else if let draft = appState.unsavedSketchDraft {
                EditableTitleView(
                    targetId: draft.id,
                    displayTitle: draft.customTitle ?? appState.t("kind.sketch"),
                    editableInitialText: draft.customTitle ?? "",
                    placeholder: appState.t("kind.sketch"),
                    renameHint: appState.t("action.rename_hint")
                ) { newTitle in
                    appState.renameUnsavedSketchDraft(title: newTitle)
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
            }

            if let active = appState.activeItem {
                if active.kind == .note {
                    OLIconButton(
                        systemName: "checklist",
                        helpText: "\(appState.t("action.toggle_checklist")) (⌘L)"
                    ) {
                        NotificationCenter.default.post(name: .oneLeafToggleChecklist, object: active.id)
                    }
                }
                OLIconButton(
                    systemName: "trash",
                    helpText: "\(appState.t("action.delete")) (⌘⌫)"
                ) {
                    appState.requestDelete(id: active.id)
                }
                Button(action: { _ = appState.copyActiveItem(andHide: true) }) {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12.5, weight: .medium))
                        if room >= 370 {
                            Text(appState.t("action.copy_and_hide"))
                        }
                        if room >= 255 {
                            Text("⌘↩").font(.system(size: 10.5, weight: .medium)).opacity(0.85)
                        }
                    }
                    .fixedSize()
                }
                .buttonStyle(.olProminent)
                .help("\(appState.t("action.copy_and_hide")) (⌘↩)")
                .accessibilityLabel(Text(appState.t("action.copy_and_hide")))
            } else if appState.unsavedSketchDraft != nil {
                OLIconButton(
                    systemName: "xmark",
                    helpText: appState.t("action.close")
                ) {
                    appState.discardUnsavedSketchDraft()
                }
            }
        }
        .padding(.leading, standalone ? 78 : 8)
        .padding(.trailing, 14)
        .frame(height: OL.titleHeight)
    }

    private var activeSketchTarget: (id: UUID, item: LeafItem?)? {
        if let draft = appState.unsavedSketchDraft {
            return (draft.id, nil)
        }
        if let active = appState.activeItem, active.kind == .sketch {
            return (active.id, active)
        }
        return nil
    }

    @ViewBuilder
    private var contentStage: some View {
        // Keep unsaved draft sketches and persisted sketches in the same structural branch
        // so first-edit persistence preserves the NSView instance, undo stack, and tool state.
        if let sketchTarget = activeSketchTarget {
            SketchEditorContainerView(appState: appState, itemId: sketchTarget.id, item: sketchTarget.item)
        } else if let active = appState.activeItem {
            switch active.kind {
            case .note:
                NoteEditorContainerView(appState: appState, item: active)
            case .sketch:
                EmptyView()
            case .image:
                ImageCardDetailView(appState: appState, item: active)
            case .file:
                FileCardDetailView(appState: appState, item: active)
            }
        } else {
            OLEmptyState(
                systemImage: "leaf.fill",
                title: appState.t("app.tagline"),
                subtitle: appState.t("sidebar.empty_subtitle")
            ) {
                HStack(spacing: 10) {
                    Button(action: { appState.createNewNote() }) {
                        Label(appState.t("action.new_note"), systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.olProminent)
                    Button(action: { appState.createNewSketch() }) {
                        Label(appState.t("action.new_sketch"), systemImage: "scribble")
                    }
                    .buttonStyle(.olSoft)
                }
            }
        }
    }

    private func toastBannerView(_ toast: ToastMessage) -> some View {
        HStack(spacing: 9) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundColor(toast.isError ? .orange : OL.accent)

            Text(toast.text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(2)

            Button(action: { appState.dismissToast() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .leafSurface(OL.surface, radius: 10)
    }

    private func handleExternalDrop(providers: [NSItemProvider]) -> Bool {
        guard !DragOutHelper.shared.isInternalDragActive else { return false }
        let editingNoteId = (appState.activeItem?.kind == .note) ? appState.activeItemId : nil

        let dragPB = NSPasteboard(name: .drag)
        let ingested = appState.ingestPasteboard(dragPB, whileEditingNoteId: editingNoteId)
        if ingested > 0 {
            return true
        }

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var fileURL: URL?
                    if let data = item as? Data {
                        fileURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        fileURL = url
                    }
                    guard let url = fileURL else { return }
                    DispatchQueue.main.async {
                        appState.addExternalFileFromDrop(url: url, whileEditingNoteId: editingNoteId)
                    }
                }
            }
        }
        return true
    }
}
