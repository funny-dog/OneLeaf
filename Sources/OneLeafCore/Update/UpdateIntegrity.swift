import Foundation
import CryptoKit
import Security

/// 代码签名校验工具（基于系统 Security 框架）
public enum CodeSignatureCheck {
    public enum Signature: Equatable, Sendable {
        /// 证书签名对应的叶子证书 SHA-1 指纹（大写十六进制）
        case certificate(leafSHA1: String)
        case adHoc
        /// 未签名或读取失败：绝不放行
        case unreadable
    }

    public static func designatedRequirement(ofCodeAt url: URL) -> String? {
        guard let code = staticCode(at: url) else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess,
              let requirement else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return nil }
        return text as String
    }

    /// 校验磁盘上代码签名完好（含嵌套代码与全部架构）且满足指定签名规则
    public static func codeAt(_ url: URL, satisfies requirementText: String) -> Bool {
        guard let code = staticCode(at: url) else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            return false
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// 校验磁盘上代码签名自身是否完好（不要求特定证书，用于 ad-hoc 旧版升级到新包的底线校验）
    public static func hasValidSignature(at url: URL) -> Bool {
        guard let code = staticCode(at: url) else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// 读取代码签名类型：证书签名返回叶子证书 SHA-1，ad-hoc 返回 `.adHoc`，读取失败或未签名返回 `.unreadable`
    public static func signatureStatus(ofCodeAt url: URL) -> Signature {
        guard let code = staticCode(at: url) else { return .unreadable }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as NSDictionary? else { return .unreadable }
        if let certificates = dictionary[kSecCodeInfoCertificates] as? [SecCertificate], let leaf = certificates.first {
            let der = SecCertificateCopyData(leaf) as Data
            let sha1 = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined()
            return .certificate(leafSHA1: sha1)
        }
        if dictionary[kSecCodeInfoIdentifier] != nil {
            return .adHoc
        }
        return .unreadable
    }

    private static func staticCode(at url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }
}

/// 更新包完整性校验：SHA-256 解析、流式摘要计算与代码签名同源验证
public enum UpdateIntegrity {
    private static let chunkSize = 1 << 20

    public enum SignatureFailure: Error, Equatable, LocalizedError, Sendable {
        case candidateSignatureUnreadable
        case currentSignatureUnreadable
        case signatureMismatch

        public var errorDescription: String? {
            switch self {
            case .candidateSignatureUnreadable:
                return L10n.t("update.error.candidate_sig_unreadable")
            case .currentSignatureUnreadable:
                return L10n.t("update.error.current_sig_unreadable")
            case .signatureMismatch:
                return L10n.t("update.error.sig_mismatch")
            }
        }
    }

    /// 解析 `shasum -a 256` 文本输出（形如 `<hash>  <filename>`），仅接受 64 位 ASCII 十六进制
    public static func parseChecksum(_ text: String) -> String? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces).first ?? ""
        return normalizedSHA256(token)
    }

    /// 解析 GitHub Releases API 资产的 `digest` 字段（形如 `sha256:<hex>`）
    public static func parseAssetDigest(_ digest: String?) -> String? {
        guard let digest = digest?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let prefix = "sha256:"
        guard digest.lowercased().hasPrefix(prefix) else { return nil }
        return normalizedSHA256(String(digest.dropFirst(prefix.count)))
    }

    private static func normalizedSHA256(_ token: String) -> String? {
        guard token.count == 64, token.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return token.lowercased()
    }

    /// 流式计算普通文件的 SHA-256 小写十六进制摘要
    public static func sha256Hex(of url: URL) throws -> String {
        guard try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkSize) }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 证书签名升级要求：同 bundle identifier + 同一叶子证书 SHA-1 指纹
    public static func signingRequirement(leafCertificateSHA1 leaf: String) -> String {
        "identifier \"\(UpdatePolicy.bundleIdentifier)\" and certificate leaf = H\"\(leaf)\""
    }

    /// 校验候选更新包与当前运行应用的签名有效性及同证书约束
    public static func verifyUpdateSignatures(candidateApp: URL, currentApp: URL) throws {
        let currentSig = CodeSignatureCheck.signatureStatus(ofCodeAt: currentApp)
        let candidateSig = CodeSignatureCheck.signatureStatus(ofCodeAt: candidateApp)

        guard currentSig != .unreadable else { throw SignatureFailure.currentSignatureUnreadable }
        guard candidateSig != .unreadable else { throw SignatureFailure.candidateSignatureUnreadable }

        switch currentSig {
        case .certificate(let leaf):
            let requirement = signingRequirement(leafCertificateSHA1: leaf)
            guard CodeSignatureCheck.codeAt(candidateApp, satisfies: requirement) else {
                throw SignatureFailure.signatureMismatch
            }
        case .adHoc:
            // ad-hoc 本地构建允许升级到签名完好且 bundle id 匹配的正式包
            let idRequirement = "identifier \"\(UpdatePolicy.bundleIdentifier)\""
            guard CodeSignatureCheck.codeAt(candidateApp, satisfies: idRequirement) else {
                throw SignatureFailure.signatureMismatch
            }
        case .unreadable:
            throw SignatureFailure.currentSignatureUnreadable
        }
    }
}
