import Foundation
import AppKit
import SwiftUI
import OneLeafCore

public struct ToastMessage: Identifiable, Equatable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

public final class EditorCommitContext {
    public var allSucceeded: Bool = true
    public var failedNoteItemIds: Set<UUID> = []

    public init() {}
}

public struct UnsavedSketchDraft: Equatable {
    public let id: UUID
    public var document: SketchDocument
    public var customTitle: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        document: SketchDocument = SketchDocument(),
        customTitle: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.document = document
        self.customTitle = customTitle
        self.createdAt = createdAt
    }
}

public extension Notification.Name {
    static let oneLeafCommitActiveEditors = Notification.Name("OneLeafCommitActiveEditors")
    static let oneLeafFocusSearch = Notification.Name("OneLeafFocusSearch")
    static let oneLeafRenameActiveItem = Notification.Name("OneLeafRenameActiveItem")
}

@MainActor
public final class AppState: ObservableObject {
    public let repository: LeafRepository

    @Published public var items: [LeafItem] = []
    @Published public var settings: AppSettings
    @Published public var activeItemId: UUID?
    /// Newly created sketch kept purely in memory until the user actually draws something.
    @Published public var unsavedSketchDraft: UnsavedSketchDraft? = nil
    @Published public var searchQuery: String = ""
    @Published public var selectedKindFilter: LeafItemKind? = nil
    @Published public var isSidebarCollapsed: Bool

    /// Most recent save failure description, cleared on next successful save.
    public private(set) var lastSaveErrorMessage: String? = nil

    @Published public var pendingDeleteId: UUID? = nil
    @Published public var toast: ToastMessage? = nil
    @Published public var statusRefreshToken: Int = 0
    @Published public var hotkeyRegistrationFailed: Bool = false

    public let noteFormatController = NoteFormatController()

    public var onSettingsChanged: ((AppSettings) -> Void)?
    public var onShortcutRecordingChanged: ((Bool) -> Void)?
    public var onRequestHideMainWindow: (() -> Void)?
    public var onRequestOpenSettings: (() -> Void)?

    private var toastDismissWork: DispatchWorkItem?
    private var hasPendingCursorSave: Bool = false
    private var noteSaveScheduler: NoteSaveScheduler!
    private var activeItemIdBeforeSketchDraft: UUID? = nil

    public init(repository: LeafRepository) {
        self.repository = repository
        self.settings = repository.settings
        self.isSidebarCollapsed = repository.workspaceState.isSidebarCollapsed

        self.noteSaveScheduler = NoteSaveScheduler(delay: 0.18, queue: .main) { [weak self] entry in
            MainActor.assumeIsolated {
                self?.persistNoteCommit(entry) ?? false
            }
        }

        reloadFromRepository()

        if let lastId = repository.workspaceState.activeItemId,
           repository.item(for: lastId) != nil {
            self.activeItemId = lastId
        } else if let first = items.first {
            self.activeItemId = first.id
        } else if let initialNote = try? repository.createOrReuseEmptyNote() {
            reloadFromRepository()
            self.activeItemId = initialNote.id
        }
    }

    public func t(_ key: String) -> String {
        L10n.t(key)
    }

    public func reloadFromRepository() {
        self.items = repository.sortedItems()
        self.settings = repository.settings
        self.statusRefreshToken &+= 1
    }

    public var visibleItems: [LeafItem] {
        repository.filteredItems(query: searchQuery, kind: selectedKindFilter)
    }

    public var hasActiveFilter: Bool {
        !searchQuery.isEmpty || selectedKindFilter != nil
    }

    public func toggleKindFilter(_ kind: LeafItemKind?) {
        if let kind, selectedKindFilter == kind {
            selectedKindFilter = nil
        } else {
            selectedKindFilter = kind
        }
    }

    public func clearFilters() {
        searchQuery = ""
        selectedKindFilter = nil
    }

    private func ensureKindFilterAllows(_ kind: LeafItemKind) {
        if let filter = selectedKindFilter, filter != kind {
            selectedKindFilter = nil
        }
    }

    public var activeItem: LeafItem? {
        guard let id = activeItemId else { return nil }
        return items.first { $0.id == id }
    }

    // MARK: - Unified Edit Commit Mechanism

    /// Synchronously commits all active editor buffers (inline canvas text editors + debounced note saves + cursor state).
    @discardableResult
    public func commitAllPendingEdits() -> Bool {
        let context = EditorCommitContext()
        NotificationCenter.default.post(name: .oneLeafCommitActiveEditors, object: context)
        let notesSaved = flushPendingNoteSaves(skipping: context.failedNoteItemIds)
        let cursorSaved = flushPendingCursorSave()
        let ok = context.allSucceeded && notesSaved && cursorSaved
        if ok {
            lastSaveErrorMessage = nil
        }
        return ok
    }

    @discardableResult
    public func flushPendingNoteSaves(skipping skippedItemIds: Set<UUID> = []) -> Bool {
        noteSaveScheduler.flushAll(skipping: skippedItemIds)
    }

    private func flushPendingCursorSave() -> Bool {
        guard hasPendingCursorSave else { return true }
        do {
            try repository.saveManifest()
            hasPendingCursorSave = false
            return true
        } catch {
            lastSaveErrorMessage = error.localizedDescription
            showErrorToast(t("toast.save_failed"), error: error)
            return false
        }
    }

    private func persistNoteCommit(_ entry: NoteSaveScheduler.PendingSave) -> Bool {
        do {
            try repository.updateNoteText(
                itemId: entry.itemId,
                text: entry.text,
                format: entry.format,
                noteState: entry.noteState,
                touchUpdatedAt: true
            )
            lastSaveErrorMessage = nil
            reloadFromRepository()
            return true
        } catch {
            lastSaveErrorMessage = error.localizedDescription
            showErrorToast(t("toast.save_failed"), error: error)
            return false
        }
    }

    // MARK: - Selection & Navigation

    public func selectItem(_ id: UUID) {
        guard commitAllPendingEdits() else { return }
        if unsavedSketchDraft != nil {
            unsavedSketchDraft = nil
            activeItemIdBeforeSketchDraft = nil
        }
        activeItemId = id
        persistWorkspaceActiveItem(id)
    }

    private func persistWorkspaceActiveItem(_ id: UUID?) {
        try? repository.updateWorkspaceState { state in
            state.activeItemId = id
        }
    }

    public func toggleSidebar() {
        isSidebarCollapsed.toggle()
        do {
            try repository.updateWorkspaceState { state in
                state.isSidebarCollapsed = isSidebarCollapsed
            }
        } catch {
            showErrorToast(t("toast.save_failed"), error: error)
        }
    }

    // MARK: - Creation

    public func createNewNote() {
        guard commitAllPendingEdits() else { return }
        if unsavedSketchDraft != nil {
            unsavedSketchDraft = nil
            activeItemIdBeforeSketchDraft = nil
        }
        do {
            let note = try repository.createOrReuseEmptyNote()
            ensureKindFilterAllows(.note)
            reloadFromRepository()
            selectItem(note.id)
        } catch {
            showErrorToast(t("toast.action_failed"), error: error)
        }
    }

    public func createNewSketch() {
        guard commitAllPendingEdits() else { return }
        if unsavedSketchDraft != nil {
            return
        }
        activeItemIdBeforeSketchDraft = activeItemId
        activeItemId = nil
        ensureKindFilterAllows(.sketch)
        unsavedSketchDraft = UnsavedSketchDraft()
    }

    public func discardUnsavedSketchDraft() {
        guard unsavedSketchDraft != nil else { return }
        unsavedSketchDraft = nil
        let previousId = activeItemIdBeforeSketchDraft
        activeItemIdBeforeSketchDraft = nil
        if activeItemId == nil {
            if let prev = previousId, items.contains(where: { $0.id == prev }) {
                activeItemId = prev
            } else if let first = items.first {
                activeItemId = first.id
            }
        }
    }

    @discardableResult
    public func ingestPasteboard(_ pb: NSPasteboard, whileEditingNoteId: UUID? = nil) -> Int {
        if whileEditingNoteId == nil {
            guard commitAllPendingEdits() else { return 0 }
        }
        do {
            let created = try PasteboardService.ingestPasteboard(pb, into: repository)
            guard !created.isEmpty else { return 0 }
            reloadFromRepository()
            handleNewlyStagedItems(created, whileEditingNoteId: whileEditingNoteId)
            return created.count
        } catch {
            showErrorToast(t("toast.action_failed"), error: error)
            return 0
        }
    }

    public func addExternalFileFromDrop(url: URL, whileEditingNoteId: UUID?) {
        if whileEditingNoteId == nil {
            guard commitAllPendingEdits() else { return }
        }
        do {
            let created = try repository.importExternalURL(url)
            reloadFromRepository()
            handleNewlyStagedItems([created], whileEditingNoteId: whileEditingNoteId)
        } catch {
            showErrorToast(t("toast.action_failed"), error: error)
        }
    }

    private func handleNewlyStagedItems(_ created: [LeafItem], whileEditingNoteId: UUID?) {
        if let draftId = whileEditingNoteId,
           let draft = repository.item(for: draftId),
           draft.kind == .note {
            showToast(ToastMessage(text: t("toast.staged_independent")))
        } else if let first = created.first {
            ensureKindFilterAllows(first.kind)
            selectItem(first.id)
            showToast(ToastMessage(text: t("toast.staged")))
        }
    }

    // MARK: - Editing Notes & Sketches

    public func noteContentResult(for itemId: UUID) -> LeafContentLoadResult<NoteLoadedContent> {
        repository.readNoteContentResult(for: itemId)
    }

    public func noteTextResult(for itemId: UUID) -> LeafContentLoadResult<String> {
        repository.readNoteTextResult(for: itemId)
    }

    public func noteText(for itemId: UUID) -> String {
        if let pending = noteSaveScheduler.pendingSave(for: itemId) {
            return pending.text
        }
        return repository.readNoteText(for: itemId)
    }

    public func pendingNoteSave(for itemId: UUID) -> NoteSaveScheduler.PendingSave? {
        noteSaveScheduler.pendingSave(for: itemId)
    }

    public func isNoteDirty(itemId: UUID, currentText: String, currentFormat: NoteFormatDocument?) -> Bool {
        if noteSaveScheduler.hasPendingSave(for: itemId) {
            return true
        }
        if repository.cachedNoteText(for: itemId) != currentText {
            return true
        }
        return !NoteFormatDocument.semanticallyEqual(repository.cachedNoteFormat(for: itemId), currentFormat)
    }

    public func updateNoteText(
        itemId: UUID,
        text: String,
        format: NoteFormatDocument?,
        noteState: NoteEditorState
    ) {
        noteSaveScheduler.schedule(itemId: itemId, text: text, format: format, noteState: noteState)
    }

    @discardableResult
    public func saveNoteImmediately(
        itemId: UUID,
        text: String,
        format: NoteFormatDocument?,
        noteState: NoteEditorState
    ) -> Bool {
        noteSaveScheduler.cancel(itemId: itemId)
        do {
            try repository.updateNoteText(
                itemId: itemId,
                text: text,
                format: format,
                noteState: noteState,
                touchUpdatedAt: true
            )
            lastSaveErrorMessage = nil
            reloadFromRepository()
            return true
        } catch {
            noteSaveScheduler.retainFailedSave(itemId: itemId, text: text, format: format, noteState: noteState)
            lastSaveErrorMessage = error.localizedDescription
            showErrorToast(t("toast.save_failed"), error: error)
            return false
        }
    }

    /// Updates cursor state in memory; persisted lazily on card switch, hide, or quit.
    public func updateNoteCursorOnly(itemId: UUID, noteState: NoteEditorState) {
        try? repository.updateNoteState(itemId: itemId, noteState: noteState, persist: false)
        hasPendingCursorSave = true
    }

    public func sketchDocumentResult(for itemId: UUID) -> LeafContentLoadResult<SketchDocument> {
        if let draft = unsavedSketchDraft, draft.id == itemId {
            return .loaded(draft.document)
        }
        return repository.loadSketchDocumentResult(for: itemId)
    }

    @discardableResult
    public func saveSketchDocument(itemId: UUID, document: SketchDocument) -> Bool {
        do {
            if var draft = unsavedSketchDraft, draft.id == itemId {
                if document.isEmpty {
                    draft.document = document
                    unsavedSketchDraft = draft
                    return true
                }
                let created = try repository.createSketch(
                    id: draft.id,
                    document: document,
                    defaultTitle: nil,
                    customTitle: draft.customTitle
                )
                unsavedSketchDraft = nil
                activeItemIdBeforeSketchDraft = nil
                lastSaveErrorMessage = nil
                ensureKindFilterAllows(.sketch)
                reloadFromRepository()
                activeItemId = created.id
                persistWorkspaceActiveItem(created.id)
                return true
            }
            try repository.saveSketchDocument(itemId: itemId, document: document)
            lastSaveErrorMessage = nil
            reloadFromRepository()
            return true
        } catch {
            lastSaveErrorMessage = error.localizedDescription
            showErrorToast(t("toast.save_failed"), error: error)
            return false
        }
    }

    public func renameItem(id: UUID, title: String) {
        let cleaned = LeafRepository.sanitizeCustomTitle(title)
        if let current = repository.item(for: id),
           current.customTitle == nil,
           cleaned == current.autoTitle {
            return
        }
        do {
            try repository.updateCustomTitle(itemId: id, title: cleaned)
            lastSaveErrorMessage = nil
            reloadFromRepository()
        } catch {
            lastSaveErrorMessage = error.localizedDescription
            showErrorToast(t("toast.save_failed"), error: error)
        }
    }

    public func renameUnsavedSketchDraft(title: String) {
        guard var draft = unsavedSketchDraft else { return }
        let cleaned = LeafRepository.sanitizeCustomTitle(title)
        draft.customTitle = (cleaned == t("kind.sketch")) ? nil : cleaned
        unsavedSketchDraft = draft
    }

    // MARK: - File References

    public func fileStatus(for item: LeafItem) -> FileAvailabilityStatus {
        repository.fileStatus(for: item)
    }

    // MARK: - Deletion

    public func requestDelete(id: UUID) {
        _ = commitAllPendingEdits()
        if let item = repository.item(for: id),
           repository.isEffectivelyEmptyNote(item) || repository.isEffectivelyEmptySketch(item) {
            deleteItemImmediately(id: id)
            return
        }
        pendingDeleteId = id
    }

    public func confirmPendingDelete() {
        guard let id = pendingDeleteId else { return }
        pendingDeleteId = nil
        deleteItemImmediately(id: id)
    }

    public func removeItemAfterMoveOut(id: UUID) {
        guard repository.item(for: id) != nil else { return }
        if pendingDeleteId == id {
            pendingDeleteId = nil
        }
        deleteItemImmediately(id: id)
    }

    private func deleteItemImmediately(id: UUID) {
        noteSaveScheduler.cancel(itemId: id)
        do {
            try repository.deleteItems(ids: [id])
            reloadFromRepository()
            if activeItemId == id {
                activeItemId = items.first?.id
                persistWorkspaceActiveItem(activeItemId)
            }
        } catch {
            showErrorToast(t("toast.action_failed"), error: error)
        }
    }

    @discardableResult
    public func pruneEmptyTransientDrafts(excludingActive: Bool = true) -> Bool {
        guard commitAllPendingEdits() else { return false }
        if !excludingActive {
            unsavedSketchDraft = nil
            activeItemIdBeforeSketchDraft = nil
        }
        _ = try? repository.pruneEmptyTransientDrafts(excluding: excludingActive ? activeItemId : nil)
        reloadFromRepository()
        return true
    }

    // MARK: - Copy & Export

    @discardableResult
    public func copyItem(_ item: LeafItem, andHide: Bool = false) -> Bool {
        guard commitAllPendingEdits() else { return false }
        if let failure = PasteboardService.copyItem(item, repository: repository) {
            if !failure.itemTitle.isEmpty {
                showToast(ToastMessage(text: String(format: t("toast.copy_failed_items"), failure.itemTitle), isError: true))
            } else {
                showToast(ToastMessage(text: t("toast.copy_failed"), isError: true))
            }
            return false
        }
        if andHide {
            onRequestHideMainWindow?()
        } else {
            showToast(ToastMessage(text: t("toast.copied")))
        }
        return true
    }

    @discardableResult
    public func copyActiveItem(andHide: Bool = false) -> Bool {
        guard let active = activeItem else { return false }
        return copyItem(active, andHide: andHide)
    }

    public func reportDragFailure(_ failure: ExportItemFailure) {
        let msg = String(format: t("toast.export_failed"), failure.itemTitle)
        showToast(ToastMessage(text: msg, isError: true))
    }

    // MARK: - Settings

    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        do {
            try repository.updateSettings(transform)
            reloadFromRepository()
            onSettingsChanged?(settings)
        } catch {
            showErrorToast(t("toast.save_failed"), error: error)
        }
    }

    public func revealDataFolderInFinder() {
        NSWorkspace.shared.open(repository.layout.baseDirectory)
    }

    // MARK: - Toast

    public func showToast(_ message: ToastMessage) {
        toastDismissWork?.cancel()
        toast = message
        let duration: TimeInterval = message.isError ? 4.5 : 2.2
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.2)) {
                self?.toast = nil
            }
        }
        toastDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    public func showErrorToast(_ formatKey: String, error: Error) {
        let msg = String(format: formatKey, error.localizedDescription)
        showToast(ToastMessage(text: msg, isError: true))
    }

    public func dismissToast() {
        toastDismissWork?.cancel()
        toast = nil
    }
}
