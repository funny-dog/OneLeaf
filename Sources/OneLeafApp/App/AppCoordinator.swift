import Foundation
import AppKit
import SwiftUI
import OneLeafCore

@MainActor
public final class AppCoordinator: NSObject, NSWindowDelegate {
    public let appState: AppState
    private let hotkeyManager = GlobalHotkeyManager()

    private var statusItem: NSStatusItem?
    private var mainPanel: FloatingPanel?
    private var settingsWindow: NSWindow?

    private var previousFrontmostApp: NSRunningApplication?
    private var frameSaveDebounce: DispatchWorkItem?

    public init(repository: LeafRepository) {
        self.appState = AppState(repository: repository)
        super.init()

        bindCallbacks()
        setupStatusItem()
        setupHotkeys()
        setupUpdater()
    }

    private func setupUpdater() {
        let updater = UpdateChecker.shared
        updater.stateDirectory = appState.repository.layout.baseDirectory
        updater.prepareForUpdateTermination = { [weak self] in
            self?.appState.commitAllPendingEdits() ?? true
        }
        updater.configureAutomaticUpdates(enabled: appState.settings.automaticallyCheckAndInstallUpdates)
    }

    private func bindCallbacks() {
        appState.onSettingsChanged = { [weak self] newSettings in
            self?.applySettings(newSettings)
        }
        appState.onShortcutRecordingChanged = { [weak self] isRecording in
            guard let self else { return }
            if isRecording {
                self.hotkeyManager.unregisterAll()
            } else {
                self.applyHotkey(settings: self.appState.settings)
            }
        }
        appState.onRequestHideMainWindow = { [weak self] in
            self?.hideMainWindow(restorePreviousApp: true)
        }
        appState.onRequestOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let img = NSImage(systemSymbolName: "leaf.fill", accessibilityDescription: "OneLeaf")
            img?.isTemplate = true
            button.image = img
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "\(appState.t("app.name")) · \(appState.t("app.tagline"))"
        }
        self.statusItem = item
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            toggleMainWindow()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
        } else {
            toggleMainWindow()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        let showItem = NSMenuItem(title: appState.t("menu.show"), action: #selector(menuToggleMain), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        menu.addItem(.separator())

        let noteItem = NSMenuItem(title: appState.t("menu.new_note"), action: #selector(menuNewNote), keyEquivalent: "")
        noteItem.target = self
        menu.addItem(noteItem)

        let sketchItem = NSMenuItem(title: appState.t("menu.new_sketch"), action: #selector(menuNewSketch), keyEquivalent: "")
        sketchItem.target = self
        menu.addItem(sketchItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: appState.t("menu.settings"), action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateTitle: String
        if case .updateAvailable(let version, _, _, _) = UpdateChecker.shared.status {
            updateTitle = String(format: appState.t("menu.update_available"), version)
        } else {
            updateTitle = appState.t("menu.check_updates")
        }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(menuCheckUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let quitItem = NSMenuItem(title: appState.t("menu.quit"), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuToggleMain() { toggleMainWindow() }
    @objc private func menuNewNote() {
        showMainWindow()
        appState.createNewNote()
    }
    @objc private func menuNewSketch() {
        showMainWindow()
        appState.createNewSketch()
    }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuCheckUpdates() {
        openSettingsWindow()
        UpdateChecker.shared.check(force: true)
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Global Hotkey

    private func setupHotkeys() {
        hotkeyManager.onToggleMain = { [weak self] in
            self?.toggleMainWindow()
        }
        applyHotkey(settings: appState.settings)
    }

    private func applyHotkey(settings: AppSettings) {
        let state = hotkeyManager.apply(settings: settings)
        if case .failed = state {
            appState.hotkeyRegistrationFailed = true
        } else {
            appState.hotkeyRegistrationFailed = false
        }
    }

    // MARK: - Main Floating Panel

    public func toggleMainWindow() {
        if let panel = mainPanel, panel.isVisible && panel.isKeyWindow {
            hideMainWindow(restorePreviousApp: true)
        } else {
            showMainWindow()
        }
    }

    public func showMainWindow() {
        let currentFront = NSWorkspace.shared.frontmostApplication
        if currentFront?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = currentFront
        }

        let panel = ensureMainPanel()
        appState.reloadFromRepository()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func hideMainWindow(restorePreviousApp: Bool) {
        guard appState.pruneEmptyTransientDrafts(excludingActive: true) else {
            return
        }
        saveMainPanelFrameImmediately()
        mainPanel?.orderOut(nil)

        if restorePreviousApp, let prev = previousFrontmostApp, !prev.isTerminated {
            prev.activate(options: [])
        }
    }

    private func ensureMainPanel() -> FloatingPanel {
        if let existing = mainPanel {
            return existing
        }

        let initialRect: NSRect
        let savedState = appState.repository.workspaceState
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let previousLayout = (savedState.windowLayoutVersion ?? 0) < WorkspaceState.currentWindowLayoutVersion
        let preferredSize = appState.isSidebarCollapsed ? FloatingPanel.defaultCompactSize : FloatingPanel.defaultSize

        if let saved = savedState.mainWindowFrame {
            let needsUpgrade = previousLayout && (saved.width < 600 || saved.height < 500)
            let targetWidth = needsUpgrade ? preferredSize.width : max(saved.width, FloatingPanel.minimumSize.width)
            let targetHeight = needsUpgrade ? preferredSize.height : max(saved.height, FloatingPanel.minimumSize.height)
            let centerX = saved.x + saved.width * 0.5
            let centerY = saved.y + saved.height * 0.5
            let clampedX = min(max(centerX - targetWidth * 0.5, screen.minX + 16), screen.maxX - targetWidth - 16)
            let clampedY = min(max(centerY - targetHeight * 0.5, screen.minY + 16), screen.maxY - targetHeight - 16)
            initialRect = NSRect(x: clampedX, y: clampedY, width: targetWidth, height: targetHeight)
        } else {
            let size = preferredSize
            initialRect = NSRect(
                x: screen.midX - size.width / 2,
                y: screen.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
        }

        if previousLayout {
            try? appState.repository.updateWorkspaceState { state in
                state.isSidebarCollapsed = appState.isSidebarCollapsed
                state.windowLayoutVersion = WorkspaceState.currentWindowLayoutVersion
                state.mainWindowFrame = WindowRectRecord(
                    x: initialRect.minX, y: initialRect.minY, width: initialRect.width, height: initialRect.height
                )
            }
        }

        let panel = FloatingPanel(contentRect: initialRect)
        panel.delegate = self

        panel.onEscapePressed = { [weak self] in
            self?.hideMainWindow(restorePreviousApp: true)
        }
        panel.onCommandReturnPressed = { [weak self] in
            _ = self?.appState.copyActiveItem(andHide: true)
        }
        panel.onToggleSidebarPressed = { [weak self] in
            self?.appState.toggleSidebar()
        }
        panel.onNewNotePressed = { [weak self] in
            self?.appState.createNewNote()
        }
        panel.onNewSketchPressed = { [weak self] in
            self?.appState.createNewSketch()
        }
        panel.onPasteNewCardPressed = { [weak self] in
            _ = self?.appState.ingestPasteboard(.general, whileEditingNoteId: nil)
        }
        panel.onFocusSearchPressed = { [weak self] in
            guard let self = self else { return }
            if self.appState.isSidebarCollapsed {
                self.appState.toggleSidebar()
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .oneLeafFocusSearch, object: nil)
            }
        }
        panel.onOpenSettingsPressed = { [weak self] in
            self?.openSettingsWindow()
        }
        panel.onSelectAdjacentCard = { [weak self] delta in
            guard let self = self else { return }
            let list = self.appState.visibleItems
            guard !list.isEmpty else { return }
            if let currentId = self.appState.activeItemId,
               let idx = list.firstIndex(where: { $0.id == currentId }) {
                let nextIdx = max(0, min(list.count - 1, idx + delta))
                self.appState.selectItem(list[nextIdx].id)
            } else {
                self.appState.selectItem(list[0].id)
            }
        }
        panel.onRequestDeletePressed = { [weak self] in
            guard let self = self else { return }
            if self.appState.unsavedSketchDraft != nil {
                self.appState.discardUnsavedSketchDraft()
                return
            }
            if let id = self.appState.activeItemId {
                self.appState.requestDelete(id: id)
            }
        }

        let hosting = NSHostingView(rootView: MainWorkspaceView(appState: appState))
        panel.contentView = hosting
        self.mainPanel = panel
        return panel
    }

    private func scheduleMainPanelFrameSave() {
        frameSaveDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.saveMainPanelFrameImmediately()
            }
        }
        frameSaveDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func saveMainPanelFrameImmediately() {
        frameSaveDebounce?.cancel()
        frameSaveDebounce = nil
        guard let frame = mainPanel?.frame else { return }
        try? appState.repository.updateWorkspaceState { state in
            state.mainWindowFrame = WindowRectRecord(
                x: Double(frame.origin.x),
                y: Double(frame.origin.y),
                width: Double(frame.size.width),
                height: Double(frame.size.height)
            )
        }
    }

    public func windowDidResize(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainPanel {
            scheduleMainPanelFrameSave()
        }
    }

    public func windowDidMove(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainPanel {
            scheduleMainPanelFrameSave()
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainPanel {
            return appState.commitAllPendingEdits()
        }
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === mainPanel {
            _ = appState.pruneEmptyTransientDrafts(excludingActive: true)
            saveMainPanelFrameImmediately()
        } else if window === settingsWindow {
            settingsWindow = nil
            applyHotkey(settings: appState.settings)
        }
    }

    private func confirmDiscardUnsavedChanges(message: String, discardButtonTitle: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = appState.t("save.failed_close_title")
        if let detail = appState.lastSaveErrorMessage, !detail.isEmpty {
            alert.informativeText = "\(message)\n\n\(detail)"
        } else {
            alert.informativeText = message
        }
        alert.addButton(withTitle: appState.t("save.failed_keep_open"))
        alert.addButton(withTitle: discardButtonTitle)
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: - Settings Window

    public func openSettingsWindow() {
        if let win = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsView.size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = appState.t("settings.title")
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.contentView = NSHostingView(rootView: SettingsView(appState: appState))
        self.settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func applySettings(_ newSettings: AppSettings) {
        applyHotkey(settings: newSettings)
        UpdateChecker.shared.configureAutomaticUpdates(enabled: newSettings.automaticallyCheckAndInstallUpdates)
    }

    public func shouldAllowTermination() -> Bool {
        if appState.commitAllPendingEdits() {
            return true
        }
        return confirmDiscardUnsavedChanges(
            message: appState.t("save.failed_quit_message"),
            discardButtonTitle: appState.t("save.failed_discard_quit")
        )
    }

    public func applicationWillTerminate() {
        if appState.commitAllPendingEdits() {
            _ = appState.pruneEmptyTransientDrafts(excludingActive: false)
            saveMainPanelFrameImmediately()
        }
        hotkeyManager.unregisterAll()
    }
}
