import CryptoKit
import Foundation

struct SelfUpdateTests {
    static func runAll() async throws {
        let tests: [(String, () async throws -> Void)] = [
            ("SelfUpdateService parses GitHub releases, skips drafts, and detects up-to-date versions", { try testGitHubReleaseParsing() }),
            ("SelfUpdateService sanitizes release bodies by stripping install guides and comments", { testSanitizeReleaseBody() }),
            ("SelfUpdateService extracts single- and multi-version changelog notes", { testExtractChangelogNotes() }),
            ("SelfUpdateService parses structured release note blocks", { testParseReleaseNoteBlocks() }),
            ("SelfUpdateService enriches update checks from CHANGELOG.md with graceful fallback", { try await testCheckForUpdatesChangelogFallback() }),
            ("SelfUpdateService parses SHA-256 checksum lines and rejects malformed hashes", { testSHA256Parsing() }),
            ("SelfUpdateService computes streaming SHA-256 file digests", { try testSHA256FileHashing() }),
            ("SelfUpdateService stages verified updates and rejects bad checksums, missing checksums, untrusted URLs, or bundle IDs", { try await testDownloadAndStageVerification() }),
            ("SelfUpdateService validates code signing team IDs and authorities", { try testCodeSignIdentityValidation() }),
            ("SelfUpdateService enforces install guards and swaps or rolls back bundles safely", { try testScheduleAndInstallScript() })
        ]

        for (name, test) in tests {
            try await test()
            print("PASS \(name)")
        }
    }

    private static func testGitHubReleaseParsing() throws {
        let json = """
        {
          "tag_name": "v0.2.0",
          "body": "Bug fixes and improvements.",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0",
          "draft": false,
          "published_at": "2026-12-01T07:00:00Z",
          "assets": [
            {
              "name": "MacZestKit-0.2.0.dmg",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.dmg"
            },
            {
              "name": "MacZestKit-0.2.0.zip",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip"
            },
            {
              "name": "MacZestKit-0.2.0.zip.sha256",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip.sha256"
            }
          ]
        }
        """.data(using: .utf8)!

        let available = try SelfUpdateService.parseGitHubRelease(data: json, currentVersion: "0.1.0")
        guard case .updateAvailable(let release) = available else {
            throw Failure("Expected updateAvailable for 0.1.0 -> 0.2.0")
        }
        expect(release.version == "0.2.0")
        expect(release.tagName == "v0.2.0")
        expect(release.releaseNotes == "Bug fixes and improvements.")
        expect(release.zipDownloadURL.lastPathComponent == "MacZestKit-0.2.0.zip")
        expect(release.checksumURL?.lastPathComponent == "MacZestKit-0.2.0.zip.sha256")

        let upToDate = try SelfUpdateService.parseGitHubRelease(data: json, currentVersion: "0.2.0")
        expect(upToDate == .upToDate(currentVersion: "0.2.0", latestVersion: "0.2.0"))

        let draftJSON = """
        {
          "tag_name": "v0.3.0",
          "body": "",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v0.3.0",
          "draft": true,
          "assets": []
        }
        """.data(using: .utf8)!
        do {
            _ = try SelfUpdateService.parseGitHubRelease(data: draftJSON, currentVersion: "0.1.0")
            throw Failure("Expected draft release to throw invalidReleaseResponse")
        } catch let error as SelfUpdateError {
            expect(error == .invalidReleaseResponse)
        }
        let untrustedAssetJSON = """
        {
          "tag_name": "v0.3.0",
          "body": "",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v0.3.0",
          "draft": false,
          "assets": [
            {
              "name": "MacZestKit-0.3.0.zip",
              "browser_download_url": "https://evil.example/MacZestKit-0.3.0.zip"
            }
          ]
        }
        """.data(using: .utf8)!
        do {
            _ = try SelfUpdateService.parseGitHubRelease(data: untrustedAssetJSON, currentVersion: "0.1.0")
            throw Failure("Expected untrusted asset URL to throw invalidReleaseResponse")
        } catch let error as SelfUpdateError {
            expect(error == .invalidReleaseResponse)
        }

        let httpHTMLJSON = """
        {
          "tag_name": "v0.3.0",
          "body": "",
          "html_url": "http://github.com/huakwan/maczestkit/releases/tag/v0.3.0",
          "draft": false,
          "assets": [
            {
              "name": "MacZestKit-0.3.0.zip",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.3.0/MacZestKit-0.3.0.zip"
            }
          ]
        }
        """.data(using: .utf8)!
        do {
            _ = try SelfUpdateService.parseGitHubRelease(data: httpHTMLJSON, currentVersion: "0.1.0")
            throw Failure("Expected http html_url to throw invalidReleaseResponse")
        } catch let error as SelfUpdateError {
            expect(error == .invalidReleaseResponse)
        }
    }

    private static func testSanitizeReleaseBody() {
        let guideOnly = """
        <!-- maczestkit-install-guide-start -->
        ## Requirements

        - macOS 14.0 (Sonoma) or later
        <!-- maczestkit-install-guide-end -->
        """
        expect(SelfUpdateService.sanitizeReleaseBody(guideOnly) == nil)
        expect(SelfUpdateService.sanitizeReleaseBody(nil) == nil)

        let withCustomNotes = """
        <!-- maczestkit-changelog-start -->
        ## What's Changed

        ### Bug Fixes

        * Fixed self-update popup notes.
        <!-- maczestkit-changelog-end -->

        <!-- maczestkit-install-guide-start -->
        ## Requirements
        - macOS 14.0
        <!-- maczestkit-install-guide-end -->

        **Full Changelog**: https://github.com/huakwan/maczestkit/compare/v1.3.4...v1.3.5
        """
        let sanitized = SelfUpdateService.sanitizeReleaseBody(withCustomNotes)
        expect(sanitized == "## What's Changed\n\n### Bug Fixes\n\n* Fixed self-update popup notes.")

        let bareFullChangelog = "Full Changelog: https://github.com/huakwan/maczestkit/compare/v1.3.4...v1.3.5\n"
        expect(SelfUpdateService.sanitizeReleaseBody(bareFullChangelog) == nil)
    }

    private static func testExtractChangelogNotes() {
        let changelog = """
        # Changelog

        ## [1.3.5](https://github.com/huakwan/maczestkit/compare/v1.3.4...v1.3.5) (2026-12-26)

        ### Bug Fixes

        * **self-update:** enforce checksums ([b341582](https://github.com/huakwan/maczestkit/commit/b341582c5f6ae02afb62e2c1c3cb546bf275ad3a))
        * updates validate external URL schemes ([259b3e0](https://github.com/huakwan/maczestkit/commit/259b3e0e7143868ca7215239b07490f467c1e2f6))

        ## [1.3.4](https://github.com/huakwan/maczestkit/compare/v1.3.3...v1.3.4) (2026-12-21)

        ### Features

        * sound play non-blocking trash audio ([308f730](https://github.com/huakwan/maczestkit/commit/308f7307c6077d50c1c0ee2cf6c3f454d350ece6))

        ## [1.3.3](https://github.com/huakwan/maczestkit/compare/v1.3.2...v1.3.3) (2026-12-19)

        ### Bug Fixes

        * window center main window on launch ([f06bba4](https://github.com/huakwan/maczestkit/commit/f06bba45dc3bd84e19b005d2d9637a434cf506af))

        ## [1.3.2](https://github.com/huakwan/maczestkit/compare/v1.3.1...v1.3.2) (2026-12-10)

        ### Features

        * older feature ([734b8b8](https://github.com/huakwan/maczestkit/commit/734b8b827fdd6ad0aaf6783828ca9d56b19505ab))

        ## 1.0.0 (2026-12-01)

        ### Features

        * initial release ([0155e6d](https://github.com/huakwan/maczestkit/commit/0155e6d0b390f2c43a5eb20d7fc635daf87947f8))
        """

        // Single-version upgrade omits redundant version heading and strips commit hash links
        let single = SelfUpdateService.extractChangelogNotes(
            from: changelog,
            currentVersion: "1.3.4",
            latestVersion: "1.3.5"
        )
        expect(single == """
        ### Bug Fixes

        * **self-update:** enforce checksums
        * updates validate external URL schemes
        """)

        // Multi-version upgrade includes every skipped version up to latest and excludes <= current
        let multi = SelfUpdateService.extractChangelogNotes(
            from: changelog,
            currentVersion: "1.3.2",
            latestVersion: "1.3.5"
        )
        expect(multi == """
        ## v1.3.5 (2026-12-26)

        ### Bug Fixes

        * **self-update:** enforce checksums
        * updates validate external URL schemes

        ## v1.3.4 (2026-12-21)

        ### Features

        * sound play non-blocking trash audio

        ## v1.3.3 (2026-12-19)

        ### Bug Fixes

        * window center main window on launch
        """)

        // Heading without compare link (e.g. ## 1.0.0 (2026-12-01))
        let initial = SelfUpdateService.extractChangelogNotes(
            from: changelog,
            currentVersion: "0.9.0",
            latestVersion: "1.0.0"
        )
        expect(initial == """
        ### Features

        * initial release
        """)
    }

    private static func testParseReleaseNoteBlocks() {
        let notes = """
        ## [v1.3.5](https://github.com/huakwan/maczestkit/compare/v1.3.4...v1.3.5) (2026-12-26)

        ### Bug Fixes

        * **self-update:** enforce checksums
        - validate URL schemes

        #### Details

        Extra context paragraph.
        """
        let blocks = SelfUpdateService.parseReleaseNoteBlocks(notes)
        expect(blocks == [
            .versionHeading("v1.3.5 (2026-12-26)"),
            .sectionHeading("Bug Fixes"),
            .bullet("**self-update:** enforce checksums"),
            .bullet("validate URL schemes"),
            .sectionHeading("Details"),
            .paragraph("Extra context paragraph.")
        ])
    }

    private static func testCheckForUpdatesChangelogFallback() async throws {
        let releaseJSON = """
        {
          "tag_name": "v1.3.5",
          "body": "<!-- maczestkit-install-guide-start -->\\n## Requirements\\n- macOS 14.0\\n<!-- maczestkit-install-guide-end -->",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v1.3.5",
          "draft": false,
          "published_at": "2026-12-26T07:00:00Z",
          "assets": [
            {
              "name": "MacZestKit-1.3.5.zip",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v1.3.5/MacZestKit-1.3.5.zip"
            }
          ]
        }
        """.data(using: .utf8)!

        let changelogMD = """
        # Changelog

        ## [1.3.5](https://github.com/huakwan/maczestkit/compare/v1.3.4...v1.3.5) (2026-12-26)

        ### Bug Fixes

        * enforce checksums ([b341582](https://github.com/huakwan/maczestkit/commit/b341582c5f6ae02afb62e2c1c3cb546bf275ad3a))
        """.data(using: .utf8)!

        let enrichedService = SelfUpdateService(
            fetchData: { url in
                if url.host == "api.github.com" {
                    return (releaseJSON, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                expect(url.absoluteString == "https://raw.githubusercontent.com/huakwan/maczestkit/v1.3.5/CHANGELOG.md")
                return (changelogMD, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        guard case .updateAvailable(let enrichedRelease) = await enrichedService.checkForUpdates(currentVersion: "1.3.4") else {
            throw Failure("Expected updateAvailable when CHANGELOG.md succeeds")
        }
        expect(enrichedRelease.releaseNotes == "### Bug Fixes\n\n* enforce checksums")

        // 404 on CHANGELOG.md must fall back to sanitized release body without failing the update check
        let fallbackService = SelfUpdateService(
            fetchData: { url in
                if url.host == "api.github.com" {
                    return (releaseJSON, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
        )
        guard case .updateAvailable(let fallbackRelease) = await fallbackService.checkForUpdates(currentVersion: "1.3.4") else {
            throw Failure("Expected updateAvailable even when CHANGELOG.md returns 404")
        }
        expect(fallbackRelease.releaseNotes == nil)

        // Check tagName path traversal guard on changelogURL
        expect(enrichedService.changelogURL(for: "v1.3.5") != nil)
        expect(enrichedService.changelogURL(for: "../main") == nil)
        expect(enrichedService.changelogURL(for: "tags/v1.3.5") == nil)
        expect(enrichedService.changelogURL(for: "") == nil)
    }

    private static func testSHA256Parsing() {
        let validHash = String(repeating: "a", count: 64)
        let upperHash = String(repeating: "B", count: 64)

        expect(SelfUpdateService.parseSHA256(
            from: "\(upperHash)  MacZestKit-0.2.0.zip\n",
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == upperHash.lowercased())

        let multiLine = """
        \(String(repeating: "1", count: 64))  MacZestKit-0.2.0.dmg
        \(validHash) *MacZestKit-0.2.0.zip
        """
        expect(SelfUpdateService.parseSHA256(
            from: multiLine,
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == validHash)

        expect(SelfUpdateService.parseSHA256(
            from: validHash,
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == validHash)

        expect(SelfUpdateService.parseSHA256(
            from: "not-a-hash  MacZestKit-0.2.0.zip",
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == nil)
    }

    private static func testSHA256FileHashing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("sample.bin")
        let payload = Data("maczestkit-update-payload".utf8)
        try payload.write(to: file)

        let expected = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let actual = try SelfUpdateService.sha256Hex(of: file)
        expect(actual == expected)
    }

    private static func testDownloadAndStageVerification() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let fakeZip = root.appendingPathComponent("MacZestKit-0.2.0.zip")
        let zipPayload = Data("fake-zip-bytes".utf8)
        try zipPayload.write(to: fakeZip)
        let expectedHash = SHA256.hash(data: zipPayload).map { String(format: "%02x", $0) }.joined()
        let checksumText = "\(expectedHash)  MacZestKit-0.2.0.zip\n"

        let zipURL = URL(string: "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip")!
        let checksumURL = URL(string: "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip.sha256")!
        let release = SelfUpdateRelease(
            version: "0.2.0",
            tagName: "v0.2.0",
            releaseNotes: nil,
            publishedAt: nil,
            htmlURL: URL(string: "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0")!,
            zipDownloadURL: zipURL,
            checksumURL: checksumURL,
            expectedSHA256: nil
        )

        let validService = SelfUpdateService(
            fetchData: { url in
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(checksumText.utf8), response)
            },
            downloadFile: { _, onProgress in
                let copy = root.appendingPathComponent("dl-\(UUID().uuidString).zip")
                try FileManager.default.copyItem(at: fakeZip, to: copy)
                onProgress(1.0)
                return copy
            },
            extractZip: { _, destination in
                try createAppBundle(
                    in: destination,
                    name: "MacZestKit",
                    bundleID: "com.huakwan.maczestkit",
                    version: "0.2.0"
                )
            },
            verifyCodeSignature: { _ in }
        )

        let stagedApp = try await validService.downloadAndStageUpdate(release)
        defer { try? FileManager.default.removeItem(at: stagedApp.deletingLastPathComponent()) }
        expect(stagedApp.lastPathComponent == "MacZestKit.app")
        expect(FileManager.default.fileExists(atPath: stagedApp.path))

        // Checksum mismatch
        let badHashService = SelfUpdateService(
            fetchData: { url in
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let wrong = "\(String(repeating: "0", count: 64))  MacZestKit-0.2.0.zip\n"
                return (Data(wrong.utf8), response)
            },
            downloadFile: validService.downloadFile,
            extractZip: validService.extractZip,
            verifyCodeSignature: { _ in }
        )
        do {
            _ = try await badHashService.downloadAndStageUpdate(release)
            throw Failure("Expected checksumMismatch error")
        } catch let error as SelfUpdateError {
            if case .checksumMismatch = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // Wrong bundle ID
        let wrongBundleService = SelfUpdateService(
            fetchData: validService.fetchData,
            downloadFile: validService.downloadFile,
            extractZip: { _, destination in
                try createAppBundle(
                    in: destination,
                    name: "MacZestKit",
                    bundleID: "com.example.malicious",
                    version: "0.2.0"
                )
            },
            verifyCodeSignature: { _ in }
        )
        do {
            _ = try await wrongBundleService.downloadAndStageUpdate(release)
            throw Failure("Expected invalidBundle error for wrong bundle ID")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // Missing checksum must fail closed
        let releaseWithoutChecksum = SelfUpdateRelease(
            version: "0.2.0",
            tagName: "v0.2.0",
            releaseNotes: nil,
            publishedAt: nil,
            htmlURL: URL(string: "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0")!,
            zipDownloadURL: zipURL,
            checksumURL: nil,
            expectedSHA256: nil
        )
        do {
            _ = try await validService.downloadAndStageUpdate(releaseWithoutChecksum)
            throw Failure("Expected missingChecksum error when no checksum is provided")
        } catch let error as SelfUpdateError {
            expect(error == .missingChecksum)
        }

        // Untrusted download URL must fail closed
        let untrustedRelease = SelfUpdateRelease(
            version: "0.2.0",
            tagName: "v0.2.0",
            releaseNotes: nil,
            publishedAt: nil,
            htmlURL: URL(string: "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0")!,
            zipDownloadURL: URL(string: "https://evil.example/MacZestKit-0.2.0.zip")!,
            checksumURL: nil,
            expectedSHA256: expectedHash
        )
        do {
            _ = try await validService.downloadAndStageUpdate(untrustedRelease)
            throw Failure("Expected untrustedDownloadURL error for non-GitHub URL")
        } catch let error as SelfUpdateError {
            if case .untrustedDownloadURL = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // HTTP download URL must fail closed
        let httpRelease = SelfUpdateRelease(
            version: "0.2.0",
            tagName: "v0.2.0",
            releaseNotes: nil,
            publishedAt: nil,
            htmlURL: URL(string: "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0")!,
            zipDownloadURL: URL(string: "http://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip")!,
            checksumURL: nil,
            expectedSHA256: expectedHash
        )
        do {
            _ = try await validService.downloadAndStageUpdate(httpRelease)
            throw Failure("Expected untrustedDownloadURL error for HTTP URL")
        } catch let error as SelfUpdateError {
            if case .untrustedDownloadURL = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }
    }

    private static func testCodeSignIdentityValidation() throws {
        let devIDOutput = """
        Executable=/Applications/MacZestKit.app/Contents/MacOS/MacZestKit
        Identifier=com.huakwan.maczestkit
        Format=app bundle with Mach-O universal (x86_64 arm64)
        Authority=Developer ID Application: Example Corp (TEAM123456)
        Authority=Developer ID Certification Authority
        TeamIdentifier=TEAM123456
        """
        let otherTeamOutput = """
        Identifier=com.huakwan.maczestkit
        Authority=Developer ID Application: Attacker (TEAM999999)
        TeamIdentifier=TEAM999999
        """
        let adHocOutput = """
        Identifier=com.huakwan.maczestkit
        Signature=adhoc
        TeamIdentifier=not set
        """
        let wrongIDOutput = """
        Identifier=com.attacker.fake
        Authority=Developer ID Application: Example Corp (TEAM123456)
        TeamIdentifier=TEAM123456
        """
        let localCertOutput = """
        Identifier=com.huakwan.maczestkit
        Authority=MacZestKit Local Signing
        TeamIdentifier=not set
        """
        let otherLocalCertOutput = """
        Identifier=com.huakwan.maczestkit
        Authority=Other Local Cert
        TeamIdentifier=not set
        """

        let devID = SelfUpdateService.parseCodeSignMetadata(devIDOutput)
        expect(devID.identifier == "com.huakwan.maczestkit")
        expect(devID.teamIdentifier == "TEAM123456")
        expect(devID.authorities.first == "Developer ID Application: Example Corp (TEAM123456)")
        expect(!devID.isAdHoc)

        let adHoc = SelfUpdateService.parseCodeSignMetadata(adHocOutput)
        expect(adHoc.teamIdentifier == nil)
        expect(adHoc.isAdHoc)

        // Matching team ID succeeds
        try SelfUpdateService.validateSigningIdentity(
            staged: devID,
            current: devID,
            expectedBundleID: "com.huakwan.maczestkit"
        )

        // Mismatched team ID rejected
        let otherTeam = SelfUpdateService.parseCodeSignMetadata(otherTeamOutput)
        do {
            try SelfUpdateService.validateSigningIdentity(staged: otherTeam, current: devID, expectedBundleID: "com.huakwan.maczestkit")
            throw Failure("Expected team ID mismatch to fail")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else { throw Failure("Unexpected error: \(error)") }
        }

        // Downgrade from Team ID to ad-hoc rejected
        do {
            try SelfUpdateService.validateSigningIdentity(staged: adHoc, current: devID, expectedBundleID: "com.huakwan.maczestkit")
            throw Failure("Expected downgrade from Team ID to ad-hoc to fail")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else { throw Failure("Unexpected error: \(error)") }
        }

        // Mismatched identifier rejected
        let wrongID = SelfUpdateService.parseCodeSignMetadata(wrongIDOutput)
        do {
            try SelfUpdateService.validateSigningIdentity(staged: wrongID, current: devID, expectedBundleID: "com.huakwan.maczestkit")
            throw Failure("Expected identifier mismatch to fail")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else { throw Failure("Unexpected error: \(error)") }
        }

        // Matching authority succeeds; downgrade or mismatch rejected
        let localCert = SelfUpdateService.parseCodeSignMetadata(localCertOutput)
        let otherLocalCert = SelfUpdateService.parseCodeSignMetadata(otherLocalCertOutput)
        try SelfUpdateService.validateSigningIdentity(staged: localCert, current: localCert, expectedBundleID: "com.huakwan.maczestkit")
        do {
            try SelfUpdateService.validateSigningIdentity(staged: adHoc, current: localCert, expectedBundleID: "com.huakwan.maczestkit")
            throw Failure("Expected downgrade from authority to ad-hoc to fail")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else { throw Failure("Unexpected error: \(error)") }
        }
        do {
            try SelfUpdateService.validateSigningIdentity(staged: otherLocalCert, current: localCert, expectedBundleID: "com.huakwan.maczestkit")
            throw Failure("Expected authority mismatch to fail")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else { throw Failure("Unexpected error: \(error)") }
        }

        // Ad-hoc to ad-hoc succeeds
        try SelfUpdateService.validateSigningIdentity(staged: adHoc, current: adHoc, expectedBundleID: "com.huakwan.maczestkit")
    }

    private static func testScheduleAndInstallScript() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = SelfUpdateService(launchInstallerScript: { _, _ in })
        let devTarget = root.appendingPathComponent("MacZestKitDev.app", isDirectory: true)
        let stagedDummy = root.appendingPathComponent("staged/MacZestKit.app", isDirectory: true)
        do {
            try service.scheduleInstall(stagedApp: stagedDummy, targetApp: devTarget, currentPID: 999_999)
            throw Failure("Expected cannotUpdateDevBuild")
        } catch let error as SelfUpdateError {
            expect(error == .cannotUpdateDevBuild)
        }

        let lockedDir = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path) }
        do {
            try service.scheduleInstall(
                stagedApp: stagedDummy,
                targetApp: lockedDir.appendingPathComponent("MacZestKit.app"),
                currentPID: 999_999
            )
            throw Failure("Expected targetNotWritable")
        } catch let error as SelfUpdateError {
            if case .targetNotWritable = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // Test successful swap using makeInstallScript
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let targetApp = try createAppBundle(
            in: appsDir,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.1.0"
        )
        try Data("old-marker".utf8).write(to: targetApp.appendingPathComponent("Contents/marker.txt"))

        let stagingRoot = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let stagedApp = try createAppBundle(
            in: stagingRoot,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.2.0"
        )
        try Data("new-marker".utf8).write(to: stagedApp.appendingPathComponent("Contents/marker.txt"))
        let backupApp = stagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)

        let installScript = SelfUpdateService.makeInstallScript()
        expect(installScript.contains("trap '' HUP"))
        expect(installScript.contains("[ ! -L \"$STAGED_APP\" ]"))
        expect(installScript.contains("[ ! -L \"$TARGET_APP\" ]"))

        let missingStaged = stagingRoot.appendingPathComponent("Missing.app", isDirectory: true)
        let missingStatus = try runInstallScript(
            script: installScript,
            arguments: [missingStaged.path, targetApp.path, "999999", backupApp.path, stagingRoot.path]
        )
        expect(missingStatus != 0)
        let preservedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(preservedMarker == "old-marker")

        // Symlinked staged app must be rejected
        let symlinkStaged = stagingRoot.appendingPathComponent("Symlink.app", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkStaged, withDestinationURL: stagedApp)
        let symlinkStatus = try runInstallScript(
            script: installScript,
            arguments: [symlinkStaged.path, targetApp.path, "999999", backupApp.path, stagingRoot.path]
        )
        expect(symlinkStatus != 0)
        let preservedAfterSymlink = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(preservedAfterSymlink == "old-marker")

        let status = try runInstallScript(
            script: installScript,
            arguments: [stagedApp.path, targetApp.path, "999999", backupApp.path, stagingRoot.path]
        )
        expect(status == 0)
        let updatedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(updatedMarker == "new-marker")
        expect(!FileManager.default.fileExists(atPath: stagingRoot.path))

        // Test waiting for a live process PID before swapping
        let liveStagingRoot = root.appendingPathComponent("live-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: liveStagingRoot, withIntermediateDirectories: true)
        let liveStagedApp = try createAppBundle(
            in: liveStagingRoot,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.3.0"
        )
        try Data("live-marker".utf8).write(to: liveStagedApp.appendingPathComponent("Contents/marker.txt"))
        let liveBackupApp = liveStagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["0.3"]
        try sleeper.run()
        let sleeperPID = sleeper.processIdentifier
        let reaped = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            sleeper.waitUntilExit()
            reaped.signal()
        }

        let liveStatus = try runInstallScript(
            script: installScript,
            arguments: [liveStagedApp.path, targetApp.path, String(sleeperPID), liveBackupApp.path, liveStagingRoot.path]
        )
        reaped.wait()
        expect(liveStatus == 0)
        let liveUpdatedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(liveUpdatedMarker == "live-marker")
        expect(!FileManager.default.fileExists(atPath: liveStagingRoot.path))
    }

    private static func runInstallScript(script: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "maczestkit-updater"] + arguments
        var env = ProcessInfo.processInfo.environment
        env["MACZESTKIT_SKIP_RELAUNCH"] = "1"
        process.environment = env
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SelfUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private static func createAppBundle(
        in parentDir: URL,
        name: String,
        bundleID: String,
        version: String
    ) throws -> URL {
        let appURL = parentDir.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)

        let execURL = macOS.appendingPathComponent(name)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleExecutable": name,
            "CFBundleName": name
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }
}

private struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "SelfUpdateTests assertion failed at line \(line)")
}
