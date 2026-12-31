import Darwin
import Foundation

enum FullDiskAccessTests {
    static func runAll() throws {
        let tests: [(String, () throws -> Void)] = [
            ("FDA status returns granted when first probe is readable", testStatusReturnsGranted),
            ("FDA status returns denied when probe is permissionDenied", testStatusReturnsDenied),
            ("FDA status skips notFound and otherError probes", testStatusSkipsInconclusiveProbes),
            ("FDA status returns unknown when all probes are notFound", testStatusReturnsUnknown),
            ("FDA openReadOnlyProbe classifies readable, missing, and unreadable files", testOpenReadOnlyProbe),
            ("FDA banner and permission messages handle granted and ad-hoc states", testMessages),
            ("FDA settings URL targets Privacy_AllFiles pane", testSettingsURL),
            ("FDA bundle identifier validation rejects unsafe characters", testBundleIdentifierValidation),
            ("FDA reset AppleScript source validates bundle ID and quotes command", testResetAppleScriptSource),
            ("FDA reset process result classifies success, cancel, and failure", testClassifyResetProcessResult),
            ("FDA resetPermission delegates valid scripts and rejects invalid bundle IDs", testResetPermissionDelegation),
            ("FDA startup warning message explains ad-hoc stale entries", testStartupWarningMessage),
            ("FDA reset offer gating and defaults persistence work as expected", testShouldOfferPermissionResetAndDefaultsPersistence)
        ]

        for (name, test) in tests {
            try test()
            print("PASS \(name)")
        }
    }

    private static func testStatusReturnsGranted() throws {
        let urls = [
            URL(fileURLWithPath: "/tmp/probe1"),
            URL(fileURLWithPath: "/tmp/probe2")
        ]
        let service = FullDiskAccessService(probeURLs: urls) { url in
            url == urls[0] ? .readable : .permissionDenied
        }
        try expectEqual(service.status(), .granted)
    }

    private static func testStatusReturnsDenied() throws {
        let urls = [
            URL(fileURLWithPath: "/tmp/probe1"),
            URL(fileURLWithPath: "/tmp/probe2")
        ]
        let service = FullDiskAccessService(probeURLs: urls) { url in
            url == urls[0] ? .permissionDenied : .readable
        }
        try expectEqual(service.status(), .denied)
    }

    private static func testStatusSkipsInconclusiveProbes() throws {
        let urls = [
            URL(fileURLWithPath: "/tmp/probe1"),
            URL(fileURLWithPath: "/tmp/probe2"),
            URL(fileURLWithPath: "/tmp/probe3")
        ]
        let service = FullDiskAccessService(probeURLs: urls) { url in
            switch url {
            case urls[0]: return .notFound
            case urls[1]: return .otherError
            default: return .readable
            }
        }
        try expectEqual(service.status(), .granted)

        let deniedService = FullDiskAccessService(probeURLs: urls) { url in
            switch url {
            case urls[0]: return .notFound
            case urls[1]: return .otherError
            default: return .permissionDenied
            }
        }
        try expectEqual(deniedService.status(), .denied)
    }

    private static func testStatusReturnsUnknown() throws {
        let urls = [
            URL(fileURLWithPath: "/tmp/probe1"),
            URL(fileURLWithPath: "/tmp/probe2")
        ]
        let service = FullDiskAccessService(probeURLs: urls) { _ in .notFound }
        try expectEqual(service.status(), .unknown)
    }

    private static func testOpenReadOnlyProbe() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKitFDATests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let readable = root.appendingPathComponent("readable.txt")
        try Data("ok".utf8).write(to: readable)
        try expectEqual(FullDiskAccessService.openReadOnlyProbe(readable), .readable)

        let missing = root.appendingPathComponent("missing.txt")
        try expectEqual(FullDiskAccessService.openReadOnlyProbe(missing), .notFound)

        let unreadable = root.appendingPathComponent("unreadable.txt")
        try Data("secret".utf8).write(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }

        let expected: FullDiskAccessProbeResult = geteuid() == 0 ? .readable : .permissionDenied
        try expectEqual(FullDiskAccessService.openReadOnlyProbe(unreadable), expected)
    }

    private static func testMessages() throws {
        let grantedJunk = FullDiskAccessService.systemJunkBannerMessage(
            unreadableCount: 1,
            status: .granted,
            isAdHocSigned: true
        )
        try expectEqual(
            grantedJunk,
            "Skipped 1 macOS-protected location that cannot be scanned even with Full Disk Access."
        )

        let adHocJunk = FullDiskAccessService.systemJunkBannerMessage(
            unreadableCount: 3,
            status: .denied,
            isAdHocSigned: true
        )
        try expect(adHocJunk.contains("3 unreadable locations"), "Expected plural count in ad-hoc junk message")
        try expect(adHocJunk.contains("remove it (−) and add it (+)"), "Expected remove/re-add guidance in ad-hoc junk message")

        let signedJunk = FullDiskAccessService.systemJunkBannerMessage(
            unreadableCount: 2,
            status: .denied,
            isAdHocSigned: false
        )
        try expect(!signedJunk.contains("remove it (−)"), "Unexpected ad-hoc wording in signed junk message")

        let grantedPermission = FullDiskAccessService.permissionErrorMessage(
            context: "macOS protects certain folders.",
            status: .granted,
            isAdHocSigned: true
        )
        try expectEqual(
            grantedPermission,
            "macOS protects certain folders. Some items are still protected by macOS or require administrator permissions."
        )

        let adHocPermission = FullDiskAccessService.permissionErrorMessage(
            context: "macOS protects certain folders.",
            status: .denied,
            isAdHocSigned: true
        )
        try expect(adHocPermission.contains("remove it (−) and add it (+)"), "Expected remove/re-add guidance in ad-hoc permission message")

        let signedPermission = FullDiskAccessService.permissionErrorMessage(
            context: "macOS protects certain folders.",
            status: .denied,
            isAdHocSigned: false
        )
        try expect(!signedPermission.contains("remove it (−)"), "Unexpected ad-hoc wording in signed permission message")
    }

    private static func testSettingsURL() throws {
        try expectEqual(
            FullDiskAccessService.settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        )
        try expectEqual(
            FullDiskAccessService.legacySettingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        )
    }

    private static func testBundleIdentifierValidation() throws {
        try expect(FullDiskAccessService.isValidBundleIdentifier("com.huakwan.maczestkit"), "Expected valid release bundle ID")
        try expect(FullDiskAccessService.isValidBundleIdentifier("com.huakwan.maczestkit.dev"), "Expected valid dev bundle ID")
        try expect(FullDiskAccessService.isValidBundleIdentifier("com.example.my-app"), "Expected valid hyphenated bundle ID")

        let invalidIDs = [
            "",
            "-com.example.app",
            "com.example app",
            "com.example'app",
            "com.example\"app",
            "com.example;id",
            "com.example`id`",
            "com.example$(id)",
            "com/example/app",
            String(repeating: "a", count: 256)
        ]
        for id in invalidIDs {
            try expect(!FullDiskAccessService.isValidBundleIdentifier(id), "Expected invalid bundle ID: \(id)")
        }
    }

    private static func testResetAppleScriptSource() throws {
        let script = FullDiskAccessService.resetAppleScriptSource(bundleIdentifier: "com.huakwan.maczestkit")
        try expectEqual(
            script,
            #"do shell script "/usr/bin/tccutil reset SystemPolicyAllFiles 'com.huakwan.maczestkit'" with prompt "MacZestKit needs administrator permission to reset its previous Full Disk Access entry." with administrator privileges"#
        )
        try expect(
            FullDiskAccessService.resetAppleScriptSource(bundleIdentifier: "com.example;rm -rf /") == nil,
            "Expected nil script for invalid bundle ID"
        )
    }

    private static func testClassifyResetProcessResult() throws {
        try expectEqual(
            FullDiskAccessService.classifyResetProcessResult(exitCode: 0, stderr: ""),
            .succeeded
        )
        try expectEqual(
            FullDiskAccessService.classifyResetProcessResult(exitCode: 1, stderr: "0:12: execution error: User canceled. (-128)"),
            .cancelled
        )
        try expectEqual(
            FullDiskAccessService.classifyResetProcessResult(exitCode: 1, stderr: "User canceled."),
            .cancelled
        )
        try expectEqual(
            FullDiskAccessService.classifyResetProcessResult(exitCode: 1, stderr: "  tccutil: Failed to reset  \n"),
            .failed("tccutil: Failed to reset")
        )
        try expectEqual(
            FullDiskAccessService.classifyResetProcessResult(exitCode: 42, stderr: "  \n"),
            .failed("Could not reset Full Disk Access permission (exit status 42).")
        )
    }

    private static func testResetPermissionDelegation() throws {
        final class RecordedScripts: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [String] = []
            func append(_ value: String) {
                lock.lock()
                values.append(value)
                lock.unlock()
            }
            var items: [String] {
                lock.lock()
                defer { lock.unlock() }
                return values
            }
        }

        let recorded = RecordedScripts()
        let service = FullDiskAccessService(
            probeURLs: [],
            probe: { _ in .notFound },
            runResetScript: { script in
                recorded.append(script)
                return .succeeded
            }
        )

        let validResult = service.resetPermission(bundleIdentifier: "com.huakwan.maczestkit")
        try expectEqual(validResult, .succeeded)
        try expectEqual(recorded.items.count, 1)
        try expect(
            recorded.items[0].contains("tccutil reset SystemPolicyAllFiles 'com.huakwan.maczestkit'"),
            "Expected tccutil command in delegated script"
        )

        let invalidResult = service.resetPermission(bundleIdentifier: "com.bad';whoami")
        try expectEqual(invalidResult, .failed("Invalid application bundle identifier."))
        try expectEqual(recorded.items.count, 1)
    }

    private static func testStartupWarningMessage() throws {
        let withReset = FullDiskAccessService.startupWarningMessage(offersReset: true)
        try expect(withReset.contains("previous version"), "Expected stale previous version guidance when reset is offered")
        try expect(withReset.contains("Reset Permission & Open Settings"), "Expected reset action mention when reset is offered")

        let withoutReset = FullDiskAccessService.startupWarningMessage(offersReset: false)
        try expect(!withoutReset.contains("ad-hoc"), "Unexpected ad-hoc mention when reset is not offered")
        try expect(!withoutReset.contains("Reset Permission & Open Settings"), "Unexpected reset action mention when reset is not offered")
    }

    private static func testShouldOfferPermissionResetAndDefaultsPersistence() throws {
        try expectEqual(FullDiskAccessService.shouldOfferPermissionReset(isAdHocSigned: true, previouslyGranted: true), true)
        try expectEqual(FullDiskAccessService.shouldOfferPermissionReset(isAdHocSigned: true, previouslyGranted: false), false)
        try expectEqual(FullDiskAccessService.shouldOfferPermissionReset(isAdHocSigned: false, previouslyGranted: true), false)
        try expectEqual(FullDiskAccessService.shouldOfferPermissionReset(isAdHocSigned: false, previouslyGranted: false), false)

        let suiteName = "com.huakwan.maczestkit.tests.fda.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw Failure(description: "Could not create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), false)

        FullDiskAccessService.recordPermissionStatus(.denied, defaults: defaults)
        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), false)

        FullDiskAccessService.recordPermissionStatus(.unknown, defaults: defaults)
        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), false)

        FullDiskAccessService.recordPermissionStatus(.granted, defaults: defaults)
        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), true)

        FullDiskAccessService.recordPermissionStatus(.denied, defaults: defaults)
        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), true)

        FullDiskAccessService.clearPreviouslyGrantedPermission(defaults: defaults)
        try expectEqual(FullDiskAccessService.hasPreviouslyGrantedPermission(defaults: defaults), false)
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(description: message) }
    }

    private static func expectEqual<T: Equatable>(_ actual: T, _ expected: T) throws {
        guard actual == expected else {
            throw Failure(description: "Expected \(expected), got \(actual)")
        }
    }
}
