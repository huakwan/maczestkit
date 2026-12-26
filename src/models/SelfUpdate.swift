import Foundation

extension Notification.Name {
    static let macZestKitCheckForUpdates = Notification.Name("MacZestKitCheckForUpdates")
}

struct SelfUpdateRelease: Equatable, Sendable {
    let version: String
    let tagName: String
    let releaseNotes: String?
    let publishedAt: Date?
    let htmlURL: URL
    let zipDownloadURL: URL
    let checksumURL: URL?
    let expectedSHA256: String?

    func withReleaseNotes(_ releaseNotes: String?) -> SelfUpdateRelease {
        SelfUpdateRelease(
            version: version,
            tagName: tagName,
            releaseNotes: releaseNotes,
            publishedAt: publishedAt,
            htmlURL: htmlURL,
            zipDownloadURL: zipDownloadURL,
            checksumURL: checksumURL,
            expectedSHA256: expectedSHA256
        )
    }
}

enum SelfUpdateNoteBlock: Equatable, Sendable {
    case versionHeading(String)
    case sectionHeading(String)
    case bullet(String)
    case paragraph(String)
}

enum SelfUpdateCheckResult: Equatable, Sendable {
    case updateAvailable(SelfUpdateRelease)
    case upToDate(currentVersion: String, latestVersion: String)
    case failed(String)
}

enum SelfUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String, latestVersion: String)
    case available(SelfUpdateRelease)
    case downloading(SelfUpdateRelease, progress: Double?)
    case verifying(SelfUpdateRelease)
    case installing(SelfUpdateRelease)
    case failed(message: String, release: SelfUpdateRelease?)

    var isActive: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .failed:
            return false
        }
    }
}

enum SelfUpdateError: LocalizedError, Equatable, Sendable {
    case invalidReleaseResponse
    case noCompatibleAsset
    case downloadFailed(String)
    case untrustedDownloadURL(String)
    case missingChecksum
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidBundle(String)
    case targetNotWritable(String)
    case cannotUpdateDevBuild
    case installScriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidReleaseResponse:
            return "Could not read release information from GitHub."
        case .noCompatibleAsset:
            return "No compatible MacZestKit ZIP update archive was found in this release."
        case .downloadFailed(let message):
            return "Update download failed: \(message)"
        case .untrustedDownloadURL(let urlString):
            return "Refused to download update from untrusted URL: \(urlString)"
        case .missingChecksum:
            return "Update release is missing a required SHA-256 checksum."
        case .checksumMismatch(let expected, let actual):
            return "Downloaded update failed SHA-256 verification (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .extractionFailed(let message):
            return "Could not unpack the downloaded update: \(message)"
        case .invalidBundle(let message):
            return "Downloaded application bundle is invalid: \(message)"
        case .targetNotWritable(let path):
            return "Cannot write to \(path). Move MacZestKit to /Applications or check folder permissions."
        case .cannotUpdateDevBuild:
            return "In-app self-update is disabled for MacZestKit Dev builds."
        case .installScriptFailed(let message):
            return "Could not launch update installer: \(message)"
        }
    }
}
