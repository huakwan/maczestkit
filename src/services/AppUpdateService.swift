import Darwin
import Foundation

struct AppUpdateService: Sendable {
    typealias DataFetcher = @Sendable (_ url: URL) async throws -> Data
    typealias RedirectResolver = @Sendable (_ url: URL) async throws -> URL?
    typealias InstalledCaskTokensProvider = @Sendable () -> Set<String>
    typealias HomebrewAvailableProvider = @Sendable () -> Bool
    typealias CustomGitHubReposProvider = @Sendable () -> [String: GitHubRepo]

    static let current = AppUpdateService()
    static let defaultCaskAPIURL = URL(string: "https://formulae.brew.sh/api/cask.json")!
    static let customGitHubReposDefaultsKey = "MacZestKit.AppUpdate.GitHubRepos"

    private let fetcher: DataFetcher
    private let redirectResolver: RedirectResolver
    private let installedCaskTokensProvider: InstalledCaskTokensProvider
    private let isHomebrewAvailableProvider: HomebrewAvailableProvider
    private let customGitHubReposProvider: CustomGitHubReposProvider
    private let caskAPIURL: URL

    init(
        fetcher: @escaping DataFetcher = { try await AppUpdateService.liveFetch(url: $0) },
        redirectResolver: @escaping RedirectResolver = { try await AppUpdateService.liveResolveRedirect(url: $0) },
        installedCaskTokensProvider: @escaping InstalledCaskTokensProvider = { AppUpdateService.liveInstalledCaskTokens() },
        isHomebrewAvailableProvider: @escaping HomebrewAvailableProvider = { HomebrewService.current.detectExecutablePath() != nil },
        customGitHubReposProvider: @escaping CustomGitHubReposProvider = { AppUpdateService.loadCustomGitHubRepos() },
        caskAPIURL: URL = AppUpdateService.defaultCaskAPIURL
    ) {
        self.fetcher = fetcher
        self.redirectResolver = redirectResolver
        self.installedCaskTokensProvider = installedCaskTokensProvider
        self.isHomebrewAvailableProvider = isHomebrewAvailableProvider
        self.customGitHubReposProvider = customGitHubReposProvider
        self.caskAPIURL = caskAPIURL
    }

    struct CaskCatalogEntry: Equatable, Sendable {
        let token: String
        let version: String
        let homepage: URL?
        let downloadURL: URL?
        let appBundleNames: [String]
        let referencedBundleIDs: Set<String>
        let hasPkgArtifact: Bool
    }

    struct SparkleRelease: Equatable, Sendable {
        let version: String
        let buildVersion: String?
        let downloadURL: URL?
        let releaseNotes: String?

        init(
            version: String,
            buildVersion: String? = nil,
            downloadURL: URL?,
            releaseNotes: String?
        ) {
            self.version = version
            self.buildVersion = buildVersion
            self.downloadURL = downloadURL
            self.releaseNotes = releaseNotes
        }
    }

    struct GitHubRelease: Equatable, Sendable {
        let version: String
        let releaseURL: URL
        let releaseNotes: String?
    }

    struct BundleUpdateMetadata: Equatable, Sendable {
        let isAppStore: Bool
        let sparkleFeedURL: URL?
        let bundleVersion: String?
        let detectedGitHubRepo: GitHubRepo?
    }

    static func loadCustomGitHubRepos(defaults: UserDefaults = .standard) -> [String: GitHubRepo] {
        guard let rawDict = defaults.dictionary(forKey: customGitHubReposDefaultsKey) as? [String: String] else {
            return [:]
        }
        var result: [String: GitHubRepo] = [:]
        for (rawKey, rawValue) in rawDict {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, let repo = GitHubRepo.parse(rawValue) else { continue }
            result[key] = repo
        }
        return result
    }

    static func saveCustomGitHubRepo(
        _ repo: GitHubRepo?,
        forBundleID bundleID: String,
        defaults: UserDefaults = .standard
    ) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }

        var stored: [String: String] = [:]
        if let existing = defaults.dictionary(forKey: customGitHubReposDefaultsKey) as? [String: String] {
            for (existingKey, existingValue) in existing {
                let normalizedKey = existingKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !normalizedKey.isEmpty {
                    stored[normalizedKey] = existingValue
                }
            }
        }

        if let repo {
            stored[key] = repo.slug
        } else {
            stored.removeValue(forKey: key)
        }

        if stored.isEmpty {
            defaults.removeObject(forKey: customGitHubReposDefaultsKey)
        } else {
            defaults.set(stored, forKey: customGitHubReposDefaultsKey)
        }
    }

    func checkUpdates(for apps: [InstalledApplication]) async -> AppUpdateSummary {
        guard !apps.isEmpty else {
            return AppUpdateSummary(checkedAt: Date(), results: [])
        }

        async let caskCatalogResult = fetchCaskCatalog()
        async let installedTokensTask = Task.detached(priority: .userInitiated) { [installedCaskTokensProvider] in
            installedCaskTokensProvider()
        }.value

        let customGitHubRepos = customGitHubReposProvider()
        let (caskEntries, caskCatalogLoadFailed) = await caskCatalogResult
        let installedCaskTokens = await installedTokensTask
        let isHomebrewAvailable = isHomebrewAvailableProvider()

        let results = await withTaskGroup(of: AppUpdateResult.self, returning: [AppUpdateResult].self) { group in
            for app in apps {
                group.addTask {
                    await checkUpdate(
                        for: app,
                        caskEntries: caskEntries,
                        caskCatalogLoadFailed: caskCatalogLoadFailed,
                        installedCaskTokens: installedCaskTokens,
                        isHomebrewAvailable: isHomebrewAvailable,
                        customGitHubRepos: customGitHubRepos
                    )
                }
            }

            var collected: [AppUpdateResult] = []
            collected.reserveCapacity(apps.count)
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        return AppUpdateSummary(checkedAt: Date(), results: results)
    }

    func checkUpdate(for app: InstalledApplication) async -> AppUpdateResult {
        let normalizedBundleID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let customRepos = customGitHubReposProvider()
        if !normalizedBundleID.isEmpty, customRepos[normalizedBundleID] != nil {
            return await checkUpdate(
                for: app,
                caskEntries: [],
                caskCatalogLoadFailed: false,
                installedCaskTokens: [],
                isHomebrewAvailable: false,
                customGitHubRepos: customRepos
            )
        }

        let summary = await checkUpdates(for: [app])
        return summary.results.first ?? AppUpdateResult(
            appURL: app.url,
            appName: app.name,
            bundleID: app.bundleID,
            currentVersion: app.version,
            status: .unableToCheck(reason: "Unable to check update")
        )
    }

    private func fetchCaskCatalog() async -> (entries: [CaskCatalogEntry], failed: Bool) {
        do {
            let data = try await fetcher(caskAPIURL)
            let entries = try Self.parseCaskCatalog(data)
            return (entries, false)
        } catch {
            return ([], true)
        }
    }

    private func checkUpdate(
        for app: InstalledApplication,
        caskEntries: [CaskCatalogEntry],
        caskCatalogLoadFailed: Bool,
        installedCaskTokens: Set<String>,
        isHomebrewAvailable: Bool,
        customGitHubRepos: [String: GitHubRepo]
    ) async -> AppUpdateResult {
        let currentVersion = app.version.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentVersion.isEmpty {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .unableToCheck(reason: "No version metadata in app bundle")
            )
        }

        let normalizedBundleID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedBundleID.hasPrefix("com.apple.") && normalizedBundleID != "com.apple.iconcomposer" {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .unableToCheck(reason: "Managed by macOS Software Update")
            )
        }

        let matchedCask = Self.matchCask(for: app, in: caskEntries)
        let isInstalledViaBrew = matchedCask.map { installedCaskTokens.contains($0.token) } ?? false

        if let manualRepo = customGitHubRepos[normalizedBundleID] {
            return await checkGitHubReleaseResult(
                for: app,
                currentVersion: currentVersion,
                repo: manualRepo,
                isManual: true,
                matchedCask: matchedCask,
                isInstalledViaBrew: isInstalledViaBrew,
                isHomebrewAvailable: isHomebrewAvailable
            )
        }

        let metadata = Self.readBundleMetadata(at: app.url)

        if metadata.isAppStore {
            if let lookup = await fetchITunesLookup(bundleID: app.bundleID) {
                if AppVersionComparator.isNewer(lookup.version, than: currentVersion) {
                    return AppUpdateResult(
                        appURL: app.url,
                        appName: app.name,
                        bundleID: app.bundleID,
                        currentVersion: app.version,
                        status: .updateAvailable(
                            latestVersion: lookup.version,
                            source: .appStore,
                            actionURL: lookup.storeURL,
                            releaseNotes: nil,
                            caskToken: nil,
                            installedViaHomebrew: false,
                            canUpdateViaHomebrew: false
                        )
                    )
                }
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .upToDate(
                        latestVersion: lookup.version,
                        source: .appStore,
                        caskToken: nil,
                        installedViaHomebrew: false
                    )
                )
            }

            if metadata.sparkleFeedURL == nil && matchedCask == nil && metadata.detectedGitHubRepo == nil {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .unableToCheck(reason: "App Store lookup unavailable")
                )
            }
        }

        if isInstalledViaBrew,
           let cask = matchedCask,
           !AppVersionComparator.isRollingVersion(cask.version) {
            return Self.makeHomebrewCaskResult(
                for: app,
                currentVersion: currentVersion,
                cask: cask,
                isInstalledViaBrew: isInstalledViaBrew,
                isHomebrewAvailable: isHomebrewAvailable
            )
        }

        if let feedURL = metadata.sparkleFeedURL,
           let data = try? await fetcher(feedURL),
           let release = Self.parseSparkleAppcast(data) {
            if Self.isNewerSparkleRelease(
                release,
                thanCurrentVersion: currentVersion,
                currentBuildVersion: metadata.bundleVersion
            ) {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .updateAvailable(
                        latestVersion: release.version,
                        source: .sparkle,
                        actionURL: release.downloadURL ?? matchedCask?.homepage ?? matchedCask?.downloadURL,
                        releaseNotes: release.releaseNotes,
                        caskToken: matchedCask?.token,
                        installedViaHomebrew: isInstalledViaBrew,
                        canUpdateViaHomebrew: Self.canUpdateViaHomebrew(
                            appURL: app.url,
                            cask: matchedCask,
                            isHomebrewAvailable: isHomebrewAvailable,
                            currentVersion: currentVersion,
                            targetVersion: release.version
                        )
                    )
                )
            }
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .upToDate(
                    latestVersion: release.version,
                    source: .sparkle,
                    caskToken: matchedCask?.token,
                    installedViaHomebrew: isInstalledViaBrew
                )
            )
        }

        if let cask = matchedCask {
            if AppVersionComparator.isRollingVersion(cask.version) {
                if metadata.detectedGitHubRepo == nil {
                    return AppUpdateResult(
                        appURL: app.url,
                        appName: app.name,
                        bundleID: app.bundleID,
                        currentVersion: app.version,
                        status: .unableToCheck(reason: "Homebrew Cask tracks rolling 'latest' version")
                    )
                }
            } else {
                return Self.makeHomebrewCaskResult(
                    for: app,
                    currentVersion: currentVersion,
                    cask: cask,
                    isInstalledViaBrew: isInstalledViaBrew,
                    isHomebrewAvailable: isHomebrewAvailable
                )
            }
        }

        if let detectedRepo = metadata.detectedGitHubRepo {
            return await checkGitHubReleaseResult(
                for: app,
                currentVersion: currentVersion,
                repo: detectedRepo,
                isManual: false,
                matchedCask: matchedCask,
                isInstalledViaBrew: isInstalledViaBrew,
                isHomebrewAvailable: isHomebrewAvailable
            )
        }

        let reason = caskCatalogLoadFailed
            ? "No App Store, Sparkle, or GitHub match; Homebrew catalog unavailable"
            : "No App Store, Sparkle feed, Homebrew Cask, or GitHub repo match"
        return AppUpdateResult(
            appURL: app.url,
            appName: app.name,
            bundleID: app.bundleID,
            currentVersion: app.version,
            status: .unableToCheck(reason: reason)
        )
    }

    private func checkGitHubReleaseResult(
        for app: InstalledApplication,
        currentVersion: String,
        repo: GitHubRepo,
        isManual: Bool,
        matchedCask: CaskCatalogEntry?,
        isInstalledViaBrew: Bool,
        isHomebrewAvailable: Bool
    ) async -> AppUpdateResult {
        guard let release = await fetchGitHubRelease(for: repo) else {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .unableToCheck(reason: "Could not fetch GitHub releases for \(repo.slug)"),
                githubRepo: repo,
                isManualGitHubRepo: isManual
            )
        }

        if AppVersionComparator.isNewer(release.version, than: currentVersion) {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .updateAvailable(
                    latestVersion: release.version,
                    source: .githubRelease,
                    actionURL: release.releaseURL,
                    releaseNotes: release.releaseNotes,
                    caskToken: matchedCask?.token,
                    installedViaHomebrew: isInstalledViaBrew,
                    canUpdateViaHomebrew: Self.canUpdateViaHomebrew(
                        appURL: app.url,
                        cask: matchedCask,
                        isHomebrewAvailable: isHomebrewAvailable,
                        currentVersion: currentVersion,
                        targetVersion: release.version
                    )
                ),
                githubRepo: repo,
                isManualGitHubRepo: isManual
            )
        }

        return AppUpdateResult(
            appURL: app.url,
            appName: app.name,
            bundleID: app.bundleID,
            currentVersion: app.version,
            status: .upToDate(
                latestVersion: release.version,
                source: .githubRelease,
                caskToken: matchedCask?.token,
                installedViaHomebrew: isInstalledViaBrew
            ),
            githubRepo: repo,
            isManualGitHubRepo: isManual
        )
    }

    private func fetchGitHubRelease(for repo: GitHubRepo) async -> GitHubRelease? {
        if let resolvedURL = try? await redirectResolver(repo.latestReleaseURL),
           let tag = Self.extractTag(fromReleaseURL: resolvedURL) {
            let version = Self.extractVersion(fromGitHubTag: tag)
            if !version.isEmpty, !AppVersionComparator.isRollingVersion(version) {
                return GitHubRelease(version: version, releaseURL: resolvedURL, releaseNotes: nil)
            }
        }

        if let data = try? await fetcher(repo.releasesAtomURL),
           let atomRelease = Self.parseGitHubReleasesAtom(data) {
            return atomRelease
        }

        return nil
    }

    private func fetchITunesLookup(bundleID: String) async -> (version: String, storeURL: URL?)? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [URLQueryItem(name: "bundleId", value: bundleID)]
        guard let url = components?.url, let data = try? await fetcher(url) else {
            return nil
        }
        return Self.parseITunesLookup(data)
    }

    // MARK: - Bundle Metadata

    static func readBundleMetadata(at appURL: URL) -> BundleUpdateMetadata {
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let receiptURL = contentsURL.appendingPathComponent("_MASReceipt/receipt", isDirectory: false)
        let isAppStore = FileManager.default.fileExists(atPath: receiptURL.path)

        let infoPlistURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        var sparkleFeedURL: URL?
        var bundleVersion: String?
        if let data = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            if let rawFeed = plist["SUFeedURL"] as? String {
                let trimmed = rawFeed.trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = URL(string: trimmed),
                   let scheme = parsed.scheme?.lowercased(),
                   scheme == "https" || scheme == "http" {
                    sparkleFeedURL = parsed
                }
            }
            if let rawBuild = plist["CFBundleVersion"] as? String {
                let trimmedBuild = rawBuild.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedBuild.isEmpty {
                    bundleVersion = trimmedBuild
                }
            }
        }

        var detectedGitHubRepo: GitHubRepo?
        let appUpdateYAMLURL = contentsURL.appendingPathComponent("Resources/app-update.yml", isDirectory: false)
        if let yamlText = try? String(contentsOf: appUpdateYAMLURL, encoding: .utf8) {
            detectedGitHubRepo = parseElectronAppUpdateYAML(yamlText)
        }
        if detectedGitHubRepo == nil,
           let whereFromsData = readWhereFromsXattr(at: appURL) {
            detectedGitHubRepo = parseWhereFromsGitHubRepo(plistData: whereFromsData)
        }

        return BundleUpdateMetadata(
            isAppStore: isAppStore,
            sparkleFeedURL: sparkleFeedURL,
            bundleVersion: bundleVersion,
            detectedGitHubRepo: detectedGitHubRepo
        )
    }

    private static func readWhereFromsXattr(at url: URL) -> Data? {
        let attrName = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(url.path, attrName, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: size)
        let readSize = getxattr(url.path, attrName, &buffer, size, 0, XATTR_NOFOLLOW)
        guard readSize > 0 else { return nil }
        return Data(buffer.prefix(readSize))
    }

    // MARK: - Parsers & Matchers

    static func parseITunesLookup(_ data: Data) -> (version: String, storeURL: URL?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let rawVersion = first["version"] as? String else {
            return nil
        }
        let version = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return nil }

        var storeURL: URL?
        if let trackID = first["trackId"] as? NSNumber {
            storeURL = URL(string: "macappstore://itunes.apple.com/app/id\(trackID.int64Value)")
        } else if let viewString = first["trackViewUrl"] as? String {
            storeURL = URL(string: viewString)
        }
        return (version, storeURL)
    }

    static func parseCaskCatalog(_ data: Data) throws -> [CaskCatalogEntry] {
        guard let rawItems = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var entries: [CaskCatalogEntry] = []
        entries.reserveCapacity(rawItems.count)

        for item in rawItems {
            guard let token = item["token"] as? String, !token.isEmpty else { continue }
            let version = (item["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let homepage = (item["homepage"] as? String).flatMap(URL.init(string:))
            let downloadURL = (item["url"] as? String).flatMap(URL.init(string:))

            var appNames: [String] = []
            var bundleIDs: Set<String> = []
            var hasPkgArtifact = false

            if let artifacts = item["artifacts"] as? [Any] {
                for artifact in artifacts {
                    guard let dict = artifact as? [String: Any] else { continue }
                    if let pkgItems = dict["pkg"] as? [Any], !pkgItems.isEmpty {
                        hasPkgArtifact = true
                    } else if let pkgStr = dict["pkg"] as? String, !pkgStr.isEmpty {
                        hasPkgArtifact = true
                    }
                    if let apps = dict["app"] as? [Any] {
                        for appItem in apps {
                            if let str = appItem as? String {
                                let base = URL(fileURLWithPath: str).lastPathComponent.lowercased()
                                if !base.isEmpty { appNames.append(base) }
                            } else if let pair = appItem as? [Any], !pair.isEmpty {
                                var targetPath = pair[0] as? String
                                if pair.count > 1,
                                   let opts = pair[1] as? [String: Any],
                                   let renamed = opts["target"] as? String {
                                    targetPath = renamed
                                }
                                if let targetPath {
                                    let base = URL(fileURLWithPath: targetPath).lastPathComponent.lowercased()
                                    if !base.isEmpty { appNames.append(base) }
                                }
                            }
                        }
                    }

                    if let uninstallEntries = dict["uninstall"] as? [Any] {
                        for entry in uninstallEntries {
                            if let entryDict = entry as? [String: Any] {
                                collectQuitBundleIDs(from: entryDict["quit"], into: &bundleIDs)
                            }
                        }
                    } else if let uninstallDict = dict["uninstall"] as? [String: Any] {
                        collectQuitBundleIDs(from: uninstallDict["quit"], into: &bundleIDs)
                    }

                    if let zapEntries = dict["zap"] as? [Any] {
                        for entry in zapEntries {
                            if let entryDict = entry as? [String: Any] {
                                collectTrashBundleIDs(from: entryDict["trash"], into: &bundleIDs)
                            }
                        }
                    } else if let zapDict = dict["zap"] as? [String: Any] {
                        collectTrashBundleIDs(from: zapDict["trash"], into: &bundleIDs)
                    }
                }
            }

            guard !appNames.isEmpty else { continue }
            entries.append(
                CaskCatalogEntry(
                    token: token,
                    version: version,
                    homepage: homepage,
                    downloadURL: downloadURL,
                    appBundleNames: Array(Set(appNames)),
                    referencedBundleIDs: bundleIDs,
                    hasPkgArtifact: hasPkgArtifact
                )
            )
        }

        return entries
    }

    private static func makeHomebrewCaskResult(
        for app: InstalledApplication,
        currentVersion: String,
        cask: CaskCatalogEntry,
        isInstalledViaBrew: Bool,
        isHomebrewAvailable: Bool
    ) -> AppUpdateResult {
        let displayLatest = AppVersionComparator.normalize(cask.version)
        let latestVersion = displayLatest.isEmpty ? cask.version : displayLatest
        if AppVersionComparator.isNewer(cask.version, than: currentVersion) {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .updateAvailable(
                    latestVersion: latestVersion,
                    source: .homebrewCask,
                    actionURL: cask.homepage ?? cask.downloadURL,
                    releaseNotes: nil,
                    caskToken: cask.token,
                    installedViaHomebrew: isInstalledViaBrew,
                    canUpdateViaHomebrew: canUpdateViaHomebrew(
                        appURL: app.url,
                        cask: cask,
                        isHomebrewAvailable: isHomebrewAvailable,
                        currentVersion: currentVersion,
                        targetVersion: latestVersion
                    )
                )
            )
        }
        return AppUpdateResult(
            appURL: app.url,
            appName: app.name,
            bundleID: app.bundleID,
            currentVersion: app.version,
            status: .upToDate(
                latestVersion: latestVersion,
                source: .homebrewCask,
                caskToken: cask.token,
                installedViaHomebrew: isInstalledViaBrew
            )
        )
    }

    static func canUpdateViaHomebrew(
        appURL: URL,
        cask: CaskCatalogEntry?,
        isHomebrewAvailable: Bool,
        currentVersion: String,
        targetVersion: String
    ) -> Bool {
        guard isHomebrewAvailable,
              let cask,
              !cask.hasPkgArtifact,
              appURL.deletingLastPathComponent().standardizedFileURL.path == "/Applications",
              !AppVersionComparator.isRollingVersion(cask.version),
              AppVersionComparator.isNewer(cask.version, than: currentVersion),
              !AppVersionComparator.isNewer(targetVersion, than: cask.version) else {
            return false
        }
        return true
    }

    static func matchCask(for app: InstalledApplication, in entries: [CaskCatalogEntry]) -> CaskCatalogEntry? {
        let normalizedBundleID = app.bundleID.lowercased()
        if normalizedBundleID.hasPrefix("com.apple.") && normalizedBundleID != "com.apple.iconcomposer" {
            return nil
        }

        let targetAppName = app.url.lastPathComponent.lowercased()
        let candidates = entries.filter { entry in
            guard entry.appBundleNames.contains(targetAppName) else { return false }
            if !entry.referencedBundleIDs.isEmpty && !entry.referencedBundleIDs.contains(normalizedBundleID) {
                return false
            }
            return true
        }

        guard !candidates.isEmpty else { return nil }

        return candidates.min { lhs, rhs in
            let lhsMatchesID = lhs.referencedBundleIDs.contains(normalizedBundleID)
            let rhsMatchesID = rhs.referencedBundleIDs.contains(normalizedBundleID)
            if lhsMatchesID != rhsMatchesID {
                return lhsMatchesID
            }

            let lhsPre = isPrereleaseCaskToken(lhs.token)
            let rhsPre = isPrereleaseCaskToken(rhs.token)
            if lhsPre != rhsPre {
                return !lhsPre
            }

            if lhs.token.count != rhs.token.count {
                return lhs.token.count < rhs.token.count
            }
            return lhs.token < rhs.token
        }
    }

    static func isNewerSparkleRelease(
        _ candidate: SparkleRelease,
        thanCurrentVersion currentVersion: String,
        currentBuildVersion: String?
    ) -> Bool {
        if AppVersionComparator.isNewer(candidate.version, than: currentVersion) {
            return true
        }
        if AppVersionComparator.isNewer(currentVersion, than: candidate.version) {
            return false
        }
        if let candidateBuild = candidate.buildVersion,
           let currentBuild = currentBuildVersion,
           !candidateBuild.isEmpty,
           !currentBuild.isEmpty {
            return AppVersionComparator.isNewer(candidateBuild, than: currentBuild)
        }
        return false
    }

    static func parseSparkleAppcast(_ data: Data) -> SparkleRelease? {
        let parser = SparkleAppcastXMLParser(data: data)
        let items = parser.parse()
        var best: SparkleRelease?
        for item in items {
            guard !item.version.isEmpty else { continue }
            if let currentBest = best {
                if isNewerSparkleRelease(
                    item,
                    thanCurrentVersion: currentBest.version,
                    currentBuildVersion: currentBest.buildVersion
                ) {
                    best = item
                }
            } else {
                best = item
            }
        }
        return best
    }

    static func parseElectronAppUpdateYAML(_ text: String) -> GitHubRepo? {
        var provider: String?
        var owner: String?
        var repo: String?

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let colonIndex = line.firstIndex(of: ":") else { continue }

            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let rawValue = String(line[line.index(after: colonIndex)...])
            let value = cleanYAMLValue(rawValue)

            switch key {
            case "provider":
                provider = value
            case "owner":
                owner = value
            case "repo":
                repo = value
            default:
                break
            }
        }

        guard provider?.lowercased() == "github",
              let owner, !owner.isEmpty,
              let repo, !repo.isEmpty else {
            return nil
        }
        return GitHubRepo.parse("\(owner)/\(repo)")
    }

    static func parseWhereFromsGitHubRepo(plistData: Data) -> GitHubRepo? {
        guard let entries = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String] else {
            return nil
        }
        for entry in entries {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed),
                  let host = url.host?.lowercased(),
                  host == "github.com" || host == "www.github.com" else {
                continue
            }
            let components = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard components.count >= 3,
                  components[2].lowercased() == "releases",
                  let repo = GitHubRepo.parse(trimmed) else {
                continue
            }
            return repo
        }
        return nil
    }

    static func extractTag(fromReleaseURL url: URL) -> String? {
        if let host = url.host?.lowercased(),
           host != "github.com" && host != "www.github.com" {
            return nil
        }
        let components = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count >= 5,
              components[2].lowercased() == "releases",
              components[3].lowercased() == "tag" else {
            return nil
        }
        let rawTag = components[4...].joined(separator: "/")
        let decoded = rawTag.removingPercentEncoding ?? rawTag
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func extractVersion(fromGitHubTag tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let direct = AppVersionComparator.normalize(trimmed)
        if let first = direct.first, first.isNumber {
            return direct
        }

        if let regex = try? NSRegularExpression(
            pattern: #"(?:^|[-_/])[vV]?(\d+(?:\.\d+)+(?:-[A-Za-z0-9.]+)?)$"#
        ) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               let captureRange = Range(match.range(at: 1), in: trimmed) {
                return AppVersionComparator.normalize(String(trimmed[captureRange]))
            }
        }

        return direct
    }

    static func parseGitHubReleasesAtom(_ data: Data) -> GitHubRelease? {
        let parser = GitHubReleasesAtomXMLParser(data: data)
        let entries = parser.parse()
        guard !entries.isEmpty else { return nil }

        let stableEntries = entries.filter { !$0.version.contains("-") }
        let pool = stableEntries.isEmpty ? entries : stableEntries

        var best: GitHubRelease?
        for entry in pool {
            if let currentBest = best {
                if AppVersionComparator.isNewer(entry.version, than: currentBest.version) {
                    best = entry
                }
            } else {
                best = entry
            }
        }
        return best
    }

    private static func cleanYAMLValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("\""), let closing = trimmed.dropFirst().firstIndex(of: "\"") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
        }
        if trimmed.hasPrefix("'"), let closing = trimmed.dropFirst().firstIndex(of: "'") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
        }
        if let commentRange = trimmed.range(of: " #") {
            return trimmed[..<commentRange.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    // MARK: - Helpers

    private static func isPrereleaseCaskToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        let markers = ["@beta", "@nightly", "@dev", "@canary", "-beta", "-nightly"]
        return markers.contains { lower.contains($0) }
    }

    private static func collectQuitBundleIDs(from raw: Any?, into result: inout Set<String>) {
        if let single = raw as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if isLikelyReverseDNS(trimmed) {
                result.insert(trimmed)
            }
        } else if let list = raw as? [Any] {
            for item in list {
                if let str = item as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if isLikelyReverseDNS(trimmed) {
                        result.insert(trimmed)
                    }
                }
            }
        }
    }

    private static func collectTrashBundleIDs(from raw: Any?, into result: inout Set<String>) {
        let paths: [String]
        if let single = raw as? String {
            paths = [single]
        } else if let list = raw as? [Any] {
            paths = list.compactMap { $0 as? String }
        } else {
            return
        }

        for path in paths {
            var component = URL(fileURLWithPath: path).lastPathComponent.lowercased()
            for suffix in [".plist", ".savedstate", ".binarycookies"] {
                if component.hasSuffix(suffix) {
                    component = String(component.dropLast(suffix.count))
                    break
                }
            }
            if isLikelyReverseDNS(component) {
                result.insert(component)
            }
        }
    }

    private static func isLikelyReverseDNS(_ value: String) -> Bool {
        value.range(
            of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+){2,}$"#,
            options: .regularExpression
        ) != nil
    }

    static func liveInstalledCaskTokens() -> Set<String> {
        guard let brew = HomebrewService.current.detectExecutablePath() else {
            return []
        }
        let env = HomebrewService.current.makeEnvironment(allowAutoUpdate: false)
        let result = HomebrewService.liveRun(executable: brew, arguments: ["list", "--cask", "-1"], environment: env)
        guard result.isSuccess else {
            return []
        }
        return Set(
            result.stdout
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    static func liveFetch(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MacZestKit", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "AppUpdateService",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) while fetching \(url.host ?? url.absoluteString)"]
            )
        }
        return data
    }

    static func liveResolveRedirect(url: URL) async throws -> URL? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        request.setValue("MacZestKit", forHTTPHeaderField: "User-Agent")

        let delegate = NoRedirectDelegate()
        let (_, response) = try await URLSession.shared.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { return nil }

        if (300...399).contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location")?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !location.isEmpty {
            return URL(string: location, relativeTo: url)?.absoluteURL
        }

        if (200...299).contains(http.statusCode) {
            return http.url ?? url
        }

        return nil
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private final class SparkleAppcastXMLParser: NSObject, XMLParserDelegate {
    private let data: Data
    private var releases: [AppUpdateService.SparkleRelease] = []

    private var insideItem = false
    private var currentElement = ""
    private var textBuffer = ""

    private var shortVersionString = ""
    private var buildVersion = ""
    private var enclosureURL: URL?
    private var linkURL: URL?
    private var descriptionText = ""
    private var itemOS: String?
    private var channel: String?

    init(data: Data) {
        self.data = data
    }

    func parse() -> [AppUpdateService.SparkleRelease] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return releases
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = Self.stripPrefix(elementName).lowercased()
        currentElement = localName
        textBuffer = ""

        if localName == "item" {
            insideItem = true
            shortVersionString = ""
            buildVersion = ""
            enclosureURL = nil
            linkURL = nil
            descriptionText = ""
            itemOS = nil
            channel = nil
            return
        }

        guard insideItem else { return }

        if localName == "enclosure" {
            if let os = Self.attribute(attributeDict, matching: "os")?.lowercased(), !os.isEmpty {
                itemOS = os
            }
            if let shortVer = Self.attribute(attributeDict, matching: "shortVersionString"), !shortVer.isEmpty {
                shortVersionString = shortVer
            }
            if let ver = Self.attribute(attributeDict, matching: "version"), !ver.isEmpty {
                buildVersion = ver
            }
            if let rawURL = Self.attribute(attributeDict, matching: "url"),
               let parsed = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)) {
                enclosureURL = parsed
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        textBuffer.append(text)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard insideItem else { return }
        let localName = Self.stripPrefix(elementName).lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        switch localName {
        case "shortversionstring":
            if !trimmed.isEmpty { shortVersionString = trimmed }
        case "version":
            if !trimmed.isEmpty { buildVersion = trimmed }
        case "link":
            if !trimmed.isEmpty, let url = URL(string: trimmed) { linkURL = url }
        case "description":
            if !trimmed.isEmpty { descriptionText = trimmed }
        case "channel":
            if !trimmed.isEmpty { channel = trimmed }
        case "item":
            if (itemOS == nil || itemOS == "macos") && channel == nil {
                let trimmedShort = shortVersionString.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedBuild = buildVersion.trimmingCharacters(in: .whitespacesAndNewlines)
                let version = !trimmedShort.isEmpty ? trimmedShort : trimmedBuild
                if !version.isEmpty {
                    releases.append(
                        AppUpdateService.SparkleRelease(
                            version: version,
                            buildVersion: trimmedBuild.isEmpty ? nil : trimmedBuild,
                            downloadURL: enclosureURL ?? linkURL,
                            releaseNotes: descriptionText.isEmpty ? nil : descriptionText
                        )
                    )
                }
            }
            insideItem = false
        default:
            break
        }

        currentElement = ""
        textBuffer = ""
    }

    private static func stripPrefix(_ name: String) -> String {
        if let colon = name.lastIndex(of: ":") {
            return String(name[name.index(after: colon)...])
        }
        return name
    }

    private static func attribute(_ dict: [String: String], matching localKey: String) -> String? {
        if let exact = dict[localKey] { return exact }
        let target = localKey.lowercased()
        for (key, value) in dict {
            if stripPrefix(key).lowercased() == target {
                return value
            }
        }
        return nil
    }
}

private final class GitHubReleasesAtomXMLParser: NSObject, XMLParserDelegate {
    private let data: Data
    private var releases: [AppUpdateService.GitHubRelease] = []

    private var insideEntry = false
    private var textBuffer = ""
    private var entryID = ""
    private var alternateURL: URL?
    private var contentText = ""

    init(data: Data) {
        self.data = data
    }

    func parse() -> [AppUpdateService.GitHubRelease] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return releases
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = Self.stripPrefix(elementName).lowercased()
        textBuffer = ""

        if localName == "entry" {
            insideEntry = true
            entryID = ""
            alternateURL = nil
            contentText = ""
            return
        }

        guard insideEntry else { return }

        if localName == "link" {
            let rel = attributeDict["rel"]?.lowercased()
            if rel == nil || rel == "alternate",
               let href = attributeDict["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               let parsed = URL(string: href) {
                alternateURL = parsed
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideEntry else { return }
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideEntry, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        textBuffer.append(text)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard insideEntry else { return }
        let localName = Self.stripPrefix(elementName).lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        switch localName {
        case "id":
            if !trimmed.isEmpty { entryID = trimmed }
        case "content":
            if !trimmed.isEmpty { contentText = trimmed }
        case "entry":
            let tag = alternateURL.flatMap(AppUpdateService.extractTag(fromReleaseURL:))
                ?? Self.extractTagFromAtomID(entryID)
            if let tag, let releaseURL = alternateURL {
                let version = AppUpdateService.extractVersion(fromGitHubTag: tag)
                if !version.isEmpty, !AppVersionComparator.isRollingVersion(version) {
                    releases.append(
                        AppUpdateService.GitHubRelease(
                            version: version,
                            releaseURL: releaseURL,
                            releaseNotes: contentText.isEmpty ? nil : contentText
                        )
                    )
                }
            }
            insideEntry = false
        default:
            break
        }

        textBuffer = ""
    }

    private static func extractTagFromAtomID(_ rawID: String) -> String? {
        guard !rawID.isEmpty,
              let slashIndex = rawID.lastIndex(of: "/") else {
            return nil
        }
        let candidate = String(rawID[rawID.index(after: slashIndex)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }

    private static func stripPrefix(_ name: String) -> String {
        if let colon = name.lastIndex(of: ":") {
            return String(name[name.index(after: colon)...])
        }
        return name
    }
}
