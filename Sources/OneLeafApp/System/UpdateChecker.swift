import Foundation
import AppKit
import OneLeafCore

@MainActor
public final class UpdateChecker: NSObject, ObservableObject {
    public static let shared = UpdateChecker()

    public static let backgroundLaunchArgument = "--background"
    public static let showSettingsLaunchArgument = "--show-settings"

    @Published public private(set) var status: UpdateCheckStatus = .idle

    /// 安装替换前回调：落盘全部待保存内容；返回 false 时取消本次更新以防丢数据
    public var prepareForUpdateTermination: (() -> Bool)?
    /// 更新回执与错误日志目录（与主数据目录一致）
    public var stateDirectory: URL = LeafStorageLayout.defaultBaseDirectory()

    private let checkSession: URLSession = .shared
    private let firstByteTimeout: TimeInterval = 15
    private let stallTimeout: TimeInterval = 12

    private var lastCheckedDate: Date?
    private var checkTask: URLSessionDataTask?
    private var checkGeneration = 0
    private var automaticUpdateTimer: Timer?
    private var automaticUpdateGeneration = 0
    private var automaticUpdatesEnabled = false
    private var isAutomaticInstall = false
    private(set) public var isInstallingUpdate = false

    private var activeDownload: (session: URLSession, delegate: UpdateDownloadDelegate)?

    public var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    public var currentBuildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    public func configureAutomaticUpdates(enabled: Bool) {
        automaticUpdatesEnabled = enabled
        guard enabled else {
            if automaticUpdateTimer != nil {
                automaticUpdateGeneration += 1
            }
            automaticUpdateTimer?.invalidate()
            automaticUpdateTimer = nil
            return
        }
        guard automaticUpdateTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkAutomatically()
            }
        }
        timer.tolerance = 15 * 60
        automaticUpdateTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.checkAutomatically()
        }
    }

    private func checkAutomatically() {
        guard automaticUpdatesEnabled, !status.isInProgress else { return }
        let generation = automaticUpdateGeneration
        check(force: false, automatic: true) { [weak self] newStatus in
            guard let self,
                  self.automaticUpdatesEnabled,
                  self.automaticUpdateGeneration == generation,
                  case .updateAvailable(let version, _, let downloadURL?, let checksum?) = newStatus else {
                return
            }
            self.startDownloadAndInstall(
                downloadURL: downloadURL,
                checksum: checksum,
                version: version,
                automatically: true
            )
        }
    }

    public func check(
        force: Bool = false,
        automatic: Bool = false,
        completion: ((UpdateCheckStatus) -> Void)? = nil
    ) {
        if status.isInProgress {
            completion?(status)
            return
        }
        if UpdatePolicy.shouldReuseCachedStatus(
            currentStatus: status,
            lastCheckedDate: lastCheckedDate,
            force: force
        ) {
            completion?(status)
            return
        }

        checkTask?.cancel()
        checkTask = nil
        checkGeneration += 1
        let generation = checkGeneration

        status = .checking
        let request = UpdatePolicy.makeCheckRequest()
        let currentVersion = currentAppVersion

        let task = checkSession.dataTask(with: request) { [weak self] data, response, error in
            let parsedResult: Result<UpdateCheckStatus, Error>
            do {
                if let error { throw error }
                guard let http = response as? HTTPURLResponse else {
                    throw UpdateError(L10n.t("update.error.no_data"))
                }
                guard http.statusCode == 200 else {
                    if http.statusCode == 403 {
                        throw UpdateError(L10n.t("update.error.rate_limited"))
                    }
                    throw UpdateError(String(format: L10n.t("update.error.http_status"), http.statusCode))
                }
                guard let data else {
                    throw UpdateError(L10n.t("update.error.no_data"))
                }
                parsedResult = .success(try UpdatePolicy.releaseStatus(from: data, currentVersion: currentVersion))
            } catch {
                parsedResult = .failure(error)
            }

            Task { @MainActor [weak self] in
                guard let self, self.checkGeneration == generation else { return }
                self.checkTask = nil
                switch parsedResult {
                case .success(let resolved):
                    self.lastCheckedDate = Date()
                    self.status = resolved
                    completion?(resolved)
                case .failure(let error):
                    let failed: UpdateCheckStatus = automatic ? .idle : .failed(error.localizedDescription)
                    self.status = failed
                    completion?(failed)
                }
            }
        }
        checkTask = task
        task.resume()
    }

    public func installAvailableUpdate() {
        guard case .updateAvailable(let version, let releaseURL, let downloadURL, let checksum) = status else {
            return
        }
        guard let downloadURL, let checksum else {
            NSWorkspace.shared.open(releaseURL)
            return
        }
        startDownloadAndInstall(
            downloadURL: downloadURL,
            checksum: checksum,
            version: version,
            automatically: false
        )
    }

    public func startDownloadAndInstall(
        downloadURL: URL,
        checksum: UpdateChecksum?,
        version: String,
        automatically: Bool
    ) {
        guard !status.isInProgress else { return }
        isAutomaticInstall = automatically

        guard let checksum else {
            fail(L10n.t("update.error.missing_checksum"))
            return
        }

        status = .downloading(progress: 0.0)

        switch checksum {
        case .digest(let hash):
            downloadPackage(downloadURL: downloadURL, expectedHash: hash, version: version)
        case .file(let sha256URL):
            fetchChecksum(from: sha256URL) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let hash):
                    self.downloadPackage(downloadURL: downloadURL, expectedHash: hash, version: version)
                case .failure(let error):
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    private func fetchChecksum(from url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue(UpdatePolicy.userAgent, forHTTPHeaderField: "User-Agent")
        checkSession.dataTask(with: request) { data, response, error in
            let result: Result<String, Error>
            if let error {
                result = .failure(UpdateError(String(format: L10n.t("update.error.checksum_download"), error.localizedDescription)))
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failure(UpdateError(String(format: L10n.t("update.error.http_status"), http.statusCode)))
            } else if let data,
                      let text = String(data: data, encoding: .utf8),
                      let hash = UpdateIntegrity.parseChecksum(text) {
                result = .success(hash)
            } else {
                result = .failure(UpdateError(L10n.t("update.error.checksum_parse")))
            }
            Task { @MainActor in
                completion(result)
            }
        }.resume()
    }

    private func cancelActiveDownload() {
        guard let active = activeDownload else { return }
        activeDownload = nil
        active.delegate.cancel()
        active.session.invalidateAndCancel()
    }

    private func downloadPackage(downloadURL: URL, expectedHash: String, version: String) {
        cancelActiveDownload()

        let delegate = UpdateDownloadDelegate(
            onProgress: { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, self.activeDownload != nil else { return }
                    self.status = .downloading(progress: progress)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else {
                        if case .success(let zipURL) = result {
                            try? FileManager.default.removeItem(at: zipURL.deletingLastPathComponent())
                        }
                        return
                    }
                    self.cancelActiveDownload()
                    switch result {
                    case .success(let zipLocation):
                        self.verifyAndInstall(zipLocation: zipLocation, expectedHash: expectedHash, version: version)
                    case .failure(let error):
                        self.fail(String(format: L10n.t("update.error.download_failed"), error.localizedDescription))
                    }
                }
            }
        )

        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: OperationQueue.main)
        activeDownload = (session, delegate)

        var request = URLRequest(
            url: downloadURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: max(firstByteTimeout, stallTimeout)
        )
        request.setValue(UpdatePolicy.userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        delegate.watch(task, firstByteTimeout: firstByteTimeout, stallTimeout: stallTimeout)
        task.resume()
    }

    private func verifyAndInstall(zipLocation: URL, expectedHash: String, version: String) {
        status = .installing

        let currentAppURL = Bundle.main.bundleURL
        let currentVersion = currentAppVersion
        let osVersion = Self.operatingSystemVersionString()
        let stateDir = stateDirectory
        let isAuto = isAutomaticInstall

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fileManager = FileManager.default
            let baseDir = zipLocation.deletingLastPathComponent()

            func failBackground(_ message: String) {
                try? fileManager.removeItem(at: baseDir)
                Task { @MainActor [weak self] in
                    self?.fail(message)
                }
            }

            do {
                let actualHash = try UpdateIntegrity.sha256Hex(of: zipLocation)
                guard actualHash == expectedHash else {
                    failBackground(L10n.t("update.error.sha_mismatch"))
                    return
                }
            } catch {
                failBackground(String(format: L10n.t("update.error.hash_failed"), error.localizedDescription))
                return
            }

            do {
                // 1. 解压更新包（顶层固定为 OneLeaf.app）
                let extractDir = try Self.extractUpdatePackage(from: zipLocation, into: baseDir)

                // 2. 代码签名与同证书校验
                try UpdateIntegrity.verifyUpdateSignatures(candidateApp: extractDir, currentApp: currentAppURL)

                // 3. 版本、Bundle ID 与系统要求核对
                let expectation = UpdatePackageCheck.Expectation(
                    expectedVersion: version,
                    currentVersion: currentVersion,
                    operatingSystemVersion: osVersion
                )
                try UpdatePackageCheck.validate(appAt: extractDir, expectation: expectation)

                // 4. 确定目标安装位置
                var targetAppURL = currentAppURL
                if !targetAppURL.path.hasPrefix("/Applications"),
                   fileManager.fileExists(atPath: "/Applications/OneLeaf.app") {
                    targetAppURL = URL(fileURLWithPath: "/Applications/OneLeaf.app")
                }
                guard !targetAppURL.isSameFileLayout(as: extractDir) else {
                    failBackground(L10n.t("update.error.path_conflict"))
                    return
                }

                let targetDir = targetAppURL.deletingLastPathComponent()
                let isTargetWritable = fileManager.isWritableFile(atPath: targetAppURL.path)
                let isParentWritable = fileManager.isWritableFile(atPath: targetDir.path)
                if (fileManager.fileExists(atPath: targetAppURL.path) && !isTargetWritable) || !isParentWritable {
                    let message = String(format: L10n.t("update.error.no_write_permission"), targetAppURL.path)
                    Task { @MainActor [weak self] in
                        if !isAuto {
                            NSWorkspace.shared.open(UpdatePolicy.latestReleasePageURL)
                        }
                        self?.fail(message)
                    }
                    try? fileManager.removeItem(at: baseDir)
                    return
                }

                // 5. 清除解压产物的隔离属性
                let xattrProc = Process()
                xattrProc.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                xattrProc.arguments = ["-dr", "com.apple.quarantine", extractDir.path]
                try? xattrProc.run()
                xattrProc.waitUntilExit()

                // 6. 写入位置参数化替换脚本
                let scriptURL = baseDir.appendingPathComponent("relaunch.sh")
                try Self.relaunchScript().write(to: scriptURL, atomically: true, encoding: .utf8)
                try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                // 7. 切回主线程提交所有待保存编辑，再启动独立替换脚本并退出
                Task { @MainActor [weak self] in
                    guard let self else {
                        try? fileManager.removeItem(at: baseDir)
                        return
                    }
                    if let prepare = self.prepareForUpdateTermination, !prepare() {
                        try? fileManager.removeItem(at: baseDir)
                        self.fail(L10n.t("update.error.save_before_update"))
                        return
                    }

                    let relaunchProc = Process()
                    relaunchProc.executableURL = URL(fileURLWithPath: "/bin/bash")
                    relaunchProc.arguments = [
                        scriptURL.path,
                        String(ProcessInfo.processInfo.processIdentifier),
                        targetAppURL.path,
                        extractDir.path,
                        UpdatePackageCheck.trimmingLeadingV(version),
                        isAuto ? "auto" : "manual",
                        stateDir.path
                    ]
                    relaunchProc.environment = self.relaunchEnvironment(targetDirectory: targetDir.path, isAuto: isAuto)
                    do {
                        try relaunchProc.run()
                    } catch {
                        try? fileManager.removeItem(at: baseDir)
                        self.fail(String(format: L10n.t("update.error.install_failed"), error.localizedDescription))
                        return
                    }

                    self.isInstallingUpdate = true
                    NSApp.terminate(nil)
                }
            } catch {
                failBackground(String(format: L10n.t("update.error.install_failed"), error.localizedDescription))
            }
        }
    }

    private func fail(_ message: String) {
        isAutomaticInstall = false
        isInstallingUpdate = false
        status = .failed(message)
    }

    nonisolated static func extractUpdatePackage(from zipURL: URL, into baseDir: URL) throws -> URL {
        let extractDir = baseDir.appendingPathComponent("OneLeaf.app", isDirectory: true)
        let unzipProc = Process()
        unzipProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzipProc.arguments = ["-q", "-o", zipURL.path, "-d", baseDir.path]
        try unzipProc.run()
        unzipProc.waitUntilExit()
        guard unzipProc.terminationStatus == 0, FileManager.default.fileExists(atPath: extractDir.path) else {
            throw UpdateError(L10n.t("update.error.unzip_failed"))
        }
        return extractDir
    }

    private static func operatingSystemVersionString() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    private func relaunchEnvironment(targetDirectory: String, isAuto: Bool) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["OL_COPY_FAILED"] = L10n.t("update.relaunch.copy_failed")
        env["OL_BACKUP_FAILED"] = L10n.t("update.relaunch.backup_failed")
        env["OL_MOVE_FAILED_ROLLED_BACK"] = L10n.t("update.relaunch.move_failed_rolled_back")
        env["OL_MOVE_FAILED_STUCK"] = String(format: L10n.t("update.relaunch.move_failed_stuck"), targetDirectory)
        env["OL_LAUNCH_FAILED"] = L10n.t("update.relaunch.launch_failed")
        env["OL_LAUNCH_FAILED_ROLLED_BACK"] = L10n.t("update.relaunch.launch_failed_rolled_back")
        env["OL_LAUNCH_FAILED_KEPT_BACKUP"] = String(format: L10n.t("update.relaunch.launch_failed_kept_backup"), targetDirectory)
        env["OL_VERSION_MISMATCH"] = L10n.t("update.relaunch.version_mismatch")
        env["OL_VERSION_MISMATCH_DETAIL"] = L10n.t("update.relaunch.version_mismatch_detail")
        env["OL_UPDATE_SUSPENDED"] = String(format: L10n.t("update.relaunch.suspended"), targetDirectory)
        env["OL_LAUNCH_ARG"] = isAuto ? Self.backgroundLaunchArgument : Self.showSettingsLaunchArgument
        return env
    }

    /// 替换脚本：$1 旧进程 PID，$2 目标 App，$3 新版本 App，$4 预期版本，$5 auto/manual，$6 状态目录
    nonisolated static func relaunchScript() -> String {
        """
        #!/bin/bash
        set -u
        COPY_FAILED="${OL_COPY_FAILED:-Failed to copy the new version}"
        BACKUP_FAILED="${OL_BACKUP_FAILED:-Failed to back up the old version}"
        MOVE_FAILED_ROLLED_BACK="${OL_MOVE_FAILED_ROLLED_BACK:-Failed to install new version; old version restored}"
        MOVE_FAILED_STUCK="${OL_MOVE_FAILED_STUCK:-Failed to install new version and rollback failed}"
        LAUNCH_FAILED="${OL_LAUNCH_FAILED:-The new version failed to launch}"
        LAUNCH_FAILED_ROLLED_BACK="${OL_LAUNCH_FAILED_ROLLED_BACK:-The new version failed to launch; old version restored}"
        LAUNCH_FAILED_KEPT_BACKUP="${OL_LAUNCH_FAILED_KEPT_BACKUP:-The new version failed to launch; backup kept}"
        VERSION_MISMATCH="${OL_VERSION_MISMATCH:-Update package has no version}"
        VERSION_MISMATCH_DETAIL="${OL_VERSION_MISMATCH_DETAIL:-Update package version mismatch}"
        UPDATE_SUSPENDED="${OL_UPDATE_SUSPENDED:-Previous update not confirmed yet}"

        PID="$1"
        TARGET="$2"
        NEW_APP="$3"
        EXPECTED="$4"
        LAUNCH_MODE="$5"
        STATE_DIR="$6"

        TARGET_DIR="$(dirname "$TARGET")"
        OLD_APP="$TARGET_DIR/OneLeaf.old.app"
        NEW_STAGE="$TARGET_DIR/OneLeaf.new.app"
        FAILED_APP="$TARGET_DIR/OneLeaf.failed.app"
        BASE_DIR="$(dirname "$NEW_APP")"
        ERROR_LOG="$STATE_DIR/last-update-error.txt"
        RECEIPT="$STATE_DIR/update-pending.plist"
        LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

        mkdir -p "$STATE_DIR"

        finish() {
            rm -rf "$BASE_DIR"
        }

        fail() {
            echo "$1" > "$ERROR_LOG"
            echo "[relaunch.sh] $1" >&2
        }

        launch_old() {
            open -g -a "$TARGET" >/dev/null 2>&1 || true
        }

        while kill -0 "$PID" 2>/dev/null; do
            sleep 0.2
        done

        rm -rf "$NEW_STAGE" "$FAILED_APP"

        if [ -f "$RECEIPT" ] && [ ! -d "$OLD_APP" ]; then
            rm -f "$RECEIPT"
        fi

        if [ ! -d "$TARGET" ] && [ -d "$OLD_APP" ]; then
            mv "$OLD_APP" "$TARGET" || true
        fi

        if [ -d "$OLD_APP" ]; then
            fail "$UPDATE_SUSPENDED"
            launch_old
            finish
            exit 1
        fi

        ACTUAL="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$NEW_APP/Contents/Info.plist" 2>/dev/null || true)"
        if [ -z "$ACTUAL" ] || [ "$ACTUAL" != "$EXPECTED" ]; then
            if [ -n "$ACTUAL" ]; then
                fail "$VERSION_MISMATCH_DETAIL: $ACTUAL != $EXPECTED"
            else
                fail "$VERSION_MISMATCH"
            fi
            rm -rf "$NEW_STAGE"
            launch_old
            finish
            exit 1
        fi

        if ! cp -R "$NEW_APP" "$NEW_STAGE"; then
            fail "$COPY_FAILED"
            rm -rf "$NEW_STAGE"
            launch_old
            finish
            exit 1
        fi

        if [ -d "$TARGET" ] && ! mv "$TARGET" "$OLD_APP"; then
            if [ ! -d "$TARGET" ] && [ -d "$OLD_APP" ]; then
                mv "$OLD_APP" "$TARGET" || true
            fi
            fail "$BACKUP_FAILED"
            rm -rf "$NEW_STAGE"
            launch_old
            finish
            exit 1
        fi

        if ! mv "$NEW_STAGE" "$TARGET"; then
            if [ ! -d "$OLD_APP" ] || mv "$OLD_APP" "$TARGET"; then
                fail "$MOVE_FAILED_ROLLED_BACK"
            else
                fail "$MOVE_FAILED_STUCK"
            fi
            rm -rf "$NEW_STAGE"
            launch_old
            finish
            exit 1
        fi

        xattr -dr com.apple.quarantine "$TARGET" >/dev/null 2>&1 || true
        if [ -x "$LSREGISTER" ]; then
            "$LSREGISTER" -f "$TARGET" >/dev/null 2>&1 || true
        fi
        rm -f "$ERROR_LOG"

        if plutil -create xml1 "$RECEIPT" \
            && plutil -insert version -string "$EXPECTED" "$RECEIPT" \
            && plutil -insert backup -string "$OLD_APP" "$RECEIPT" \
            && plutil -insert installedAt -string "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$RECEIPT"; then
            :
        else
            rm -f "$RECEIPT"
        fi

        if [ "$LAUNCH_MODE" = "auto" ]; then
            launch=(-g -a)
        else
            launch=(-a)
        fi

        if ! open "${launch[@]}" "$TARGET" --args "${OL_LAUNCH_ARG:-}"; then
            rm -f "$RECEIPT"
            if [ -d "$TARGET" ] && ! mv "$TARGET" "$FAILED_APP"; then
                fail "$LAUNCH_FAILED"
            elif [ -d "$OLD_APP" ] && mv "$OLD_APP" "$TARGET"; then
                fail "$LAUNCH_FAILED_ROLLED_BACK"
            elif [ -d "$OLD_APP" ]; then
                fail "$LAUNCH_FAILED_KEPT_BACKUP"
            else
                fail "$LAUNCH_FAILED"
            fi
            launch_old
            finish
            exit 1
        fi

        finish
        exit 0
        """
    }
}

private extension URL {
    func isSameFileLayout(as other: URL) -> Bool {
        let a = standardizedFileURL.path
        let b = other.standardizedFileURL.path
        return a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }
}
