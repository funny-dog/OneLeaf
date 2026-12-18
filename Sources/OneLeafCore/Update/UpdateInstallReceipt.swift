import Foundation

/// 更新安装回执管理：替换脚本将待确认安装写入 `update-pending.plist`，
/// 新版启动完成初始化后核对并清理 `OneLeaf.old.app` 备份与回执。
public enum UpdateInstallReceipt {
    public struct Receipt: Equatable, Sendable {
        public let version: String
        public let backupPath: String
        public let installedAt: String?

        public init(version: String, backupPath: String, installedAt: String?) {
            self.version = version
            self.backupPath = backupPath
            self.installedAt = installedAt
        }
    }

    public static let receiptFileName = "update-pending.plist"
    public static let errorLogFileName = "last-update-error.txt"
    public static let backupBundleName = "OneLeaf.old.app"
    public static let appBundleName = "OneLeaf.app"

    public static func receiptURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent(receiptFileName)
    }

    public static func errorLogURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent(errorLogFileName)
    }

    public static func load(in stateDirectory: URL) -> Receipt? {
        let url = receiptURL(in: stateDirectory)
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["version"] as? String,
              let backup = plist["backup"] as? String else {
            return nil
        }
        return Receipt(version: version, backupPath: backup, installedAt: plist["installedAt"] as? String)
    }

    /// 当前运行版本不低于回执目标版本时，即认为新版初始化成功
    public static func shouldConfirm(receipt: Receipt?, currentVersion: String) -> Bool {
        guard let receipt else { return false }
        let current = UpdatePackageCheck.trimmingLeadingV(currentVersion)
        let expected = UpdatePackageCheck.trimmingLeadingV(receipt.version)
        return VersionComparator.compareVersions(current, expected) != .orderedAscending
    }

    /// 核对运行位置并清理旧版备份与回执；清理失败或运行副本不匹配时保留回执以便下次重试
    @discardableResult
    public static func completeIfApplicable(
        stateDirectory: URL,
        runningBundleURL: URL,
        currentVersion: String
    ) -> Bool {
        guard let receipt = load(in: stateDirectory),
              shouldConfirm(receipt: receipt, currentVersion: currentVersion),
              isRunningTargetInstance(backupPath: receipt.backupPath, runningBundleURL: runningBundleURL) else {
            return false
        }
        if removeBackupIfSafe(at: receipt.backupPath) {
            try? FileManager.default.removeItem(at: receiptURL(in: stateDirectory))
            return true
        }
        return false
    }

    /// 读取并消费上次更新失败日志（若有）
    public static func consumeLastUpdateError(in stateDirectory: URL) -> String? {
        let url = errorLogURL(in: stateDirectory)
        guard FileManager.default.fileExists(atPath: url.path),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isRunningTargetInstance(backupPath: String, runningBundleURL: URL) -> Bool {
        let target = URL(fileURLWithPath: backupPath)
            .deletingLastPathComponent()
            .appendingPathComponent(appBundleName)
        return target.standardizedFileURL.path == runningBundleURL.standardizedFileURL.path
    }

    private static func removeBackupIfSafe(at path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent == backupBundleName,
              url.deletingLastPathComponent().standardizedFileURL.path != "/" else {
            return false
        }
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        return !FileManager.default.fileExists(atPath: url.path)
    }
}
