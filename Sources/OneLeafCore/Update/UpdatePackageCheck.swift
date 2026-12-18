import Foundation

/// 解压后、替换前的安装包检查：Bundle ID、版本一致性、严格递增及最低系统版本要求。
public enum UpdatePackageCheck {
    public struct Expectation: Equatable, Sendable {
        public let expectedVersion: String
        public let currentVersion: String
        public let operatingSystemVersion: String

        public init(expectedVersion: String, currentVersion: String, operatingSystemVersion: String) {
            self.expectedVersion = expectedVersion
            self.currentVersion = currentVersion
            self.operatingSystemVersion = operatingSystemVersion
        }
    }

    public enum Failure: Error, Equatable, LocalizedError, Sendable {
        case missingMetadata
        case bundleIdentifierMismatch(expected: String, actual: String)
        case versionMismatch(expected: String, actual: String)
        case notNewer(version: String, current: String)
        case unsupportedSystem(required: String, current: String)

        public var errorDescription: String? {
            switch self {
            case .missingMetadata:
                return L10n.t("update.error.missing_metadata")
            case .bundleIdentifierMismatch(let expected, let actual):
                return String(format: L10n.t("update.error.bundle_id_mismatch"), actual, expected)
            case .versionMismatch(let expected, let actual):
                return String(format: L10n.t("update.error.version_mismatch"), actual, expected)
            case .notNewer(let version, let current):
                return String(format: L10n.t("update.error.not_newer"), version, current)
            case .unsupportedSystem(let required, let current):
                return String(format: L10n.t("update.error.unsupported_os"), required, current)
            }
        }
    }

    public static func trimmingLeadingV(_ version: String) -> String {
        if version.hasPrefix("v") || version.hasPrefix("V") {
            return String(version.dropFirst())
        }
        return version
    }

    public static func validate(appAt appURL: URL, expectation: Expectation) throws {
        let expected = trimmingLeadingV(expectation.expectedVersion)
        let current = trimmingLeadingV(expectation.currentVersion)

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleId = dict["CFBundleIdentifier"] as? String, !bundleId.isEmpty,
              let rawVersion = dict["CFBundleShortVersionString"] as? String, !rawVersion.isEmpty,
              let build = dict["CFBundleVersion"] as? String, !build.isEmpty else {
            throw Failure.missingMetadata
        }

        guard bundleId == UpdatePolicy.bundleIdentifier else {
            throw Failure.bundleIdentifierMismatch(expected: UpdatePolicy.bundleIdentifier, actual: bundleId)
        }

        let actualVersion = trimmingLeadingV(rawVersion)
        guard actualVersion == expected else {
            throw Failure.versionMismatch(expected: expected, actual: actualVersion)
        }

        guard VersionComparator.compareVersions(expected, current) == .orderedDescending else {
            throw Failure.notNewer(version: expected, current: current)
        }

        if let minSystem = dict["LSMinimumSystemVersion"] as? String, !minSystem.isEmpty {
            guard version(expectation.operatingSystemVersion, isAtLeast: minSystem) else {
                throw Failure.unsupportedSystem(required: minSystem, current: expectation.operatingSystemVersion)
            }
        }
    }

    public static func version(_ current: String, isAtLeast required: String) -> Bool {
        guard !required.isEmpty else { return true }
        let lhs = numericParts(current)
        let rhs = numericParts(required)
        guard !rhs.isEmpty else { return true }
        for index in 0..<max(lhs.count, rhs.count) {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a > b }
        }
        return true
    }

    private static func numericParts(_ text: String) -> [Int] {
        text.split(separator: ".").map { Int($0) ?? 0 }
    }
}
