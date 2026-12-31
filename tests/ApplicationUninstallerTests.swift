import Darwin
import Foundation

@main
struct ApplicationUninstallerTests {
    private let fixture: Fixture

    static func main() async throws {
        let tests: [(String, (Self) async throws -> Void)] = [
            ("Scans eligible apps and exact related paths", { try $0.testListsEligibleAppsAndFindsOnlyExactRelatedPaths() }),
            ("Lists standalone Icon Composer without a package type when its executable is present", { try $0.testListsStandaloneIconComposer() }),
            ("Excludes browser web-app shims such as YouTube and Google Meet", { try $0.testExcludesBrowserWebAppShims() }),
            ("Finds scripts, containers, and caches of declared app extensions", { try $0.testFindsIconComposerRelatedFiles() }),
            ("Counts versioned frameworks once even when symlinks are present", { try $0.testAppSizeCountsVersionedFramework() }),
            ("Measures allocated disk size rather than logical size for sparse files", { try $0.testMeasuresAllocatedDiskSizeForSparseFiles() }),
            ("Finds app data, recent documents, and declared helper caches", { try await $0.testFindsExpandedRelatedFiles() }),
            ("Finds Hex.app support and configuration while keeping Elixir Hex data", { try await $0.testFindsHexData() }),
            ("Deduplicates case-insensitive related paths", { try await $0.testDeduplicatesCaseInsensitiveRelatedPaths() }),
            ("Finds Chrome profiles and caches without claiming other Google data", { try await $0.testFindsChromeChannelData() }),
            ("Moves only the selected Chrome profile and its cache", { try await $0.testMovesOneChromeProfile() }),
            ("Rejects a Chrome profile if its cache is redirected after review", { try await $0.testRejectsChangedProfileCache() }),
            ("Distinguishes a protected Chrome profile from an empty cache", { try $0.testProtectedRelatedSize() }),
            ("Keeps a name match when another app claims it before uninstall", { try await $0.testKeepsAmbiguousNameMatch() }),
            ("Keeps a helper cache claimed by a separate app", { try await $0.testKeepsSharedHelperCache() }),
            ("Keeps the app and cache while a helper is running", { try await $0.testKeepsAppWhenHelperIsRunning() }),
            ("Quits an active app before moving any of its files", { try await $0.testQuitsRunningAppBeforeMovingFiles() }),
            ("Recognizes only the selected app bundle and its nested helpers", { $0.testScopesRunningAppToBundle() }),
            ("Recognizes only declared Quick Look executables inside the selected bundle", { try $0.testRecognizesQuickLookExtension() }),
            ("Retains shared data if another running copy uses it", { try await $0.testRetainsDataInUse() }),
            ("Moves only confirmed items", { try await $0.testMovesOnlyConfirmedItems() }),
            ("Transitions between empty, files-only, and full application selection", { try $0.testApplicationSelectionModes() }),
            ("Clears a selected cache while retaining the app and unselected data", { try await $0.testClearsFilesWithoutUninstalling() }),
            ("Keeps related files when a nested copy appears", { try await $0.testKeepsSupportFilesWhenAnotherCopyAppearsAfterScan() }),
            ("Keeps an app replaced after review", { try await $0.testRefusesAppReplacedAfterScan() }),
            ("Keeps files of a running or immovable app", { try await $0.testKeepsRelatedFilesWhenAppIsRunningOrCannotBeMoved() }),
            ("Keeps a redirected related file", { try await $0.testRefusesRelatedFileRedirectedAfterScan() }),
            ("Computes disk space metrics and reads startup volume", { try $0.testDiskSpaceCalculationAndStartupVolume() }),
            ("Discovers Trash folders, skips symlinks, and tracks signature changes", { try $0.testTrashDiscoverySizeAndSignature() }),
            ("Empties Trash safely without following symlinks and reports failures", { try $0.testEmptyTrashRemovesItemsSafelyAndReportsFailures() }),
            ("Plays empty Trash sound only when UI audio is enabled and file exists", { try $0.testEmptyTrashSoundServiceRespectsPreferencesAndFilePresence() }),
            ("Reports needsAccess when primary Trash directory is unreadable", { try $0.testTrashNeedsAccessWhenUnreadable() })
        ]

        for (name, test) in tests {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try await test(Self(fixture: fixture))
            print("PASS \(name)")
        }

        try SystemJunkTests.runAll()
        try LargeOldFilesTests.runAll()
        try OrphanedFilesTests.runAll()
        try WindowDragGeometryTests.runAll()
        try await HomebrewTests.runAll()
        try await AppUpdateTests.runAll()
        try await AppSlimmerTests.runAll()
        try await DevEnvironmentsTests.runAll()
        try await LaunchServicesTests.runAll()
        try await SelfUpdateTests.runAll()
        try FullDiskAccessTests.runAll()
    }

    func testListsStandaloneIconComposer() throws {
        let composer = try fixture.createApp("Icon Composer", id: "com.apple.IconComposer")
        let contents = composer.appendingPathComponent("Contents", isDirectory: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.apple.IconComposer",
            "CFBundleExecutable": "Icon Composer",
            "CFBundleName": "Icon Composer"
        ]
        let info = contents.appendingPathComponent("Info.plist")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info)
        expect(fixture.inventory.scan(runningBundleIDs: []).isEmpty)

        let executable = try fixture.createItem("MacOS/Icon Composer", under: contents)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        _ = try fixture.createApp("Apple System App", id: "com.apple.example")
        expectEqual(fixture.inventory.scan(runningBundleIDs: []).map(\.name), ["Icon Composer"])

        let wrongType = plist.merging(["CFBundlePackageType": "FMWK"]) { _, new in new }
        try PropertyListSerialization.data(fromPropertyList: wrongType, format: .xml, options: 0).write(to: info)
        expect(fixture.inventory.scan(runningBundleIDs: []).isEmpty)
    }

    func testExcludesBrowserWebAppShims() throws {
        _ = try fixture.createApp("Regular User App", id: "com.example.userapp", user: true)

        let chromeApps = fixture.userApplications.appendingPathComponent("Chrome Apps.localized", isDirectory: true)
        let youtubeContents = chromeApps.appendingPathComponent("YouTube.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: youtubeContents, withIntermediateDirectories: true)
        let youtubePlist: [String: Any] = [
            "CFBundleIdentifier": "com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml",
            "CFBundleName": "YouTube",
            "CFBundlePackageType": "APPL",
            "CrAppModeShortcutID": "agimnkijcaahngcdmfeangaknmldooml",
            "CrAppModeShortcutURL": "https://www.youtube.com/?feature=ytca"
        ]
        try PropertyListSerialization.data(fromPropertyList: youtubePlist, format: .xml, options: 0)
            .write(to: youtubeContents.appendingPathComponent("Info.plist"))

        let meetContents = chromeApps.appendingPathComponent("Google Meet.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: meetContents, withIntermediateDirectories: true)
        let meetPlist: [String: Any] = [
            "CFBundleIdentifier": "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan",
            "CFBundleName": "Google Meet",
            "CFBundlePackageType": "APPL",
            "CrAppModeShortcutURL": "https://meet.google.com/landing?lfhs=2"
        ]
        try PropertyListSerialization.data(fromPropertyList: meetPlist, format: .xml, options: 0)
            .write(to: meetContents.appendingPathComponent("Info.plist"))

        expectEqual(fixture.inventory.scan(runningBundleIDs: []).map(\.name), ["Regular User App"])
    }

    func testFindsIconComposerRelatedFiles() throws {
        let appID = "com.apple.IconComposer"
        let app = try fixture.createApp("Icon Composer", id: appID)
        let ids = [appID, appID + "QuickLookPreviewAppExtension", appID + "ThumbnailExtension"]
        for id in Array(ids.dropFirst()) + ["com.apple.IconComposerother", "com.apple.IconComposerPro", "com.apple.Safari"] {
            let contents = app.appendingPathComponent("Contents/PlugIns/\(id).appex/Contents")
            let info = try fixture.createItem("Info.plist", under: contents)
            let plist: [String: Any] = [
                "CFBundleIdentifier": id,
                "NSExtension": ["NSExtensionPointIdentifier": "com.apple.quicklook.preview"]
            ]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info)
        }

        var expected: [URL] = []
        for id in ids {
            for folder in ["Application Scripts", "Containers"] {
                let item = try fixture.createItem("\(folder)/\(id)/data")
                expected.append(item.deletingLastPathComponent())
            }
            let cache = try fixture.createItem("C/\(id)/cache", under: fixture.root)
            expected.append(cache.deletingLastPathComponent())
        }
        expected.append(try fixture.createItem(
            "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.apple.iconcomposer.sfl4"
        ))
        _ = try fixture.createItem("Application Scripts/com.apple.Safari/data")
        _ = try fixture.createItem("Containers/com.apple.IconComposerother/data")
        _ = try fixture.createItem("Containers/com.apple.IconComposerPro/data")
        _ = try fixture.createItem("C/com.apple.IconComposerUnbundled/cache", under: fixture.root)

        let scanned = try fixture.scanApp()
        expectEqual(Set(scanned.relatedFiles.map(\.url.path)), Set(expected.map(\.path)))
        expectEqual(scanned.relatedFiles.filter { $0.kind == .applicationScripts }.count, 3)
    }

    func testFindsExpandedRelatedFiles() async throws {
        let id = "com.example.reader"
        let appURL = try fixture.createApp("Example Reader", id: id)
        try fixture.writeBundleInfo(at: appURL.appendingPathComponent("Contents/Frameworks/Reader Helper.app"),
                                    name: "Reader Helper", id: id + ".helper")
        let supportDocument = try fixture.createItem("Application Support/example reader/data")
        let support = supportDocument.deletingLastPathComponent()
        _ = try fixture.createItem("Application Support/Example Readers/data")
        let recentFolder = "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        let recent = try fixture.createItem("\(recentFolder)/\(id).sfl4")
        _ = try fixture.createItem("\(recentFolder)/\(id).unrelated.sfl4")
        let settings = try fixture.createItem("Preferences/ByHost/\(id).\(UUID().uuidString).plist")
        _ = try fixture.createItem("Preferences/ByHost/\(id).unrelated.plist")
        let webStorage = try fixture.createItem("HTTPStorages/\(id).binarycookies")
        let appCache = try fixture.createItem("C/\(id)", under: fixture.root)
        let helperCache = try fixture.createItem("C/\(id).helper", under: fixture.root)
        let project = try fixture.createItem("Workspaces/Example Reader/project.swift", under: fixture.root)
        _ = try fixture.createItem("C/\(id).undeclared", under: fixture.root)

        let app = try fixture.scanApp()
        expectEqual(Set(app.relatedFiles.map(\.url.path)), Set(
            [support, recent, settings, webStorage, appCache, helperCache].map(\.path)
        ))
        expectEqual(Set(app.relatedFiles.filter { $0.kind == .cache }.map(\.url.path)),
                    Set([appCache.path, helperCache.path]))

        let chosen = app.relatedFiles.filter { $0.kind == .namedSupport || $0.kind == .recentDocuments }
        let report = await fixture.uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: chosen)]))
        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 2)
        expect(report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: support.path))
        expect(!FileManager.default.fileExists(atPath: recent.path))
        expect(FileManager.default.fileExists(atPath: appCache.path))
        expect(FileManager.default.fileExists(atPath: project.path))
    }

    func testFindsHexData() async throws {
        let appURL = try fixture.createApp("Hex", id: "anomaly.hex")
        _ = try fixture.createApp("Hex CLI", id: "com.example.hex")
        let support = try fixture.createItem("Application Support/hex/settings.json", under: fixture.library)
        let configuration = try fixture.createItem(".config/hex/hex.config.ts", under: fixture.root)
        let packageData = try fixture.createItem(".hex/cache.ets", under: fixture.root)

        let apps = fixture.inventory.scan(runningBundleIDs: [])
        guard let app = apps.first(where: { $0.bundleID == "anomaly.hex" }),
              let related = app.relatedFiles.first(where: { $0.kind == .configuration }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        expectEqual(app.relatedFiles.map(\.kind), [.support, .configuration])
        expectEqual(app.relatedFiles.map(\.url.path), [support, configuration].map {
            $0.deletingLastPathComponent().path
        })
        expectEqual(apps.first(where: { $0.bundleID == "com.example.hex" })?.relatedFiles.count, 0)

        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: [related], scope: .relatedFiles)])
        let report = await fixture.uninstaller.remove(plan)
        expectEqual(report.movedApps, 0)
        expectEqual(report.movedRelatedFiles, 1)
        expect(report.failures.isEmpty)
        expect(FileManager.default.fileExists(atPath: appURL.path))
        expect(FileManager.default.fileExists(atPath: support.path))
        expect(FileManager.default.fileExists(atPath: packageData.path))
        expect(!FileManager.default.fileExists(atPath: configuration.path))
    }

    func testDeduplicatesCaseInsensitiveRelatedPaths() async throws {
        _ = try fixture.createApp("Hex", id: "anomaly.hex")
        let settings = try fixture.createItem("Application Support/Hex/settings.json", under: fixture.library)
        let app = try fixture.scanApp()

        expectEqual(app.relatedFiles.count, 1)
        expectEqual(app.relatedFiles.first?.kind, .support)
        expectEqual(app.relatedSize, settings.allocatedDiskSize())

        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles, scope: .relatedFiles)])
        let report = await fixture.uninstaller.remove(plan)
        expectEqual(report.movedRelatedFiles, 1)
        expect(report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: settings.path))
    }

    func testAppSizeCountsVersionedFramework() throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let framework = appURL.appendingPathComponent("Contents/Frameworks/Example.framework", isDirectory: true)
        let version = framework.appendingPathComponent("Versions/A", isDirectory: true)
        try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
        let binary = version.appendingPathComponent("Example")
        let payload = Data(repeating: 1, count: 8192)
        try payload.write(to: binary)
        try FileManager.default.createSymbolicLink(
            atPath: framework.appendingPathComponent("Versions/Current").path, withDestinationPath: "A"
        )
        try FileManager.default.createSymbolicLink(
            atPath: framework.appendingPathComponent("Example").path, withDestinationPath: "Versions/Current/Example"
        )
        let externalFile = try fixture.createItem("external", under: fixture.root)
        try FileManager.default.createSymbolicLink(
            at: framework.appendingPathComponent("External"), withDestinationURL: externalFile
        )
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")

        let app = try fixture.scanApp()
        expectEqual(app.size, infoURL.allocatedDiskSize() + binary.allocatedDiskSize())
    }

    func testMeasuresAllocatedDiskSizeForSparseFiles() throws {
        _ = try fixture.createApp("Docker", id: "com.docker.docker")
        let sparseFile = fixture.library.appendingPathComponent("Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        try FileManager.default.createDirectory(at: sparseFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: sparseFile)
        let handle = try FileHandle(forWritingTo: sparseFile)
        try handle.truncate(atOffset: 64 * 1024 * 1024)
        try handle.close()

        let resourceValues = try sparseFile.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        expectEqual(resourceValues.fileSize, 64 * 1024 * 1024)
        expect((resourceValues.totalFileAllocatedSize ?? Int.max) < 1_048_576)

        let app = try fixture.scanApp()
        guard let container = app.relatedFiles.first(where: { $0.kind == .container }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        expectEqual(container.readStatus, .complete)
        expect(container.size > 0)
        expect(container.size < 1_048_576)
        expectEqual(container.size, sparseFile.allocatedDiskSize())

        let single = fixture.inventory.measureSize(sparseFile)
        expectEqual(single.status, .complete)
        expectEqual(single.bytes, sparseFile.allocatedDiskSize())
    }

    func testFindsChromeChannelData() async throws {
        let stableApp = try fixture.createApp("Google Chrome", id: "com.google.Chrome")
        _ = try fixture.createApp("Google Chrome Beta", id: "com.google.Chrome.beta")
        let helper = stableApp.appendingPathComponent(
            "Contents/Frameworks/Chrome.framework/Versions/1/Helpers/Chrome Helper.app", isDirectory: true
        )
        try fixture.writeBundleInfo(at: helper, name: "Chrome Helper", id: "com.google.Chrome.helper")
        let stableProfile = try fixture.createItem("Application Support/Google/Chrome/Default/Preferences")
            .deletingLastPathComponent().deletingLastPathComponent()
        let stableCache = try fixture.createItem("Caches/Google/Chrome/Cache").deletingLastPathComponent()
        let helperCache = try fixture.createItem("C/com.google.Chrome.helper", under: fixture.root)
        let betaProfile = try fixture.createItem("Application Support/Google/Chrome Beta/Default/Preferences")
            .deletingLastPathComponent().deletingLastPathComponent()
        let betaCache = try fixture.createItem("Caches/Google/Chrome Beta/Cache").deletingLastPathComponent()
        let updater = try fixture.createItem("Application Support/Google/GoogleUpdater/state")
        let headless = try fixture.createItem("Application Support/Google/Chrome-headless/state")

        let apps = fixture.inventory.scan(runningBundleIDs: [])
        guard let stable = apps.first(where: { $0.bundleID == "com.google.Chrome" }),
              let beta = apps.first(where: { $0.bundleID == "com.google.Chrome.beta" }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        expectEqual(stable.relatedFiles.map(\.url.path), [stableProfile.path, stableCache.path, helperCache.path])
        expectEqual(beta.relatedFiles.map(\.url.path), [betaProfile.path, betaCache.path])
        expectEqual(stable.relatedFiles.filter { $0.kind == .cache }.map(\.url.path), [stableCache.path, helperCache.path])
        expect(fixture.inventory.scan(runningBundleIDs: ["com.google.chrome.helper"])
            .first(where: { $0.id == stable.id })?.isRunning == true)
        let profile = stable.relatedFiles.filter { $0.kind == .browserProfile }

        let report = await fixture.uninstaller.remove(RemovalPlan(items: [.init(app: stable, relatedFiles: profile)]))
        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 1)
        expect(report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: stableProfile.path))
        for path in [stableCache, helperCache, betaProfile, betaCache, updater, headless] {
            expect(FileManager.default.fileExists(atPath: path.path))
        }
    }

    func testProtectedRelatedSize() throws {
        _ = try fixture.createApp("Google Chrome", id: "com.google.Chrome")
        let preferences = try fixture.createItem("Application Support/Google/Chrome/Default/Preferences")
        let profile = preferences.deletingLastPathComponent().deletingLastPathComponent()
        let cache = fixture.library.appendingPathComponent("Caches/Google/Chrome", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: cache, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: profile.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profile.path) }

        let app = try fixture.scanApp()
        let protectedProfile = app.relatedFiles.first { $0.kind == .browserProfile }
        expectEqual(protectedProfile?.readStatus, .permissionDenied)
        expectEqual(protectedProfile?.canSelect, false)
        expectEqual(app.relatedFiles.first { $0.kind == .cache }?.readStatus, .complete)
        expectEqual(app.relatedFiles.first { $0.kind == .cache }?.size, 0)
        expect(app.hasIncompleteRelatedSizes)

        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profile.path)
        let refreshed = try fixture.scanApp()
        expectEqual(refreshed.relatedFiles.first { $0.kind == .browserProfile }?.readStatus, .complete)
        expectEqual(refreshed.relatedFiles.first { $0.kind == .browserProfile }?.size, preferences.allocatedDiskSize())
        expect(!refreshed.hasIncompleteRelatedSizes)
    }

    func testMovesOneChromeProfile() async throws {
        let appURL = try fixture.createApp("Google Chrome", id: "com.google.Chrome")
        let root = "Application Support/Google/Chrome"
        let target = try fixture.createItem("\(root)/Profile 4/Preferences")
        let targetCache = try fixture.createItem("Caches/Google/Chrome/Profile 4/cache")
        let other = try fixture.createItem("\(root)/Default/Preferences")
        let otherCache = try fixture.createItem("Caches/Google/Chrome/Default/cache")
        let system = try fixture.createItem("\(root)/System Profile/Preferences")
        let localState = try fixture.createItem("\(root)/Local State")
        let names = ["profile": ["info_cache": ["Profile 4": ["name": "Work"]]]]
        let profileList = try JSONSerialization.data(withJSONObject: names)
        try profileList.write(to: localState)
        try FileManager.default.createSymbolicLink(
            at: target.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Profile 9"),
            withDestinationURL: other.deletingLastPathComponent()
        )

        let app = try fixture.scanApp()
        expectEqual(app.chromeProfiles.map(\.name), ["Default", "Work"])
        guard let profile = app.chromeProfiles.last else { throw CocoaError(.fileReadNoSuchFile) }
        let expectedProfileSize = target.allocatedDiskSize() + targetCache.allocatedDiskSize()
        expect(expectedProfileSize > 0)
        expectEqual(profile.size, expectedProfileSize)
        expectEqual(app.relatedSize, app.relatedFiles.reduce(0) { $0 + $1.size })
        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: profile.files, scope: .profile(profile))])
        expectEqual(plan.size, expectedProfileSize)
        expectEqual(plan.appCount, 0)

        var running = fixture.uninstaller
        running.isRunning = { $0.bundleID == "com.google.Chrome" }
        expectEqual(await running.remove(plan).movedRelatedFiles, 0)
        let report = await fixture.uninstaller.remove(plan)

        expect(report.profileOnly)
        expectEqual(report.movedApps, 0)
        expectEqual(report.movedRelatedFiles, 2)
        expect(report.failures.isEmpty)
        for kept in [appURL, other, otherCache, system, localState] {
            expect(FileManager.default.fileExists(atPath: kept.path))
        }
        expect(!FileManager.default.fileExists(atPath: target.path))
        expect(!FileManager.default.fileExists(atPath: targetCache.path))
        expectEqual(try Data(contentsOf: localState), profileList)
    }

    func testRejectsChangedProfileCache() async throws {
        _ = try fixture.createApp("Google Chrome", id: "com.google.Chrome")
        let preferences = try fixture.createItem("Application Support/Google/Chrome/Default/Preferences")
        let cacheFile = try fixture.createItem("Caches/Google/Chrome/Default/cache")
        let app = try fixture.scanApp()
        guard let profile = app.chromeProfiles.first else { throw CocoaError(.fileReadNoSuchFile) }
        let cache = cacheFile.deletingLastPathComponent()
        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: profile.files, scope: .profile(profile))])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cache.path)
        let blocked = await fixture.uninstaller.remove(plan)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cache.path)
        expectEqual(blocked.movedRelatedFiles, 0)
        expectEqual(blocked.failures.count, 1)

        let redirected = fixture.root.appendingPathComponent("Replacement")
        try FileManager.default.moveItem(at: cache, to: redirected)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: redirected)

        let report = await fixture.uninstaller.remove(plan)
        expectEqual(report.movedApps, 0)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: preferences.path))
        expect(FileManager.default.fileExists(atPath: redirected.appendingPathComponent("cache").path))
    }

    func testKeepsAmbiguousNameMatch() async throws {
        _ = try fixture.createApp("Example", id: "com.example.app")
        let support = try fixture.createItem("Application Support/Example/data")
        let app = try fixture.scanApp()
        expectEqual(app.relatedFiles.map(\.kind), [.namedSupport])
        _ = try fixture.createApp("Vendor/Example", id: "com.other.app", user: true)
        expect(fixture.inventory.scan(runningBundleIDs: []).allSatisfy { $0.relatedFiles.isEmpty })

        let report = await fixture.uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)]))
        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: support.path))
    }

    func testKeepsSharedHelperCache() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let helperID = "com.example.app.helper"
        try fixture.writeBundleInfo(at: appURL.appendingPathComponent("Contents/Frameworks/Helper.app"),
                                    name: "Helper", id: helperID)
        let cache = try fixture.createItem("C/\(helperID)", under: fixture.root)
        let app = try fixture.scanApp()
        expectEqual(app.relatedFiles.map(\.url.path), [cache.path])
        _ = try fixture.createApp("Helper", id: helperID, user: true)
        expect(fixture.inventory.scan(runningBundleIDs: []).allSatisfy { $0.relatedFiles.isEmpty })

        let report = await fixture.uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)]))
        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: cache.path))
    }

    func testKeepsAppWhenHelperIsRunning() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let helperID = "com.example.app.helper"
        try fixture.writeBundleInfo(at: appURL.appendingPathComponent("Contents/Frameworks/Helper.app"),
                                    name: "Helper", id: helperID)
        let cache = try fixture.createItem("C/\(helperID)", under: fixture.root)
        let apps = fixture.inventory.scan(runningBundleIDs: [helperID])
        expect(apps.first?.isRunning == true)
        let app = try fixture.scanApp()

        var uninstaller = fixture.uninstaller
        uninstaller.isRunning = { $0.embeddedIDs.contains(helperID) }
        uninstaller.requestQuit = { _ in }
        let report = await uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)]))
        expect(report.movedApps == 0 && report.movedRelatedFiles == 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: appURL.path))
        expect(FileManager.default.fileExists(atPath: cache.path))
    }

    func testQuitsRunningAppBeforeMovingFiles() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let running = try fixture.createItem("running", under: fixture.root)
        let app = try fixture.scanApp()
        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)])

        var uninstaller = fixture.uninstaller
        uninstaller.isRunning = { _ in FileManager.default.fileExists(atPath: running.path) }
        uninstaller.requestQuit = { app in
            expectEqual(app.url.path, appURL.path)
            expect(FileManager.default.fileExists(atPath: appURL.path))
            expect(FileManager.default.fileExists(atPath: cache.path))
            try? FileManager.default.removeItem(at: running)
        }
        let report = await uninstaller.remove(plan)

        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 1)
        expect(report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: running.path))
        expect(!FileManager.default.fileExists(atPath: appURL.path))
        expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    func testScopesRunningAppToBundle() {
        let folder = fixture.applications
        let target = folder.appendingPathComponent("Example.app")
        let other = folder.appendingPathComponent("Copy.app")
        let lookalike = folder.appendingPathComponent("Example.app backup")
        expect(RunningApplications.belongs(to: target, location: target))
        expect(RunningApplications.belongs(to: target, location: target.appendingPathComponent("Contents/Helper.app")))
        expect(!RunningApplications.belongs(to: target, location: other))
        expect(!RunningApplications.belongs(to: target, location: lookalike))
    }

    func testRecognizesQuickLookExtension() throws {
        let target = try fixture.createApp("Example", id: "com.example.app")
        let other = try fixture.createApp("Other", id: "com.example.other")
        let contents = target.appendingPathComponent("Contents/PlugIns/Preview.appex/Contents")
        let executable = try fixture.createItem("MacOS/Preview", under: contents)
        let otherExecutable = try fixture.createItem("MacOS/Other", under: contents)
        let info = contents.appendingPathComponent("Info.plist")
        func writePoint(_ point: String, executableName: String? = "Preview") throws {
            var plist: [String: Any] = [
                "NSExtension": ["NSExtensionPointIdentifier": point]
            ]
            plist["CFBundleExecutable"] = executableName
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info)
        }

        try writePoint("com.apple.quicklook.preview")
        expect(RunningApplications.isQuickLookExecutable(executable, in: target))
        expect(!RunningApplications.isQuickLookExecutable(executable, in: other))
        expect(!RunningApplications.isQuickLookExecutable(otherExecutable, in: target))
        try writePoint("com.apple.quicklook.thumbnail", executableName: nil)
        expect(RunningApplications.isQuickLookExecutable(executable, in: target))
        try writePoint("com.apple.share-services")
        expect(!RunningApplications.isQuickLookExecutable(executable, in: target))
    }

    func testRetainsDataInUse() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let app = try fixture.scanApp()
        var uninstaller = fixture.uninstaller
        uninstaller.isRelatedDataInUse = { _ in true }
        let report = await uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)]))

        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 0)
        expect(report.failures.first?.contains("still in use") == true)
        expect(!FileManager.default.fileExists(atPath: appURL.path))
        expect(FileManager.default.fileExists(atPath: cache.path))
    }

    func testListsEligibleAppsAndFindsOnlyExactRelatedPaths() throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let settings = try fixture.createItem("Preferences/com.example.app.plist")
        _ = try fixture.createItem("Caches/com.example.app.helper")
        _ = try fixture.createApp("Apple", id: "com.apple.example")
        _ = try fixture.createApp("MacZestKit", id: ApplicationInventory.ownBundleID)
        _ = try fixture.createApp("MacZestKit Dev", id: ApplicationInventory.ownBundleID + ".dev")
        try FileManager.default.createSymbolicLink(
            at: fixture.applications.appendingPathComponent("Alias.app"), withDestinationURL: appURL
        )

        let apps = fixture.inventory.scan(runningBundleIDs: ["com.example.app"])

        expectEqual(apps.map(\.name), ["Example"])
        expect(apps.first?.isRunning == true)
        expectEqual(apps.first?.relatedFiles.map { $0.url.path }, [cache.path, settings.path])
        expectEqual(apps.first?.relatedFiles.filter { $0.kind == .cache }.map(\.url.path), [cache.path])
    }

    func testMovesOnlyConfirmedItems() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let settings = try fixture.createItem("Preferences/com.example.app.plist")
        let app = try fixture.scanApp()
        let report = await fixture.uninstaller.remove(
            RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles.filter { $0.kind == .cache })])
        )

        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 1)
        expect(report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: appURL.path))
        expect(!FileManager.default.fileExists(atPath: cache.path))
        expect(FileManager.default.fileExists(atPath: settings.path))
    }

    func testApplicationSelectionModes() throws {
        _ = try fixture.createApp("Example", id: "com.example.app")
        _ = try fixture.createItem("Caches/com.example.app")
        _ = try fixture.createItem("Preferences/com.example.app.plist")
        let app = try fixture.scanApp()
        guard let cache = app.relatedFiles.first(where: { $0.kind == .cache }),
              let preferences = app.relatedFiles.first(where: { $0.kind == .preferences }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        var selection = ApplicationSelection()
        expectEqual(selection.coverage, .none)
        expect(selection.removalItem(for: app) == nil)

        selection.set(cache, selected: true)
        expectEqual(selection.coverage, .filesOnly)
        expectEqual(selection.removalItem(for: app)?.size, cache.size)
        expectEqual(selection.removalItem(for: app)?.removesApp, false)

        selection.toggleApplication(app)
        expectEqual(selection.coverage, .application)
        expectEqual(selection.removalItem(for: app)?.size, app.totalSize)
        expect(selection.contains(cache) && selection.contains(preferences))

        selection.set(preferences, selected: false)
        expectEqual(selection.removalItem(for: app)?.relatedFiles.map(\.id), [cache.id])
        expectEqual(selection.removalItem(for: app)?.removesApp, true)

        selection.toggleApplication(app)
        expectEqual(selection.coverage, .none)
        expect(selection.removalItem(for: app) == nil)
    }

    func testClearsFilesWithoutUninstalling() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let settings = try fixture.createItem("Preferences/com.example.app.plist")
        let running = try fixture.createItem("running", under: fixture.root)
        let app = try fixture.scanApp()
        guard let scannedCache = app.relatedFiles.first(where: { $0.kind == .cache }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        var selection = ApplicationSelection()
        selection.set(scannedCache, selected: true)
        guard let selected = selection.removalItem(for: app) else { throw CocoaError(.fileNoSuchFile) }
        let plan = RemovalPlan(items: [selected])
        expectEqual(plan.appCount, 0)
        expect(!plan.profileOnly)
        expectEqual(plan.size, scannedCache.size)

        var uninstaller = fixture.uninstaller
        uninstaller.isRunning = { _ in FileManager.default.fileExists(atPath: running.path) }
        let heldCache = fixture.root.appendingPathComponent("HeldCache")
        try FileManager.default.moveItem(at: cache, to: heldCache)
        uninstaller.requestQuit = { _ in expect(false) }
        let stale = await uninstaller.remove(plan)
        expectEqual(stale.movedRelatedFiles, 0)
        expectEqual(stale.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: running.path))
        try FileManager.default.moveItem(at: heldCache, to: cache)
        uninstaller.requestQuit = { _ in
            expect(FileManager.default.fileExists(atPath: cache.path))
            try? FileManager.default.removeItem(at: running)
        }
        let report = await uninstaller.remove(plan)

        expectEqual(report.movedApps, 0)
        expectEqual(report.movedRelatedFiles, 1)
        expect(!report.profileOnly && report.failures.isEmpty)
        expect(!FileManager.default.fileExists(atPath: running.path))
        expect(!FileManager.default.fileExists(atPath: cache.path))
        expect(FileManager.default.fileExists(atPath: settings.path))
        expect(FileManager.default.fileExists(atPath: appURL.path))
    }

    func testKeepsSupportFilesWhenAnotherCopyAppearsAfterScan() async throws {
        _ = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let app = try fixture.scanApp()
        let copy = try fixture.createApp("Vendor/Copy", id: "com.example.app", user: true)
        expect(fixture.inventory.scan(runningBundleIDs: []).allSatisfy { $0.sharesSupportFiles && $0.relatedFiles.isEmpty })

        let report = await fixture.uninstaller.remove(
            RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)])
        )

        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: cache.path))
        expect(FileManager.default.fileExists(atPath: copy.path))
    }

    func testRefusesAppReplacedAfterScan() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let app = try fixture.scanApp()
        try FileManager.default.moveItem(at: appURL, to: fixture.root.appendingPathComponent("Original.app"))
        _ = try fixture.createApp("Example", id: "com.example.app")

        let report = await fixture.uninstaller.remove(RemovalPlan(items: [.init(app: app, relatedFiles: [])]))

        expectEqual(report.movedApps, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: appURL.path))
    }

    func testKeepsRelatedFilesWhenAppIsRunningOrCannotBeMoved() async throws {
        let appURL = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let app = try fixture.scanApp()
        let plan = RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)])
        var uninstaller = fixture.uninstaller
        uninstaller.isRunning = { _ in true }
        uninstaller.requestQuit = { _ in }
        let stillRunning = await uninstaller.remove(plan)
        expectEqual(stillRunning.movedApps, 0)
        expectEqual(stillRunning.movedRelatedFiles, 0)
        expect(stillRunning.failures.first?.contains("still running") == true)

        uninstaller.isRunning = { _ in false }
        uninstaller.moveToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
        let report = await uninstaller.remove(plan)

        expectEqual(report.movedApps, 0)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: appURL.path))
        expect(FileManager.default.fileExists(atPath: cache.path))
    }

    func testRefusesRelatedFileRedirectedAfterScan() async throws {
        _ = try fixture.createApp("Example", id: "com.example.app")
        let cache = try fixture.createItem("Caches/com.example.app")
        let app = try fixture.scanApp()
        let destination = fixture.root.appendingPathComponent("Other Caches", isDirectory: true)
        let caches = cache.deletingLastPathComponent()
        try FileManager.default.moveItem(at: caches, to: destination)
        try FileManager.default.createSymbolicLink(at: caches, withDestinationURL: destination)

        let report = await fixture.uninstaller.remove(
            RemovalPlan(items: [.init(app: app, relatedFiles: app.relatedFiles)])
        )

        expectEqual(report.movedApps, 1)
        expectEqual(report.movedRelatedFiles, 0)
        expectEqual(report.failures.count, 1)
        expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent(cache.lastPathComponent).path))
    }

    func testDiskSpaceCalculationAndStartupVolume() throws {
        let normal = DiskSpaceInfo(name: "Macintosh HD", totalBytes: 1_000, availableBytes: 250)
        expectEqual(normal.usedBytes, 750)
        expect(abs(normal.usedFraction - 0.75) < 0.0001)
        expect(abs(normal.freeFraction - 0.25) < 0.0001)
        expectEqual(normal.freePercent, 25)
        expect(!normal.isNearlyFull)

        let nearlyFull = DiskSpaceInfo(name: "Macintosh HD", totalBytes: 1_000, availableBytes: 50)
        expectEqual(nearlyFull.usedBytes, 950)
        expect(abs(nearlyFull.freeFraction - 0.05) < 0.0001)
        expectEqual(nearlyFull.freePercent, 5)
        expect(nearlyFull.isNearlyFull)

        let clampedOver = DiskSpaceInfo(name: "Disk", totalBytes: 100, availableBytes: 200)
        expectEqual(clampedOver.usedBytes, 0)
        expectEqual(clampedOver.usedFraction, 0)
        expectEqual(clampedOver.freeFraction, 1)
        expectEqual(clampedOver.freePercent, 100)

        let zeroTotal = DiskSpaceInfo(name: "Disk", totalBytes: 0, availableBytes: 0)
        expectEqual(zeroTotal.usedFraction, 0)
        expectEqual(zeroTotal.freeFraction, 0)
        expectEqual(zeroTotal.freePercent, 0)

        let storageService = SystemStorageService.current
        let startup = storageService.diskSpace()
        let repeatedStartup = storageService.diskSpace()
        expect(startup != nil)
        expect(repeatedStartup != nil)
        if let startup {
            expect(!startup.name.isEmpty)
            expect(startup.totalBytes > 0)
            expect(startup.availableBytes >= 0)
            expect(startup.availableBytes <= startup.totalBytes)
            expect((0...100).contains(startup.freePercent))
        }
        if let repeatedStartup {
            expect(!repeatedStartup.name.isEmpty)
            expect(repeatedStartup.totalBytes > 0)
            expect(repeatedStartup.availableBytes >= 0)
            expect(repeatedStartup.availableBytes <= repeatedStartup.totalBytes)
            expect((0...100).contains(repeatedStartup.freePercent))
        }

        let missingVolume = SystemStorageService(
            volumeURL: fixture.root.appendingPathComponent("NonexistentVolume", isDirectory: true)
        )
        expectEqual(missingVolume.diskSpace(), nil)
    }

    func testTrashDiscoverySizeAndSignature() throws {
        let storageHome = fixture.root.appendingPathComponent("StorageHome", isDirectory: true)
        let primaryTrash = storageHome.appendingPathComponent(".Trash", isDirectory: true)
        let volumes = fixture.root.appendingPathComponent("Volumes", isDirectory: true)
        let startupLink = volumes.appendingPathComponent("Macintosh HD", isDirectory: true)
        let externalVolume = volumes.appendingPathComponent("ExternalDrive", isDirectory: true)
        let uid: uid_t = 501
        let externalTrash = externalVolume.appendingPathComponent(".Trashes/\(uid)", isDirectory: true)
        let outsideTarget = fixture.root.appendingPathComponent("OutsideTarget", isDirectory: true)

        try FileManager.default.createDirectory(at: primaryTrash, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalTrash, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideTarget, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: startupLink, withDestinationURL: externalVolume)

        let largeOutsideFile = outsideTarget.appendingPathComponent("big.bin")
        try Data(repeating: 7, count: 65_536).write(to: largeOutsideFile)
        let symlinkInTrash = primaryTrash.appendingPathComponent("LinkedBigFile")
        try FileManager.default.createSymbolicLink(at: symlinkInTrash, withDestinationURL: largeOutsideFile)

        let trashFile = primaryTrash.appendingPathComponent("note.txt")
        try Data(repeating: 1, count: 4_096).write(to: trashFile)
        try Data(repeating: 7, count: 4_096).write(to: primaryTrash.appendingPathComponent(".DS_Store"))
        let nestedDir = externalTrash.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 4_096).write(to: nestedDir.appendingPathComponent("item.dat"))

        let service = SystemStorageService(
            volumeURL: fixture.root,
            homeDirectory: storageHome,
            volumesDirectory: volumes,
            uid: uid
        )

        let dirs = service.trashDirectories()
        expectEqual(dirs.map(\.path), [primaryTrash.path, externalTrash.path])

        let status = service.trashStatus()
        guard case .available(let bytes, let itemCount) = status else {
            preconditionFailure("Expected available trash status, got \(status)")
        }
        expectEqual(itemCount, 3)
        expect(bytes > 0)
        expect(bytes < 65_536)

        let sigBefore = service.trashSignature()
        Thread.sleep(forTimeInterval: 0.02)
        try Data([9, 9]).write(to: primaryTrash.appendingPathComponent("added.txt"))
        let sigAfter = service.trashSignature()
        expect(sigBefore != sigAfter)
    }

    func testEmptyTrashRemovesItemsSafelyAndReportsFailures() throws {
        let storageHome = fixture.root.appendingPathComponent("EmptyHome", isDirectory: true)
        let primaryTrash = storageHome.appendingPathComponent(".Trash", isDirectory: true)
        let volumes = fixture.root.appendingPathComponent("EmptyVolumes", isDirectory: true)
        let outsideTarget = fixture.root.appendingPathComponent("PreservedOutside.txt")

        try FileManager.default.createDirectory(at: primaryTrash, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
        try Data([1, 2, 3, 4]).write(to: outsideTarget)

        let dsStore = primaryTrash.appendingPathComponent(".DS_Store")
        try Data(repeating: 5, count: 4_096).write(to: dsStore)
        try Data(repeating: 3, count: 4_096).write(to: primaryTrash.appendingPathComponent("trash-file.bin"))
        let nested = primaryTrash.appendingPathComponent("NestedDir", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 4_096).write(to: nested.appendingPathComponent("inner.bin"))
        try FileManager.default.createSymbolicLink(
            at: primaryTrash.appendingPathComponent("LinkToOutside"),
            withDestinationURL: outsideTarget
        )

        let service = SystemStorageService(
            volumeURL: fixture.root,
            homeDirectory: storageHome,
            volumesDirectory: volumes,
            uid: 501,
            unlockItem: { _ in }
        )

        let result = service.emptyTrash()
        expectEqual(result.failedCount, 0)
        expectEqual(result.removedCount, 3)
        expect(result.freedBytes > 0)
        expect(FileManager.default.fileExists(atPath: outsideTarget.path))
        expect(FileManager.default.fileExists(atPath: dsStore.path))
        let postEmptyStatus = service.trashStatus()
        expectEqual(postEmptyStatus, .available(bytes: 0, itemCount: 0))
        expect(!postEmptyStatus.hasItems)

        // Verify unlockItem is invoked on non-symlink removal failure and failures are counted,
        // while symlinks are never passed to unlockItem.
        let lockedFile = primaryTrash.appendingPathComponent("locked.txt")
        try Data([5, 6, 7]).write(to: lockedFile)
        try FileManager.default.createSymbolicLink(
            at: primaryTrash.appendingPathComponent("locked-link"),
            withDestinationURL: outsideTarget
        )

        let unlockedPaths = UnlockedRecorder()
        let failingService = SystemStorageService(
            volumeURL: fixture.root,
            homeDirectory: storageHome,
            volumesDirectory: volumes,
            uid: 501,
            unlockItem: { url in unlockedPaths.record(url.lastPathComponent) }
        )

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: primaryTrash.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: primaryTrash.path) }

        let failureResult = failingService.emptyTrash()
        expectEqual(failureResult.failedCount, 2)
        expectEqual(failureResult.removedCount, 0)
        expectEqual(failureResult.freedBytes, 0)
        expectEqual(unlockedPaths.names, ["locked.txt"])
    }

    @MainActor
    func testEmptyTrashSoundServiceRespectsPreferencesAndFilePresence() throws {
        let soundFile = fixture.root.appendingPathComponent("empty-trash.aif")
        try Data([0, 1, 2, 3]).write(to: soundFile)

        var playedURLs: [URL] = []
        let enabledService = SystemSoundService(
            soundURL: soundFile,
            isUIAudioEnabled: { true },
            playSoundFile: { url in
                playedURLs.append(url)
                return true
            }
        )
        expect(enabledService.playEmptyTrash())
        expectEqual(playedURLs, [soundFile])

        playedURLs.removeAll()
        let disabledService = SystemSoundService(
            soundURL: soundFile,
            isUIAudioEnabled: { false },
            playSoundFile: { url in
                playedURLs.append(url)
                return true
            }
        )
        expect(!disabledService.playEmptyTrash())
        expectEqual(playedURLs, [])

        let missingFile = fixture.root.appendingPathComponent("missing.aif")
        let missingService = SystemSoundService(
            soundURL: missingFile,
            isUIAudioEnabled: { true },
            playSoundFile: { url in
                playedURLs.append(url)
                return true
            }
        )
        expect(!missingService.playEmptyTrash())
        expectEqual(playedURLs, [])
    }

    func testTrashNeedsAccessWhenUnreadable() throws {
        let storageHome = fixture.root.appendingPathComponent("RestrictedHome", isDirectory: true)
        let primaryTrash = storageHome.appendingPathComponent(".Trash", isDirectory: true)
        let volumes = fixture.root.appendingPathComponent("RestrictedVolumes", isDirectory: true)

        try FileManager.default.createDirectory(at: primaryTrash, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: primaryTrash.appendingPathComponent("secret.txt"))

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: primaryTrash.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: primaryTrash.path) }

        let service = SystemStorageService(
            volumeURL: fixture.root,
            homeDirectory: storageHome,
            volumesDirectory: volumes,
            uid: 501
        )

        let status = service.trashStatus()
        expectEqual(status, .needsAccess)
        expect(!status.hasItems)
    }
}

private final class UnlockedRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ name: String) {
        lock.lock()
        recorded.append(name)
        lock.unlock()
    }
}

private struct Fixture {
    let root: URL
    let applications: URL
    let userApplications: URL
    let library: URL
    let trash: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        applications = root.appendingPathComponent("Applications", isDirectory: true)
        userApplications = root.appendingPathComponent("User Applications", isDirectory: true)
        library = root.appendingPathComponent("Library", isDirectory: true)
        trash = root.appendingPathComponent("Trash", isDirectory: true)
        for folder in [applications, userApplications, library, trash] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    var inventory: ApplicationInventory {
        ApplicationInventory(applicationFolders: [applications, userApplications], library: library,
                             darwinCache: root.appendingPathComponent("C"))
    }

    var uninstaller: ApplicationUninstaller {
        ApplicationUninstaller(inventory: inventory, moveToTrash: { [trash] url in
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(UUID().uuidString))
        }, isRunning: { _ in false }, isRelatedDataInUse: { _ in false }, hasUnresolvedCopy: { _ in false })
    }

    func scanApp() throws -> InstalledApplication {
        guard let app = inventory.scan(runningBundleIDs: []).first else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return app
    }

    func createApp(_ name: String, id: String, user: Bool = false) throws -> URL {
        let app = (user ? userApplications : applications).appendingPathComponent("\(name).app", isDirectory: true)
        try writeBundleInfo(at: app, name: app.deletingPathExtension().lastPathComponent, id: id)
        return app
    }

    func writeBundleInfo(at app: URL, name: String, id: String) throws {
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL"],
            format: .xml, options: 0
        )
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    func createItem(_ path: String, under folder: URL? = nil) throws -> URL {
        let url = (folder ?? library).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: url)
        return url
    }
}


private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "Assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "Line \(line): expected \(expected), got \(actual)")
}
