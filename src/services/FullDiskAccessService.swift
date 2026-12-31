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

enum FullDiskAccessResetResult: Equatable, Sendable {
    case succeeded
    case cancelled
    case failed(String)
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
    var runResetScript: @Sendable (String) -> FullDiskAccessResetResult

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        probeURLs: [URL]? = nil,
        probe: @escaping @Sendable (URL) -> FullDiskAccessProbeResult = { Self.openReadOnlyProbe($0) },
        runResetScript: @escaping @Sendable (String) -> FullDiskAccessResetResult = { Self.defaultRunResetScript($0) }
    ) {
        self.probeURLs = probeURLs ?? Self.defaultProbeURLs(homeDirectory: homeDirectory)
        self.probe = probe
        self.runResetScript = runResetScript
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

    static let previouslyGrantedDefaultsKey = "fullDiskAccessPreviouslyGranted"

    static func shouldOfferPermissionReset(isAdHocSigned: Bool, previouslyGranted: Bool) -> Bool {
        isAdHocSigned && previouslyGranted
    }

    static func hasPreviouslyGrantedPermission(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: previouslyGrantedDefaultsKey)
    }

    static func recordPermissionStatus(_ status: FullDiskAccessStatus, defaults: UserDefaults = .standard) {
        if status == .granted {
            defaults.set(true, forKey: previouslyGrantedDefaultsKey)
        }
    }

    static func clearPreviouslyGrantedPermission(defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: previouslyGrantedDefaultsKey)
    }

    static func startupWarningMessage(offersReset: Bool) -> String {
        if offersReset {
            return "MacZestKit does not currently have Full Disk Access. After updating an ad-hoc signed build, macOS may still show MacZestKit enabled from a previous version even though access is blocked.\n\nChoose \"Reset Permission & Open Settings\" to remove the stale entry (requires administrator authentication), then add MacZestKit (+) and reopen it."
        }
        return "MacZestKit does not currently have Full Disk Access. Grant Full Disk Access in System Settings and reopen MacZestKit so it can scan protected app data."
    }

    static func isValidBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        guard !bundleIdentifier.isEmpty,
              bundleIdentifier.count <= 255,
              !bundleIdentifier.hasPrefix("-") else {
            return false
        }
        return bundleIdentifier.unicodeScalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z")
                || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "."
                || scalar == "-"
        }
    }

    static func resetAppleScriptSource(bundleIdentifier: String) -> String? {
        guard isValidBundleIdentifier(bundleIdentifier) else { return nil }
        return #"do shell script "/usr/bin/tccutil reset SystemPolicyAllFiles '\#(bundleIdentifier)'" with prompt "MacZestKit needs administrator permission to reset its previous Full Disk Access entry." with administrator privileges"#
    }

    static func classifyResetProcessResult(exitCode: Int32, stderr: String) -> FullDiskAccessResetResult {
        if exitCode == 0 {
            return .succeeded
        }
        if stderr.contains("(-128)") || stderr.localizedCaseInsensitiveContains("User canceled") {
            return .cancelled
        }
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return .failed(trimmed)
        }
        return .failed("Could not reset Full Disk Access permission (exit status \(exitCode)).")
    }

    func resetPermission(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> FullDiskAccessResetResult {
        guard let bundleIdentifier,
              let script = Self.resetAppleScriptSource(bundleIdentifier: bundleIdentifier) else {
            return .failed("Invalid application bundle identifier.")
        }
        return runResetScript(script)
    }

    static func defaultRunResetScript(_ script: String) -> FullDiskAccessResetResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        let errorData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let stderr = String(data: errorData, encoding: .utf8) ?? ""
        return classifyResetProcessResult(exitCode: process.terminationStatus, stderr: stderr)
    }
}
