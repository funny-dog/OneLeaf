import XCTest
@testable import OneLeafCore

final class UpdateTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneLeafUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - VersionComparator

    func testVersionComparison() {
        XCTAssertEqual(VersionComparator.compareVersions("v1.0.1", "1.0.0"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compareVersions("1.10.0", "1.9.9"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compareVersions("1.0.0", "v1.0.0"), .orderedSame)
        XCTAssertEqual(VersionComparator.compareVersions("1.0", "1.0.0"), .orderedSame)
        XCTAssertEqual(VersionComparator.compareVersions("0.9.9", "1.0.0"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compareVersions("v2.0.0-beta.1", "1.9.9"), .orderedDescending)
    }

    // MARK: - UpdateIntegrity

    func testChecksumParsingRejectsNonHexAndHTML() {
        let validHex = String(repeating: "a1b2c3d4", count: 8)
        XCTAssertEqual(UpdateIntegrity.parseChecksum("\(validHex.uppercased())  OneLeaf-v1.1.0.zip\n"), validHex)
        XCTAssertNil(UpdateIntegrity.parseChecksum("<!doctype html><html>error</html>"))
        XCTAssertNil(UpdateIntegrity.parseChecksum("12345678"))
        XCTAssertNil(UpdateIntegrity.parseChecksum(String(repeating: "z", count: 64)))

        XCTAssertEqual(UpdateIntegrity.parseAssetDigest("sha256:\(validHex.uppercased())"), validHex)
        XCTAssertNil(UpdateIntegrity.parseAssetDigest("sha1:\(validHex)"))
        XCTAssertNil(UpdateIntegrity.parseAssetDigest(nil))
    }

    func testSHA256StreamingHash() throws {
        let fileURL = tempDir.appendingPathComponent("sample.bin")
        try Data("abc".utf8).write(to: fileURL)
        let hash = try UpdateIntegrity.sha256Hex(of: fileURL)
        XCTAssertEqual(hash.count, 64)
        // Standard NIST SHA-256("abc")
        XCTAssertEqual(hash, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: - UpdatePolicy

    func testReleaseStatusWithDigestAsset() throws {
        let digestHex = String(repeating: "f", count: 64)
        let json = """
        {
          "tag_name": "v1.1.0",
          "html_url": "https://github.com/funny-dog/OneLeaf/releases/tag/v1.1.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "OneLeaf-v1.1.0.zip",
              "browser_download_url": "https://github.com/funny-dog/OneLeaf/releases/download/v1.1.0/OneLeaf-v1.1.0.zip",
              "digest": "sha256:\(digestHex)"
            }
          ]
        }
        """
        let status = try UpdatePolicy.releaseStatus(from: Data(json.utf8), currentVersion: "1.0.0")
        XCTAssertEqual(
            status,
            .updateAvailable(
                version: "v1.1.0",
                releaseURL: URL(string: "https://github.com/funny-dog/OneLeaf/releases/tag/v1.1.0")!,
                downloadURL: URL(string: "https://github.com/funny-dog/OneLeaf/releases/download/v1.1.0/OneLeaf-v1.1.0.zip")!,
                checksum: .digest(digestHex)
            )
        )
    }

    func testReleaseStatusFallsBackToSha256FileAndRejectsForeignDownloadURL() throws {
        let validJSON = """
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/funny-dog/OneLeaf/releases/tag/v1.2.0",
          "assets": [
            {
              "name": "OneLeaf-v1.2.0.zip",
              "browser_download_url": "https://github.com/funny-dog/OneLeaf/releases/download/v1.2.0/OneLeaf-v1.2.0.zip"
            },
            {
              "name": "OneLeaf-v1.2.0.zip.sha256",
              "browser_download_url": "https://github.com/funny-dog/OneLeaf/releases/download/v1.2.0/OneLeaf-v1.2.0.zip.sha256"
            }
          ]
        }
        """
        let status = try UpdatePolicy.releaseStatus(from: Data(validJSON.utf8), currentVersion: "1.0.0")
        guard case .updateAvailable(let version, _, let downloadURL, let checksum) = status else {
            XCTFail("Expected updateAvailable")
            return
        }
        XCTAssertEqual(version, "v1.2.0")
        XCTAssertEqual(downloadURL?.absoluteString, "https://github.com/funny-dog/OneLeaf/releases/download/v1.2.0/OneLeaf-v1.2.0.zip")
        XCTAssertEqual(checksum, .file(URL(string: "https://github.com/funny-dog/OneLeaf/releases/download/v1.2.0/OneLeaf-v1.2.0.zip.sha256")!))

        // Foreign host must not yield auto-download URL
        let foreignJSON = """
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/funny-dog/OneLeaf/releases/tag/v1.2.0",
          "assets": [
            {
              "name": "OneLeaf-v1.2.0.zip",
              "browser_download_url": "https://evil.example.com/OneLeaf-v1.2.0.zip",
              "digest": "sha256:\(String(repeating: "a", count: 64))"
            }
          ]
        }
        """
        let foreignStatus = try UpdatePolicy.releaseStatus(from: Data(foreignJSON.utf8), currentVersion: "1.0.0")
        if case .updateAvailable(_, _, let dl, let cs) = foreignStatus {
            XCTAssertNil(dl)
            XCTAssertNil(cs)
        } else {
            XCTFail("Expected updateAvailable without download URL")
        }
    }

    func testReleaseStatusUpToDateAndIgnoresDraftOrPrerelease() throws {
        let sameVersionJSON = """
        {
          "tag_name": "v1.0.0",
          "html_url": "https://github.com/funny-dog/OneLeaf/releases/tag/v1.0.0",
          "assets": []
        }
        """
        XCTAssertEqual(try UpdatePolicy.releaseStatus(from: Data(sameVersionJSON.utf8), currentVersion: "1.0.0"), .upToDate)

        let prereleaseJSON = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://github.com/funny-dog/OneLeaf/releases/tag/v2.0.0",
          "prerelease": true,
          "assets": []
        }
        """
        XCTAssertEqual(try UpdatePolicy.releaseStatus(from: Data(prereleaseJSON.utf8), currentVersion: "1.0.0"), .upToDate)
    }

    func testDownloadTimeoutTrackerStateMachine() {
        var tracker = DownloadTimeoutTracker(firstByteTimeout: 15, stallTimeout: 10)
        XCTAssertEqual(tracker.initialTimeout(), 15)

        let d1 = tracker.handleDataWritten(bytesWritten: 50, totalBytesWritten: 50, totalBytesExpected: 200)
        XCTAssertEqual(d1?.resetTimeoutInterval, 10)
        XCTAssertEqual(d1?.progress ?? -1, 0.25, accuracy: 0.0001)

        let d2 = tracker.handleDataWritten(bytesWritten: 50, totalBytesWritten: 100, totalBytesExpected: -1)
        XCTAssertEqual(d2?.resetTimeoutInterval, 10)
        XCTAssertNil(d2?.progress)

        XCTAssertTrue(tracker.handleFinished())
        XCTAssertFalse(tracker.handleFinished())
        XCTAssertNil(tracker.handleDataWritten(bytesWritten: 10, totalBytesWritten: 110, totalBytesExpected: 200))
    }

    // MARK: - UpdatePackageCheck

    private func makeFakeBundle(
        name: String = "OneLeaf.app",
        bundleId: String = "io.oneleaf.app",
        version: String = "1.1.0",
        build: String = "2",
        minOS: String = "13.0"
    ) throws -> URL {
        let appURL = tempDir.appendingPathComponent(name, isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleId,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
            "LSMinimumSystemVersion": minOS
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
        return appURL
    }

    func testPackageValidationSucceedsAndCatchesMismatches() throws {
        let validApp = try makeFakeBundle(version: "1.1.0", build: "2", minOS: "13.0")
        XCTAssertNoThrow(
            try UpdatePackageCheck.validate(
                appAt: validApp,
                expectation: .init(expectedVersion: "v1.1.0", currentVersion: "1.0.0", operatingSystemVersion: "14.5.0")
            )
        )

        // Version mismatch
        XCTAssertThrowsError(
            try UpdatePackageCheck.validate(
                appAt: validApp,
                expectation: .init(expectedVersion: "v1.2.0", currentVersion: "1.0.0", operatingSystemVersion: "14.5.0")
            )
        ) { error in
            XCTAssertEqual(error as? UpdatePackageCheck.Failure, .versionMismatch(expected: "1.2.0", actual: "1.1.0"))
        }

        // Not newer
        XCTAssertThrowsError(
            try UpdatePackageCheck.validate(
                appAt: validApp,
                expectation: .init(expectedVersion: "v1.1.0", currentVersion: "1.1.0", operatingSystemVersion: "14.5.0")
            )
        ) { error in
            XCTAssertEqual(error as? UpdatePackageCheck.Failure, .notNewer(version: "1.1.0", current: "1.1.0"))
        }

        // Unsupported OS
        let newerOSApp = try makeFakeBundle(name: "OneLeafNewOS.app", version: "1.1.0", build: "2", minOS: "15.0")
        XCTAssertThrowsError(
            try UpdatePackageCheck.validate(
                appAt: newerOSApp,
                expectation: .init(expectedVersion: "v1.1.0", currentVersion: "1.0.0", operatingSystemVersion: "14.6.1")
            )
        ) { error in
            XCTAssertEqual(error as? UpdatePackageCheck.Failure, .unsupportedSystem(required: "15.0", current: "14.6.1"))
        }

        // Bundle ID mismatch
        let wrongIdApp = try makeFakeBundle(name: "Wrong.app", bundleId: "com.evil.app", version: "1.1.0", build: "2")
        XCTAssertThrowsError(
            try UpdatePackageCheck.validate(
                appAt: wrongIdApp,
                expectation: .init(expectedVersion: "v1.1.0", currentVersion: "1.0.0", operatingSystemVersion: "14.6.1")
            )
        ) { error in
            XCTAssertEqual(error as? UpdatePackageCheck.Failure, .bundleIdentifierMismatch(expected: "io.oneleaf.app", actual: "com.evil.app"))
        }
    }

    // MARK: - UpdateInstallReceipt

    func testInstallReceiptCleansUpOnlyMatchingTargetInstance() throws {
        let stateDir = tempDir.appendingPathComponent("state", isDirectory: true)
        let installDir = tempDir.appendingPathComponent("Applications", isDirectory: true)
        let otherDir = tempDir.appendingPathComponent("DevBuild", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)

        let backupApp = installDir.appendingPathComponent("OneLeaf.old.app", isDirectory: true)
        try FileManager.default.createDirectory(at: backupApp, withIntermediateDirectories: true)
        let targetApp = installDir.appendingPathComponent("OneLeaf.app", isDirectory: true)
        let devApp = otherDir.appendingPathComponent("OneLeaf.app", isDirectory: true)

        let receiptPlist: [String: Any] = [
            "version": "1.1.0",
            "backup": backupApp.path,
            "installedAt": "2026-12-18T00:00:00Z"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: receiptPlist, format: .xml, options: 0)
        try data.write(to: UpdateInstallReceipt.receiptURL(in: stateDir))

        // Running from DevBuild should NOT touch /Applications backup
        XCTAssertFalse(
            UpdateInstallReceipt.completeIfApplicable(
                stateDirectory: stateDir,
                runningBundleURL: devApp,
                currentVersion: "1.1.0"
            )
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupApp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: UpdateInstallReceipt.receiptURL(in: stateDir).path))

        // Running older version at target should NOT confirm
        XCTAssertFalse(
            UpdateInstallReceipt.completeIfApplicable(
                stateDirectory: stateDir,
                runningBundleURL: targetApp,
                currentVersion: "1.0.0"
            )
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupApp.path))

        // Running new version at target confirms and cleans up both backup and receipt
        XCTAssertTrue(
            UpdateInstallReceipt.completeIfApplicable(
                stateDirectory: stateDir,
                runningBundleURL: targetApp,
                currentVersion: "1.1.0"
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupApp.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: UpdateInstallReceipt.receiptURL(in: stateDir).path))
    }

    func testAppSettingsBackwardCompatibleDecodeForAutoUpdates() throws {
        let oldJSON = #"{"floatMainWindowOnTop":true}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(oldJSON.utf8))
        XCTAssertFalse(decoded.automaticallyCheckAndInstallUpdates)
        XCTAssertEqual(decoded.toggleMainShortcut, .defaultToggleMain)
    }
}
