import Darwin
import Foundation
import Security

enum FullDiskAccessStatus: Equatable, Sendable {
    case granted
    case denied
    case unknown
}

enum FullDiskAccessProbeResult: Equatable, Sendable {
    case readable
    case permissionDenied
    case notFound
    case otherError
}

struct FullDiskAccessService: Sendable {
    static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
    )!
    static let legacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    var probeURLs: [URL]
    var probe: @Sendable (URL) -> FullDiskAccessProbeResult

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        probeURLs: [URL]? = nil,
        probe: @escaping @Sendable (URL) -> FullDiskAccessProbeResult = { Self.openReadOnlyProbe($0) }
    ) {
        self.probeURLs = probeURLs ?? Self.defaultProbeURLs(homeDirectory: homeDirectory)
        self.probe = probe
    }

    static var current: Self { Self() }

    static func defaultProbeURLs(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [
            homeDirectory.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
            homeDirectory.appendingPathComponent("Library/Safari/Bookmarks.plist")
        ]
    }

    static func openReadOnlyProbe(_ url: URL) -> FullDiskAccessProbeResult {
        let fd = Darwin.open(url.path, O_RDONLY)
        if fd >= 0 {
            Darwin.close(fd)
            return .readable
        }

        switch errno {
        case EPERM, EACCES:
            return .permissionDenied
        case ENOENT:
            return .notFound
        default:
            return .otherError
        }
    }

    func status() -> FullDiskAccessStatus {
        for url in probeURLs {
            switch probe(url) {
            case .readable:
                return .granted
            case .permissionDenied:
                return .denied
            case .notFound, .otherError:
                continue
            }
        }
        return .unknown
    }

    static func isCurrentProcessAdHocSigned() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return false
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return false
        }

        var info: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &info
        ) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let flags = dictionary[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }

        return (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
    }

    static func systemJunkBannerMessage(
        unreadableCount: Int,
        status: FullDiskAccessStatus,
        isAdHocSigned: Bool
    ) -> String {
        let locationWord = unreadableCount == 1 ? "location" : "locations"
        if status == .granted {
            return "Skipped \(unreadableCount) macOS-protected \(locationWord) that cannot be scanned even with Full Disk Access."
        }
        if isAdHocSigned {
            return "Skipped \(unreadableCount) unreadable \(locationWord). Grant Full Disk Access in System Settings and reopen MacZestKit. If it is already enabled from an earlier build, remove it (−) and add it (+) again."
        }
        return "Skipped \(unreadableCount) unreadable \(locationWord). Grant Full Disk Access in System Settings, reopen MacZestKit, and scan again."
    }

    static func permissionErrorMessage(
        context: String,
        status: FullDiskAccessStatus,
        isAdHocSigned: Bool
    ) -> String {
        if status == .granted {
            return "\(context) Some items are still protected by macOS or require administrator permissions."
        }
        if isAdHocSigned {
            return "\(context) Grant Full Disk Access in System Settings and reopen MacZestKit. If it is already enabled from an earlier build, remove it (−) and add it (+) again."
        }
        return "\(context) Grant Full Disk Access in System Settings and reopen MacZestKit."
    }
}
