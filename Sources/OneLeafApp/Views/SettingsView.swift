import SwiftUI
import AppKit
import Carbon
import OneLeafCore

public struct SettingsView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var updater: UpdateChecker

    static let size = NSSize(width: 452, height: 372)

    @MainActor
    public init(appState: AppState, updater: UpdateChecker? = nil) {
        self.appState = appState
        self.updater = updater ?? .shared
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(appState.t("settings.shortcut.toggle_main"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 4)
                        ShortcutRecorderView(
                            shortcut: appState.settings.toggleMainShortcut,
                            placeholder: appState.t("settings.shortcut.unbound"),
                            recordingText: appState.t("settings.shortcut.recording"),
                            onChange: { newShortcut in
                                appState.updateSettings { $0.toggleMainShortcut = newShortcut }
                            },
                            onRecordingChanged: { isRecording in
                                appState.onShortcutRecordingChanged?(isRecording)
                            }
                        )
                        .frame(width: 152, height: 24)
                        .accessibilityLabel(Text(appState.t("settings.shortcut.toggle_main")))
                    }
                    if appState.hotkeyRegistrationFailed, appState.settings.toggleMainShortcut != nil {
                        Text(appState.t("settings.shortcut.conflict"))
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(nsColor: NSColor(hex: 0xBD3536)))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 50)
                LeafDivider()
                row("settings.data_folder") {
                    Button(appState.t("settings.open_data_folder")) {
                        appState.revealDataFolderInFinder()
                    }
                    .buttonStyle(.olSoft)
                }
            }
            .frame(maxWidth: .infinity)
            .leafSurface()

            updateSection

            Text(appState.t("settings.privacy_note"))
                .font(.system(size: 11.5))
                .foregroundColor(OL.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(OL.window)
        .tint(OL.accent)
    }

    private var updateSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.t("settings.updates.title"))
                        .font(.system(size: 13, weight: .medium))
                    Text(updateSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(updateSubtitleColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                updateActionControl
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if case .downloading(let progress) = updater.status {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }

            LeafDivider()

            row("settings.updates.auto") {
                Toggle(appState.t("settings.updates.auto"), isOn: Binding(
                    get: { appState.settings.automaticallyCheckAndInstallUpdates },
                    set: { val in appState.updateSettings { $0.automaticallyCheckAndInstallUpdates = val } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .leafSurface()
    }

    private var updateSubtitle: String {
        switch updater.status {
        case .idle:
            return String(format: appState.t("settings.updates.version_label"), updater.currentAppVersion, updater.currentBuildNumber)
        case .checking:
            return appState.t("settings.updates.checking")
        case .upToDate:
            return "\(appState.t("settings.updates.up_to_date")) · v\(updater.currentAppVersion)"
        case .updateAvailable(let version, _, _, _):
            return String(format: appState.t("settings.updates.available"), version)
        case .downloading(let progress):
            return String(format: appState.t("settings.updates.downloading"), Int((progress * 100).rounded()))
        case .installing:
            return appState.t("settings.updates.installing")
        case .failed(let message):
            return message
        }
    }

    private var updateSubtitleColor: Color {
        switch updater.status {
        case .updateAvailable:
            return OL.accent
        case .failed:
            return Color(nsColor: NSColor(hex: 0xBD3536))
        default:
            return OL.muted
        }
    }

    @ViewBuilder
    private var updateActionControl: some View {
        switch updater.status {
        case .idle, .upToDate:
            Button(appState.t("settings.updates.check_now")) {
                updater.check(force: true)
            }
            .buttonStyle(.olSoft)
        case .checking, .downloading, .installing:
            ProgressView()
                .controlSize(.small)
                .frame(width: 24, height: 24)
        case .updateAvailable(_, let releaseURL, let downloadURL, let checksum):
            if downloadURL != nil, checksum != nil {
                Button(appState.t("settings.updates.install_now")) {
                    updater.installAvailableUpdate()
                }
                .buttonStyle(.olProminent)
            } else {
                Button(appState.t("settings.updates.open_release")) {
                    NSWorkspace.shared.open(releaseURL)
                }
                .buttonStyle(.olSoft)
            }
        case .failed:
            Button(appState.t("settings.updates.retry")) {
                updater.check(force: true)
            }
            .buttonStyle(.olSoft)
        }
    }

    private func row<Control: View>(_ key: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(appState.t(key)).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 4)
            control().labelsHidden().fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }
}

private struct ShortcutRecorderView: NSViewRepresentable {
    let shortcut: KeyShortcut?
    let placeholder: String
    let recordingText: String
    let onChange: (KeyShortcut?) -> Void
    let onRecordingChanged: (Bool) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderNSView {
        let view = ShortcutRecorderNSView()
        view.onChange = onChange
        view.onRecordingChanged = onRecordingChanged
        view.configure(shortcut: shortcut, placeholder: placeholder, recordingText: recordingText)
        return view
    }

    func updateNSView(_ nsView: ShortcutRecorderNSView, context: Context) {
        nsView.onChange = onChange
        nsView.onRecordingChanged = onRecordingChanged
        nsView.configure(shortcut: shortcut, placeholder: placeholder, recordingText: recordingText)
    }
}

private final class ShortcutRecorderNSView: NSView {
    var onChange: ((KeyShortcut?) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    private var currentShortcut: KeyShortcut?
    private var placeholder: String = ""
    private var recordingText: String = ""
    private var isRecording = false
    private var keyMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    private let button = NSButton(title: "", target: nil, action: nil)
    private let clearButton = NSButton(title: "×", target: nil, action: nil)

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.target = self
        button.action = #selector(toggleRecord)
        button.translatesAutoresizingMaskIntoConstraints = false

        clearButton.bezelStyle = .rounded
        clearButton.controlSize = .small
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(button)
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            clearButton.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 4),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            clearButton.topAnchor.constraint(equalTo: topAnchor),
            clearButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopMonitoring()
        if isRecording {
            onRecordingChanged?(false)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, isRecording {
            setRecording(false, restoreHotkey: true)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func configure(shortcut: KeyShortcut?, placeholder: String, recordingText: String) {
        self.currentShortcut = shortcut
        self.placeholder = placeholder
        self.recordingText = recordingText
        refreshLabels()
    }

    private func refreshLabels() {
        if isRecording {
            button.title = recordingText
        } else if let sc = currentShortcut {
            button.title = sc.displayString
        } else {
            button.title = placeholder
        }
        clearButton.isEnabled = currentShortcut != nil
    }

    @objc private func toggleRecord() {
        if isRecording {
            setRecording(false, restoreHotkey: true)
        } else {
            window?.makeFirstResponder(self)
            setRecording(true, restoreHotkey: false)
        }
    }

    @objc private func clearShortcut() {
        setRecording(false, restoreHotkey: false)
        currentShortcut = nil
        refreshLabels()
        onChange?(nil)
    }

    private func setRecording(_ recording: Bool, restoreHotkey: Bool) {
        guard isRecording != recording else { return }
        isRecording = recording
        if recording {
            startMonitoring()
            onRecordingChanged?(true)
        } else {
            stopMonitoring()
            if restoreHotkey {
                onRecordingChanged?(false)
            }
        }
        refreshLabels()
    }

    private func startMonitoring() {
        stopMonitoring()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.handleRecordingKeyEvent(event)
            return nil
        }
        if let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.setRecording(false, restoreHotkey: true)
            }
        }
    }

    private func stopMonitoring() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
    }

    private func handleRecordingKeyEvent(_ event: NSEvent) {
        if event.keyCode == 53 {
            setRecording(false, restoreHotkey: true)
            return
        }
        let mods = carbonModifiers(from: event.modifierFlags)
        guard KeyShortcut.isValidGlobalShortcut(keyCode: UInt32(event.keyCode), modifiers: mods) else {
            NSSound.beep()
            return
        }
        let sc = KeyShortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
        currentShortcut = sc
        setRecording(false, restoreHotkey: false)
        onChange?(sc)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        handleRecordingKeyEvent(event)
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }
}
