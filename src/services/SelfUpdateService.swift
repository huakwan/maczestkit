import CryptoKit
import Foundation

struct SelfUpdateService: Sendable {
    struct CodeSignIdentity: Equatable, Sendable {
        let identifier: String?
        let teamIdentifier: String?
        let authorities: [String]
        let isAdHoc: Bool
    }

    static let allowedReleasePageHosts: Set<String> = [
        "github.com",
        "www.github.com"
    ]
    static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "www.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]
    static let allowedChangelogHosts: Set<String> = [
        "raw.githubusercontent.com"
    ]

    static let current = SelfUpdateService()

    let repository: String
    let expectedBundleID: String
    let fetchData: @Sendable (URL) async throws -> (Data, URLResponse)
    let downloadFile: @Sendable (URL, @Sendable @escaping (Double?) -> Void) async throws -> URL
    let extractZip: @Sendable (URL, URL) throws -> Void
    let verifyCodeSignature: @Sendable (URL) throws -> Void
    let launchInstallerScript: @Sendable (String, [String]) throws -> Void

    init(
        repository: String = "huakwan/maczestkit",
        expectedBundleID: String = "com.huakwan.maczestkit",
        fetchData: @escaping @Sendable (URL) async throws -> (Data, URLResponse) = SelfUpdateService.defaultFetchData,
        downloadFile: @escaping @Sendable (URL, @Sendable @escaping (Double?) -> Void) async throws -> URL = SelfUpdateService.defaultDownloadFile,
        extractZip: @escaping @Sendable (URL, URL) throws -> Void = SelfUpdateService.defaultExtractZip,
        verifyCodeSignature: (@Sendable (URL) throws -> Void)? = nil,
        launchInstallerScript: @escaping @Sendable (String, [String]) throws -> Void = SelfUpdateService.defaultLaunchInstallerScript
    ) {
        self.repository = repository
        self.expectedBundleID = expectedBundleID
        self.fetchData = fetchData
        self.downloadFile = downloadFile
        self.extractZip = extractZip
        self.verifyCodeSignature = verifyCodeSignature ?? { appURL in
            try SelfUpdateService.defaultVerifyCodeSignature(
                appURL,
                currentAppURL: Bundle.main.bundleURL,
                expectedBundleID: expectedBundleID
            )
        }
        self.launchInstallerScript = launchInstallerScript
    }

    var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    func changelogURL(for tagName: String) -> URL? {
        guard !tagName.isEmpty,
              !tagName.contains("/"),
              !tagName.contains(".."),
              tagName.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let encodedTag = tagName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://raw.githubusercontent.com/\(repository)/\(encodedTag)/CHANGELOG.md"),
              Self.isTrustedGitHubURL(url, allowedHosts: Self.allowedChangelogHosts) else {
            return nil
        }
        return url
    }

    func checkForUpdates(currentVersion: String) async -> SelfUpdateCheckResult {
        do {
            let (data, response) = try await fetchData(latestReleaseAPIURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failed("GitHub Releases returned HTTP \(http.statusCode).")
            }
            let result = try Self.parseGitHubRelease(data: data, currentVersion: currentVersion)
            guard case .updateAvailable(let release) = result else {
                return result
            }
            if let changelogURL = changelogURL(for: release.tagName),
               let (changelogData, changelogResponse) = try? await fetchData(changelogURL) {
                let isOK: Bool
                if let http = changelogResponse as? HTTPURLResponse {
                    isOK = (200..<300).contains(http.statusCode)
                } else {
                    isOK = true
                }
                if isOK,
                   let markdown = String(data: changelogData, encoding: .utf8),
                   let extractedNotes = Self.extractChangelogNotes(
                       from: markdown,
                       currentVersion: currentVersion,
                       latestVersion: release.version
                   ) {
                    return .updateAvailable(release.withReleaseNotes(extractedNotes))
                }
            }
            return result
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func downloadAndStageUpdate(
        _ release: SelfUpdateRelease,
        onProgress: @Sendable @escaping (Double?) -> Void = { _ in },
        onVerifying: @Sendable @escaping () -> Void = {}
    ) async throws -> URL {
        guard Self.isTrustedGitHubURL(release.zipDownloadURL, allowedHosts: Self.allowedDownloadHosts) else {
            throw SelfUpdateError.untrustedDownloadURL(release.zipDownloadURL.absoluteString)
        }
        if let checksumURL = release.checksumURL,
           !Self.isTrustedGitHubURL(checksumURL, allowedHosts: Self.allowedDownloadHosts) {
            throw SelfUpdateError.untrustedDownloadURL(checksumURL.absoluteString)
        }

        let zipURL = try await downloadFile(release.zipDownloadURL, onProgress)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        onVerifying()

        var expectedHash = release.expectedSHA256?.lowercased()
        if expectedHash == nil, let checksumURL = release.checksumURL {
            let (data, response) = try await fetchData(checksumURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SelfUpdateError.downloadFailed("Checksum request returned HTTP \(http.statusCode).")
            }
            if let text = String(data: data, encoding: .utf8) {
                expectedHash = Self.parseSHA256(from: text, expectedFilename: release.zipDownloadURL.lastPathComponent)
            }
        }

        guard let expectedHash else {
            throw SelfUpdateError.missingChecksum
        }
        let actualHash = try Self.sha256Hex(of: zipURL)
        guard actualHash == expectedHash else {
            throw SelfUpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
        }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKitUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stagingRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        do {
            try extractZip(zipURL, stagingRoot)
            let appURL = try locateAppBundle(in: stagingRoot)
            try validateExtractedApp(at: appURL, expectedVersion: release.version)
            return appURL
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            throw error
        }
    }

    func validateExtractedApp(at appURL: URL, expectedVersion: String) throws {
        guard appURL.hasUnredirectedPath else {
            throw SelfUpdateError.invalidBundle("Application bundle path contains unexpected symbolic links.")
        }

        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard infoPlistURL.hasUnredirectedPath,
              let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw SelfUpdateError.invalidBundle("Missing or unreadable Info.plist.")
        }

        guard let bundleID = plist["CFBundleIdentifier"] as? String, bundleID == expectedBundleID else {
            let found = plist["CFBundleIdentifier"] as? String ?? "unknown"
            throw SelfUpdateError.invalidBundle("Unexpected bundle identifier '\(found)'.")
        }

        let rawVersion = plist["CFBundleShortVersionString"] as? String ?? ""
        let normalizedBundleVersion = AppVersionComparator.normalize(rawVersion)
        let normalizedExpectedVersion = AppVersionComparator.normalize(expectedVersion)
        guard !normalizedBundleVersion.isEmpty, normalizedBundleVersion == normalizedExpectedVersion else {
            throw SelfUpdateError.invalidBundle("Bundle version '\(rawVersion)' does not match release '\(expectedVersion)'.")
        }

        guard let executableName = plist["CFBundleExecutable"] as? String,
              !executableName.isEmpty,
              executableName != ".",
              executableName != "..",
              !executableName.contains("/") else {
            throw SelfUpdateError.invalidBundle("Missing CFBundleExecutable.")
        }
        let executableURL = appURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        guard executableURL.hasUnredirectedPath,
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw SelfUpdateError.invalidBundle("Missing executable '\(executableName)'.")
        }

        try verifyCodeSignature(appURL)
    }

    func scheduleInstall(stagedApp: URL, targetApp: URL, currentPID: Int32) throws {
        guard targetApp.pathExtension == "app",
              !targetApp.lastPathComponent.contains("Dev") else {
            throw SelfUpdateError.cannotUpdateDevBuild
        }

        let parentDir = targetApp.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw SelfUpdateError.targetNotWritable(parentDir.path)
        }

        guard stagedApp.hasUnredirectedPath else {
            throw SelfUpdateError.invalidBundle("Staged application path contains unexpected symbolic links.")
        }
        if targetApp.lstatExists && !targetApp.hasUnredirectedPath {
            throw SelfUpdateError.invalidBundle("Target application path contains unexpected symbolic links.")
        }

        let stagingRoot = stagedApp.deletingLastPathComponent()
        let backupApp = stagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)

        do {
            try launchInstallerScript(
                Self.makeInstallScript(),
                [stagedApp.path, targetApp.path, String(currentPID), backupApp.path, stagingRoot.path]
            )
        } catch let error as SelfUpdateError {
            throw error
        } catch {
            throw SelfUpdateError.installScriptFailed(error.localizedDescription)
        }
    }

    private func locateAppBundle(in stagingRoot: URL) throws -> URL {
        let preferred = stagingRoot.appendingPathComponent("MacZestKit.app", isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: preferred.path, isDirectory: &isDirectory),
           isDirectory.boolValue,
           preferred.hasUnredirectedPath {
            return preferred
        }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        if let app = children.first(where: { $0.pathExtension == "app" && $0.hasUnredirectedPath }) {
            return app
        }
        throw SelfUpdateError.invalidBundle("MacZestKit.app was not found inside the downloaded archive.")
    }

    // MARK: - Pure Helpers

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let body: String?
        let htmlURL: URL
        let draft: Bool
        let publishedAt: Date?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case body
            case htmlURL = "html_url"
            case draft
            case publishedAt = "published_at"
            case assets
        }
    }

    static func parseGitHubRelease(data: Data, currentVersion: String) throws -> SelfUpdateCheckResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: GitHubReleasePayload
        do {
            payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw SelfUpdateError.invalidReleaseResponse
        }

        guard !payload.draft else {
            throw SelfUpdateError.invalidReleaseResponse
        }

        let latestVersion = AppVersionComparator.normalize(payload.tagName)
        let normalizedCurrent = AppVersionComparator.normalize(currentVersion)
        guard !latestVersion.isEmpty else {
            throw SelfUpdateError.invalidReleaseResponse
        }

        guard AppVersionComparator.isNewer(latestVersion, than: normalizedCurrent) else {
            return .upToDate(currentVersion: normalizedCurrent, latestVersion: latestVersion)
        }

        let preferredZipName = "MacZestKit-\(latestVersion).zip".lowercased()
        let zipAsset = payload.assets.first(where: { $0.name.lowercased() == preferredZipName })
            ?? payload.assets.first(where: {
                let lower = $0.name.lowercased()
                return lower.hasPrefix("maczestkit") && lower.hasSuffix(".zip")
            })

        guard let zipAsset else {
            throw SelfUpdateError.noCompatibleAsset
        }

        let expectedChecksumName = "\(zipAsset.name).sha256".lowercased()
        let checksumAsset = payload.assets.first(where: { $0.name.lowercased() == expectedChecksumName })
            ?? payload.assets.first(where: { $0.name.lowercased() == "sha256sums.txt" })

        guard isTrustedGitHubURL(payload.htmlURL, allowedHosts: allowedReleasePageHosts),
              isTrustedGitHubURL(zipAsset.browserDownloadURL, allowedHosts: allowedDownloadHosts) else {
            throw SelfUpdateError.invalidReleaseResponse
        }
        if let checksumAsset,
           !isTrustedGitHubURL(checksumAsset.browserDownloadURL, allowedHosts: allowedDownloadHosts) {
            throw SelfUpdateError.invalidReleaseResponse
        }

        let release = SelfUpdateRelease(
            version: latestVersion,
            tagName: payload.tagName,
            releaseNotes: Self.sanitizeReleaseBody(payload.body),
            publishedAt: payload.publishedAt,
            htmlURL: payload.htmlURL,
            zipDownloadURL: zipAsset.browserDownloadURL,
            checksumURL: checksumAsset?.browserDownloadURL,
            expectedSHA256: nil
        )
        return .updateAvailable(release)
    }

    static func sanitizeReleaseBody(_ rawBody: String?) -> String? {
        guard var text = rawBody else { return nil }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")

        let installGuidePattern = #"<!--\s*maczestkit-install-guide-start\s*-->.*?<!--\s*maczestkit-install-guide-end\s*-->"#
        if let regex = try? NSRegularExpression(pattern: installGuidePattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }

        let commentPattern = #"<!--.*?-->"#
        if let regex = try? NSRegularExpression(pattern: commentPattern, options: [.dotMatchesLineSeparators]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }

        let fullChangelogPattern = #"^[ \t]*(?:\*\*Full Changelog\*\*|Full Changelog):.*$"#
        if let regex = try? NSRegularExpression(pattern: fullChangelogPattern, options: [.caseInsensitive, .anchorsMatchLines]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }

        let collapsedLines = collapseBlankLines(in: text)
        return collapsedLines.isEmpty ? nil : collapsedLines
    }

    static func extractChangelogNotes(
        from markdown: String,
        currentVersion: String,
        latestVersion: String
    ) -> String? {
        let normalizedCurrent = AppVersionComparator.normalize(currentVersion)
        let normalizedLatest = AppVersionComparator.normalize(latestVersion)
        let normalizedMarkdown = markdown.replacingOccurrences(of: "\r\n", with: "\n")

        struct ChangelogSection {
            let version: String
            let date: String?
            let body: String
        }

        let headingRegex = try? NSRegularExpression(
            pattern: #"^##\s+\[?v?([0-9]+(?:\.[0-9]+)+)\]?(?:\([^)]*\))?(?:\s*\((\d{4}-\d{2}-\d{2})\))?\s*$"#
        )
        let commitLinkRegex = try? NSRegularExpression(
            pattern: #"\s*\(\[[0-9a-fA-F]{6,40}\]\(https?://[^)]+\)\)\s*$"#
        )

        var rawSections: [(version: String, date: String?, lines: [String])] = []
        var activeSection: (version: String, date: String?, lines: [String])?

        for line in normalizedMarkdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                if let current = activeSection {
                    rawSections.append(current)
                    activeSection = nil
                }
                if let regex = headingRegex,
                   let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                   let versionRange = Range(match.range(at: 1), in: trimmed) {
                    let version = AppVersionComparator.normalize(String(trimmed[versionRange]))
                    let date: String?
                    if let dateRange = Range(match.range(at: 2), in: trimmed) {
                        date = String(trimmed[dateRange])
                    } else {
                        date = nil
                    }
                    if !version.isEmpty {
                        activeSection = (version: version, date: date, lines: [])
                    }
                }
                continue
            }
            if var current = activeSection {
                current.lines.append(line)
                activeSection = current
            }
        }
        if let current = activeSection {
            rawSections.append(current)
        }

        func cleanSectionBody(_ lines: [String]) -> String {
            var cleaned: [String] = []
            var pendingHeading: String?

            for rawLine in lines {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    if !cleaned.isEmpty, cleaned.last != "" {
                        cleaned.append("")
                    }
                    continue
                }
                if trimmed.hasPrefix("### ") || trimmed.hasPrefix("#### ") {
                    pendingHeading = trimmed
                    continue
                }

                var processed = trimmed
                if (processed.hasPrefix("* ") || processed.hasPrefix("- ")),
                   let regex = commitLinkRegex {
                    processed = regex.stringByReplacingMatches(
                        in: processed,
                        range: NSRange(processed.startIndex..., in: processed),
                        withTemplate: ""
                    ).trimmingCharacters(in: .whitespaces)
                }

                if let heading = pendingHeading {
                    if !cleaned.isEmpty, cleaned.last != "" {
                        cleaned.append("")
                    }
                    cleaned.append(heading)
                    cleaned.append("")
                    pendingHeading = nil
                }
                cleaned.append(processed)
            }

            return collapseBlankLines(in: cleaned.joined(separator: "\n"))
        }

        let sections: [ChangelogSection] = rawSections.compactMap { raw in
            let body = cleanSectionBody(raw.lines)
            guard !body.isEmpty else { return nil }
            return ChangelogSection(version: raw.version, date: raw.date, body: body)
        }

        var selected = sections.filter { section in
            AppVersionComparator.isNewer(section.version, than: normalizedCurrent)
                && !AppVersionComparator.isNewer(section.version, than: normalizedLatest)
        }
        if selected.isEmpty {
            selected = sections.filter { $0.version == normalizedLatest }
        }
        guard !selected.isEmpty else { return nil }

        if selected.count == 1 {
            return selected[0].body
        }

        return selected.map { section in
            let title = section.date.map { "## v\(section.version) (\($0))" } ?? "## v\(section.version)"
            return "\(title)\n\n\(section.body)"
        }.joined(separator: "\n\n")
    }

    static func parseReleaseNoteBlocks(_ notes: String) -> [SelfUpdateNoteBlock] {
        let normalized = notes.replacingOccurrences(of: "\r\n", with: "\n")
        let markdownLinkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#)
        var blocks: [SelfUpdateNoteBlock] = []

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("## ") {
                var heading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if let regex = markdownLinkRegex {
                    heading = regex.stringByReplacingMatches(
                        in: heading,
                        range: NSRange(heading.startIndex..., in: heading),
                        withTemplate: "$1"
                    )
                }
                if !heading.isEmpty {
                    blocks.append(.versionHeading(heading))
                }
            } else if line.hasPrefix("#### ") {
                let heading = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    blocks.append(.sectionHeading(heading))
                }
            } else if line.hasPrefix("### ") {
                let heading = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    blocks.append(.sectionHeading(heading))
                }
            } else if line.hasPrefix("* ") || line.hasPrefix("- ") {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty {
                    blocks.append(.bullet(item))
                }
            } else {
                blocks.append(.paragraph(line))
            }
        }
        return blocks
    }

    private static func collapseBlankLines(in text: String) -> String {
        var result: [String] = []
        var sawBlank = false
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !result.isEmpty && !sawBlank {
                    result.append("")
                }
                sawBlank = true
            } else {
                result.append(line)
                sawBlank = false
            }
        }
        while result.last == "" {
            result.removeLast()
        }
        return result.joined(separator: "\n")
    }

    static func parseSHA256(from text: String, expectedFilename: String) -> String? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let hash = tokens.first, isValidSHA256Hex(hash) else { continue }
            if tokens.count == 1 {
                if lines.count == 1 {
                    return hash.lowercased()
                }
                continue
            }
            let fileToken = tokens.dropFirst().joined(separator: " ")
            let normalizedFile = URL(fileURLWithPath: fileToken.replacingOccurrences(of: "*", with: "")).lastPathComponent
            if normalizedFile.caseInsensitiveCompare(expectedFilename) == .orderedSame {
                return hash.lowercased()
            }
        }
        return nil
    }

    private static func isValidSHA256Hex(_ candidate: String) -> Bool {
        guard candidate.count == 64 else { return false }
        return candidate.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "f")
                || (scalar >= "A" && scalar <= "F")
        }
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isTrustedGitHubURL(_ url: URL, allowedHosts: Set<String>) -> Bool {
        guard url.isSafeHTTPSURL, let host = url.host?.lowercased() else {
            return false
        }
        return allowedHosts.contains(host)
    }

    static func parseCodeSignMetadata(_ output: String) -> CodeSignIdentity {
        var identifier: String?
        var teamIdentifier: String?
        var authorities: [String] = []
        var isAdHoc = false

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Identifier=") {
                let value = String(line.dropFirst("Identifier=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { identifier = value }
            } else if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value.lowercased() != "not set" {
                    teamIdentifier = value
                }
            } else if line.hasPrefix("Authority=") {
                let value = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { authorities.append(value) }
            } else if line.hasPrefix("Signature=") {
                let value = String(line.dropFirst("Signature=".count)).trimmingCharacters(in: .whitespaces)
                if value.lowercased() == "adhoc" {
                    isAdHoc = true
                }
            }
        }

        return CodeSignIdentity(
            identifier: identifier,
            teamIdentifier: teamIdentifier,
            authorities: authorities,
            isAdHoc: isAdHoc
        )
    }

    static func validateSigningIdentity(
        staged: CodeSignIdentity,
        current: CodeSignIdentity?,
        expectedBundleID: String
    ) throws {
        if let stagedID = staged.identifier, stagedID != expectedBundleID {
            throw SelfUpdateError.invalidBundle("Unexpected signing identifier '\(stagedID)'.")
        }

        guard let current else { return }

        if let currentTeam = current.teamIdentifier {
            guard !staged.isAdHoc, staged.teamIdentifier == currentTeam else {
                throw SelfUpdateError.invalidBundle("Code signing team identifier does not match the installed application.")
            }
        } else if let currentAuthority = current.authorities.first {
            guard !staged.isAdHoc, staged.authorities.first == currentAuthority else {
                throw SelfUpdateError.invalidBundle("Code signing authority does not match the installed application.")
            }
        }
    }

    static func makeInstallScript() -> String {
        """
        set -eu
        trap '' HUP

        STAGED_APP="$1"
        TARGET_APP="$2"
        PID="$3"
        BACKUP_APP="$4"
        STAGING_ROOT="$5"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 30 ]; then
                exit 1
            fi
            sleep 0.5
        done

        [ ! -L "$STAGED_APP" ] && [ -d "$STAGED_APP" ] || exit 1
        [ ! -L "$TARGET_APP" ] || exit 1

        rm -rf "$BACKUP_APP"
        if [ -e "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if ! mv "$STAGED_APP" "$TARGET_APP"; then
            if [ -e "$BACKUP_APP" ] && [ ! -e "$TARGET_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP" || true
            fi
            exit 1
        fi

        rm -rf "$BACKUP_APP" "$STAGING_ROOT"
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP" >/dev/null 2>&1 || true

        if [ "${MACZESTKIT_SKIP_RELAUNCH:-0}" != "1" ]; then
            open "$TARGET_APP"
        fi
        """
    }

    // MARK: - Default System Implementations

    @Sendable
    private static func defaultFetchData(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if url.host?.lowercased() == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        request.setValue("MacZestKit-Updater", forHTTPHeaderField: "User-Agent")
        return try await URLSession.shared.data(for: request)
    }

    @Sendable
    private static func defaultDownloadFile(
        _ url: URL,
        onProgress: @Sendable @escaping (Double?) -> Void
    ) async throws -> URL {
        let delegate = DownloadSessionDelegate(onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            delegate.setContinuation(continuation)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            request.setValue("MacZestKit-Updater", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    @Sendable
    private static func defaultExtractZip(_ zipURL: URL, to destinationDir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, destinationDir.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SelfUpdateError.extractionFailed(message?.isEmpty == false ? message! : "ditto exited with status \(process.terminationStatus).")
        }
    }

    @Sendable
    private static func defaultVerifyCodeSignature(
        _ appURL: URL,
        currentAppURL: URL? = Bundle.main.bundleURL,
        expectedBundleID: String = "com.huakwan.maczestkit"
    ) throws {
        let verifyProcess = Process()
        verifyProcess.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verifyProcess.arguments = ["--verify", "--deep", "--strict", appURL.path]
        let verifyErrorPipe = Pipe()
        verifyProcess.standardError = verifyErrorPipe
        try verifyProcess.run()
        verifyProcess.waitUntilExit()
        guard verifyProcess.terminationStatus == 0 else {
            let errorData = verifyErrorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SelfUpdateError.invalidBundle(message?.isEmpty == false ? message! : "Code signature verification failed.")
        }

        let stagedOutput = try readCodeSignDetails(for: appURL)
        let stagedIdentity = parseCodeSignMetadata(stagedOutput)

        var currentIdentity: CodeSignIdentity?
        if let currentAppURL, currentAppURL.pathExtension == "app" {
            let currentOutput = try? readCodeSignDetails(for: currentAppURL)
            currentIdentity = currentOutput.map(parseCodeSignMetadata)
        }

        try validateSigningIdentity(
            staged: stagedIdentity,
            current: currentIdentity,
            expectedBundleID: expectedBundleID
        )
    }

    private static func readCodeSignDetails(for appURL: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", "--verbose=4", appURL.path]
        let outputPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = outputPipe
        try process.run()
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SelfUpdateError.invalidBundle("Unable to inspect code signing identity.")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @Sendable
    private static func defaultLaunchInstallerScript(_ script: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "maczestkit-updater"] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: @Sendable (Double?) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var downloadedURL: URL?

    init(onProgress: @escaping @Sendable (Double?) -> Void) {
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<URL, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let redirectURL = request.url, redirectURL.isSafeHTTPSURL {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let fraction = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.lock()
            downloadedURL = destination
            lock.unlock()
        } catch {
            complete(with: .failure(SelfUpdateError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            cleanupDownloadedFile()
            complete(with: .failure(SelfUpdateError.downloadFailed(error.localizedDescription)))
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            cleanupDownloadedFile()
            complete(with: .failure(SelfUpdateError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        lock.lock()
        let fileURL = downloadedURL
        lock.unlock()
        if let fileURL {
            complete(with: .success(fileURL))
        } else {
            complete(with: .failure(SelfUpdateError.downloadFailed("No file was received.")))
        }
    }

    private func cleanupDownloadedFile() {
        lock.lock()
        let url = downloadedURL
        downloadedURL = nil
        lock.unlock()
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func complete(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
