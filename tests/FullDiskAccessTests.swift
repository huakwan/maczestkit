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
            ("FDA settings URL targets Privacy_AllFiles pane", testSettingsURL)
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
