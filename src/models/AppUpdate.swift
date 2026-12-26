import Foundation

enum AppUpdateSource: String, Codable, Equatable, Sendable {
    case appStore = "App Store"
    case sparkle = "Sparkle"
    case homebrewCask = "Homebrew Cask"
    case githubRelease = "GitHub"
}

struct GitHubRepo: Equatable, Hashable, Codable, Sendable {
    let owner: String
    let name: String

    var slug: String { "\(owner)/\(name)" }

    var releasesPageURL: URL {
        URL(string: "https://github.com/\(owner)/\(name)/releases")!
    }

    var latestReleaseURL: URL {
        URL(string: "https://github.com/\(owner)/\(name)/releases/latest")!
    }

    var releasesAtomURL: URL {
        URL(string: "https://github.com/\(owner)/\(name)/releases.atom")!
    }

    static func parse(_ raw: String) -> GitHubRepo? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let ownerRaw: String
        let repoRaw: String

        if trimmed.contains("://") {
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host?.lowercased(),
                  host == "github.com" || host == "www.github.com" else {
                return nil
            }
            let components = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard components.count >= 2 else { return nil }
            ownerRaw = components[0]
            repoRaw = components[1]
        } else {
            let lower = trimmed.lowercased()
            if lower.hasPrefix("github.com/") || lower.hasPrefix("www.github.com/") {
                guard let url = URL(string: "https://\(trimmed)"),
                      let host = url.host?.lowercased(),
                      host == "github.com" || host == "www.github.com" else {
                    return nil
                }
                let components = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                guard components.count >= 2 else { return nil }
                ownerRaw = components[0]
                repoRaw = components[1]
            } else {
                let withoutTrailingSlashes = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let components = withoutTrailingSlashes.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard components.count == 2 else { return nil }
                ownerRaw = components[0]
                repoRaw = components[1]
            }
        }

        var cleanedRepo = repoRaw
        if cleanedRepo.lowercased().hasSuffix(".git") {
            cleanedRepo = String(cleanedRepo.dropLast(4))
        }

        guard cleanedRepo != ".", cleanedRepo != "..",
              ownerRaw.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$"#, options: .regularExpression) != nil,
              cleanedRepo.range(of: #"^[A-Za-z0-9._-]{1,100}$"#, options: .regularExpression) != nil else {
            return nil
        }

        return GitHubRepo(owner: ownerRaw, name: cleanedRepo)
    }
}

struct AppGitHubLinkTarget: Identifiable, Equatable, Sendable {
    var id: URL { appURL }
    let appURL: URL
    let appName: String
    let bundleID: String
    let currentRepo: GitHubRepo?
    let isManualLink: Bool
}

enum AppUpdateStatus: Equatable, Sendable {
    case updateAvailable(
        latestVersion: String,
        source: AppUpdateSource,
        actionURL: URL?,
        releaseNotes: String?,
        caskToken: String?,
        installedViaHomebrew: Bool,
        canUpdateViaHomebrew: Bool
    )
    case upToDate(
        latestVersion: String,
        source: AppUpdateSource,
        caskToken: String?,
        installedViaHomebrew: Bool
    )
    case unableToCheck(reason: String)
}

struct AppHomebrewUpdatePlan: Identifiable, Equatable, Sendable {
    let id = UUID()
    let result: AppUpdateResult
    let caskToken: String
    let isAdoption: Bool
    let isRunning: Bool

    var command: String {
        isAdoption ? "brew install --cask --force \(caskToken)" : "brew upgrade --cask \(caskToken)"
    }
}

struct AppUpdateResult: Identifiable, Equatable, Sendable {
    var id: URL { appURL }
    let appURL: URL
    let appName: String
    let bundleID: String
    let currentVersion: String
    let status: AppUpdateStatus
    let githubRepo: GitHubRepo?
    let isManualGitHubRepo: Bool

    init(
        appURL: URL,
        appName: String,
        bundleID: String,
        currentVersion: String,
        status: AppUpdateStatus,
        githubRepo: GitHubRepo? = nil,
        isManualGitHubRepo: Bool = false
    ) {
        self.appURL = appURL
        self.appName = appName
        self.bundleID = bundleID
        self.currentVersion = currentVersion
        self.status = status
        self.githubRepo = githubRepo
        self.isManualGitHubRepo = isManualGitHubRepo
    }

    var isUpdateAvailable: Bool {
        if case .updateAvailable = status { return true }
        return false
    }

    var isUpToDate: Bool {
        if case .upToDate = status { return true }
        return false
    }

    var isUnableToCheck: Bool {
        if case .unableToCheck = status { return true }
        return false
    }

    var source: AppUpdateSource? {
        switch status {
        case .updateAvailable(_, let source, _, _, _, _, _),
             .upToDate(_, let source, _, _):
            return source
        case .unableToCheck:
            return nil
        }
    }

    var latestVersion: String? {
        switch status {
        case .updateAvailable(let version, _, _, _, _, _, _),
             .upToDate(let version, _, _, _):
            return version
        case .unableToCheck:
            return nil
        }
    }

    var actionURL: URL? {
        if case .updateAvailable(_, _, let url, _, _, _, _) = status {
            return url
        }
        return nil
    }

    var releaseNotes: String? {
        if case .updateAvailable(_, _, _, let notes, _, _, _) = status {
            return notes
        }
        return nil
    }

    var caskToken: String? {
        switch status {
        case .updateAvailable(_, _, _, _, let token, _, _),
             .upToDate(_, _, let token, _):
            return token
        case .unableToCheck:
            return nil
        }
    }

    var installedViaHomebrew: Bool {
        switch status {
        case .updateAvailable(_, _, _, _, _, let viaBrew, _),
             .upToDate(_, _, _, let viaBrew):
            return viaBrew
        case .unableToCheck:
            return false
        }
    }

    var canUpdateViaHomebrew: Bool {
        if case .updateAvailable(_, _, _, _, _, _, let eligible) = status {
            return eligible
        }
        return false
    }

    var unableReason: String? {
        if case .unableToCheck(let reason) = status {
            return reason
        }
        return nil
    }
}

struct AppUpdateSummary: Equatable, Sendable {
    let checkedAt: Date
    let results: [AppUpdateResult]

    var updatesAvailable: [AppUpdateResult] {
        Self.sorted(results.filter(\.isUpdateAvailable))
    }

    var upToDate: [AppUpdateResult] {
        Self.sorted(results.filter(\.isUpToDate))
    }

    var unableToCheck: [AppUpdateResult] {
        Self.sorted(results.filter(\.isUnableToCheck))
    }

    private static func sorted(_ items: [AppUpdateResult]) -> [AppUpdateResult] {
        items.sorted { first, second in
            let order = first.appName.localizedStandardCompare(second.appName)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return first.appURL.path < second.appURL.path
        }
    }
}

enum AppVersionComparator {
    static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            let after = value.dropFirst()
            if let first = after.first, first.isNumber {
                value = String(after)
            }
        }
        if let commaIndex = value.firstIndex(of: ",") {
            value = String(value[..<commaIndex])
        }
        if let plusIndex = value.firstIndex(of: "+") {
            value = String(value[..<plusIndex])
        }
        if let parenIndex = value.firstIndex(of: "("), parenIndex > value.startIndex {
            value = String(value[..<parenIndex])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isRollingVersion(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.isEmpty || lower == "latest" || lower == "auto"
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard !isRollingVersion(candidate), !isRollingVersion(current) else {
            return false
        }

        let lhsNorm = normalize(candidate)
        let rhsNorm = normalize(current)
        guard !lhsNorm.isEmpty, !rhsNorm.isEmpty, lhsNorm != rhsNorm else {
            return false
        }

        let (lhsCore, lhsPre) = splitPrerelease(lhsNorm)
        let (rhsCore, rhsPre) = splitPrerelease(rhsNorm)

        let lhsParts = lhsCore.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let rhsParts = rhsCore.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let maxCount = max(lhsParts.count, rhsParts.count)

        for index in 0..<maxCount {
            let a = index < lhsParts.count ? lhsParts[index] : "0"
            let b = index < rhsParts.count ? rhsParts[index] : "0"

            if let aInt = Int(a), let bInt = Int(b) {
                if aInt != bInt {
                    return aInt > bInt
                }
            } else {
                let order = a.localizedStandardCompare(b)
                if order != .orderedSame {
                    return order == .orderedDescending
                }
            }
        }

        switch (lhsPre, rhsPre) {
        case (nil, nil):
            return false
        case (nil, .some):
            return true
        case (.some, nil):
            return false
        case (.some(let aPre), .some(let bPre)):
            return aPre.localizedStandardCompare(bPre) == .orderedDescending
        }
    }

    private static func splitPrerelease(_ version: String) -> (core: String, prerelease: String?) {
        guard let hyphen = version.firstIndex(of: "-") else {
            return (version, nil)
        }
        let core = String(version[..<hyphen])
        let pre = String(version[version.index(after: hyphen)...])
        return (core, pre.isEmpty ? nil : pre)
    }
}

extension URL {
    var isSafeExternalWebURL: Bool {
        guard let scheme = scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host, !host.isEmpty else {
            return false
        }
        return true
    }

    var isSafeHTTPSURL: Bool {
        guard scheme?.lowercased() == "https",
              let host, !host.isEmpty else {
            return false
        }
        return true
    }

    var isSafeExternalUpdateURL: Bool {
        if isSafeExternalWebURL {
            return true
        }
        guard scheme?.lowercased() == "macappstore",
              let host, !host.isEmpty else {
            return false
        }
        return true
    }

    static func safeExternalWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              url.isSafeExternalWebURL else {
            return nil
        }
        return url
    }

    static func safeAppStoreURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              url.isSafeHTTPSURL || (url.scheme?.lowercased() == "macappstore" && url.host?.isEmpty == false) else {
            return nil
        }
        return url
    }
}
