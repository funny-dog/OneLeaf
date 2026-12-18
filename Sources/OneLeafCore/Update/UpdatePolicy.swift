import Foundation

/// 更新包的校验和来源
public enum UpdateChecksum: Equatable, Sendable {
    /// GitHub Releases API 直接给出的 SHA-256（形如 `sha256:<hex>` 解析后的小写十六进制）
    case digest(String)
    /// 回退：同版本发布中的 `.sha256` 校验文件 URL
    case file(URL)
}

/// 自动更新检查与安装状态
public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case updateAvailable(version: String, releaseURL: URL, downloadURL: URL?, checksum: UpdateChecksum? = nil)
    case downloading(progress: Double)
    case installing
    case failed(String)

    public var isInProgress: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}

/// 可读更新错误
public struct UpdateError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

private struct GitHubReleaseResponse: Decodable {
    let tagName: String
    let htmlUrl: String
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubReleaseAsset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case draft
        case prerelease
        case assets
    }
}

private struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadUrl: String
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadUrl = "browser_download_url"
        case digest
    }
}

/// 自动更新纯逻辑：发布解析、资产白名单校验、缓存策略与下载超时状态机
public enum UpdatePolicy {
    public static let repoOwner = "funny-dog"
    public static let repoName = "OneLeaf"
    public static let bundleIdentifier = "io.oneleaf.app"
    public static let defaultReleaseAPI = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    public static let latestReleasePageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/latest")!
    public static let userAgent = "OneLeaf-App"

    private static let tagRegex = "^v[0-9]+\\.[0-9]+\\.[0-9]+$"

    /// 校验并解析 GitHub Releases API 响应
    public static func releaseStatus(from data: Data, currentVersion: String) throws -> UpdateCheckStatus {
        guard let release = try? JSONDecoder().decode(GitHubReleaseResponse.self, from: data) else {
            throw UpdateError(L10n.t("update.error.parse_failed"))
        }
        guard release.draft != true, release.prerelease != true else {
            return .upToDate
        }
        guard release.tagName.range(of: tagRegex, options: .regularExpression) != nil else {
            throw UpdateError(L10n.t("update.error.parse_failed"))
        }

        let tag = release.tagName
        let releaseURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/tag/\(tag)")!
        let expectedAssetName = "OneLeaf-\(tag).zip"
        let expectedZIPURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/download/\(tag)/\(expectedAssetName)")!

        var downloadURL: URL?
        var checksum: UpdateChecksum?

        // 只接受本仓库、固定版本、精确同名的资产
        if let assets = release.assets,
           let zipAsset = assets.first(where: { $0.name == expectedAssetName && $0.browserDownloadUrl == expectedZIPURL.absoluteString }) {
            if let hash = UpdateIntegrity.parseAssetDigest(zipAsset.digest) {
                checksum = .digest(hash)
            } else if let shaAsset = assets.first(where: {
                $0.name == expectedAssetName + ".sha256" &&
                $0.browserDownloadUrl == expectedZIPURL.absoluteString + ".sha256"
            }), let shaURL = URL(string: shaAsset.browserDownloadUrl) {
                checksum = .file(shaURL)
            }
            if checksum != nil {
                downloadURL = expectedZIPURL
            }
        }

        return VersionComparator.compareVersions(tag, currentVersion) == .orderedDescending
            ? .updateAvailable(version: tag, releaseURL: releaseURL, downloadURL: downloadURL, checksum: checksum)
            : .upToDate
    }

    /// 是否复用缓存结论（默认 10 分钟内非强制检查复用已有成功结论）
    public static func shouldReuseCachedStatus(
        currentStatus: UpdateCheckStatus,
        lastCheckedDate: Date?,
        now: Date = Date(),
        force: Bool,
        maxAge: TimeInterval = 600
    ) -> Bool {
        if force { return false }
        guard let last = lastCheckedDate, now.timeIntervalSince(last) < maxAge else { return false }
        switch currentStatus {
        case .upToDate, .updateAvailable:
            return true
        default:
            return false
        }
    }

    /// 构造检查更新请求
    public static func makeCheckRequest(for url: URL = defaultReleaseAPI, timeoutInterval: TimeInterval = 12) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutInterval)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return request
    }
}

/// 下载首字节超时与传输停滞超时的纯逻辑状态机
public struct DownloadTimeoutTracker: Sendable {
    public let firstByteTimeout: TimeInterval
    public let stallTimeout: TimeInterval
    public private(set) var isCompleted: Bool = false

    public init(firstByteTimeout: TimeInterval = 15, stallTimeout: TimeInterval = 12) {
        self.firstByteTimeout = firstByteTimeout
        self.stallTimeout = stallTimeout
    }

    public func initialTimeout() -> TimeInterval {
        firstByteTimeout
    }

    public struct DataProgressDecision: Equatable, Sendable {
        public let resetTimeoutInterval: TimeInterval?
        public let progress: Double?
    }

    public mutating func handleDataWritten(
        bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpected: Int64
    ) -> DataProgressDecision? {
        guard !isCompleted else { return nil }
        let progress: Double?
        if totalBytesExpected > 0 {
            progress = min(max(Double(totalBytesWritten) / Double(totalBytesExpected), 0.0), 1.0)
        } else {
            progress = nil
        }
        return DataProgressDecision(resetTimeoutInterval: stallTimeout, progress: progress)
    }

    public mutating func handleFinished() -> Bool {
        guard !isCompleted else { return false }
        isCompleted = true
        return true
    }
}
