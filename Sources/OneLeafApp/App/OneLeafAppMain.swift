import AppKit
import OneLeafCore

@main
@MainActor
final class OneLeafAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?

    static func main() {
        let app = NSApplication.shared
        let delegate = OneLeafAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenuForShortcuts()
        do {
            let repo = try LeafRepository()
            let coord = AppCoordinator(repository: repo)
            self.coordinator = coord

            // 新版启动完成初始化后，确认并清理上次自动更新留下的旧版备份与回执
            let currentVersion = UpdateChecker.shared.currentAppVersion
            UpdateInstallReceipt.completeIfApplicable(
                stateDirectory: repo.layout.baseDirectory,
                runningBundleURL: Bundle.main.bundleURL,
                currentVersion: currentVersion
            )

            let args = CommandLine.arguments
            if args.contains(UpdateChecker.showSettingsLaunchArgument) {
                coord.openSettingsWindow()
            } else if !args.contains(UpdateChecker.backgroundLaunchArgument) {
                // Show main window gently on normal launch so user sees OneLeaf immediately
                coord.showMainWindow()
            }

            // 如上次自动更新在退出后发生失败，启动时给出清晰提示
            if let lastError = UpdateInstallReceipt.consumeLastUpdateError(in: repo.layout.baseDirectory) {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L10n.t("update.alert.last_error_title")
                    alert.informativeText = lastError
                    alert.runModal()
                }
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "OneLeaf failed to initialize local storage"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator = coordinator else { return .terminateNow }
        return coordinator.shouldAllowTermination() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.applicationWillTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator?.showMainWindow()
        return true
    }

    /// Provides standard Edit menu items so Cmd+C / Cmd+V / Cmd+X / Cmd+Z / Cmd+Shift+Z / Cmd+A / Cmd+F
    /// route natively to NSTextView and SwiftUI text fields in an accessory (LSUIElement) app.
    private func setupMainMenuForShortcuts() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit OneLeaf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let findItem = NSMenuItem(title: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        editMenu.addItem(findItem)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
