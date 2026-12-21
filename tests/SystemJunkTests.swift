import Darwin
import Foundation

struct SystemJunkTests {
    private let fixture: JunkFixture

    static func runAll() throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("System Junk categories follow expected order, metadata, and defaults", { $0.testCategoryOrderMetadataAndDefaults() }),
            ("System Junk computes selection state, search filtering, and clean plan metrics", { try $0.testCategorySelectionStateFilteringAndPlanMetrics() }),
            ("System Junk checks protected names and running app caches", { $0.testProtectedAndRunningAppMatching() }),
            ("System Junk enforces allowlist, symlinks, and protected names", { try $0.testSafetyAllowlistSymlinksAndProtectedItems() }),
            ("System Junk scans all 8 categories, excludes invalid entries, and sorts by size", { try $0.testScansAllEightCategoriesAndSortsDescending() }),
            ("System Junk discovers sandboxed container caches and Electron/Chromium caches safely", { try $0.testAppCachesContainersAndChromiumDiscovery() }),
            ("System Junk filters temporary files by age and running app status", { try $0.testTemporaryFilesAgeAndSafety() }),
            ("System Junk reports incomplete scans on unreadable folders without failing on missing optional roots", { try $0.testIncompleteScanReporting() }),
            ("System Junk cleans safely with TOCTOU checks, Trash unlock retry, and error counts", { try $0.testCleanTOCTOUUnlockRetryAndFailureReporting() })
        ]

        for (name, test) in tests {
            let fixture = try JunkFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testCategoryOrderMetadataAndDefaults() {
        expectEqual(
            JunkCategoryID.allCases,
            [
                .userCaches,
                .logs,
                .developerCaches,
                .mlModelCaches,
                .xcodeJunk,
                .mailAttachments,
                .temporaryFiles,
                .trash
            ]
        )
        expectEqual(JunkCategoryID.userCaches.title, "Cache Files")
        expectEqual(JunkCategoryID.logs.title, "User Log Files")
        expectEqual(JunkCategoryID.temporaryFiles.title, "Temporary Files")

        for category in JunkCategoryID.allCases {
            expect(!category.title.isEmpty)
            expect(!category.detail.isEmpty)
            expect(!category.symbol.isEmpty)
            if category != .temporaryFiles {
                expect(!category.relativeRoots.isEmpty)
            }
        }

        expectEqual(JunkCategoryID.userCaches.defaultSelected, true)
        expectEqual(JunkCategoryID.logs.defaultSelected, true)
        expectEqual(JunkCategoryID.developerCaches.defaultSelected, false)
        expectEqual(JunkCategoryID.mlModelCaches.defaultSelected, false)
        expectEqual(JunkCategoryID.xcodeJunk.defaultSelected, true)
        expectEqual(JunkCategoryID.mailAttachments.defaultSelected, false)
        expectEqual(JunkCategoryID.temporaryFiles.defaultSelected, false)
        expectEqual(JunkCategoryID.trash.defaultSelected, true)
    }

    func testCategorySelectionStateFilteringAndPlanMetrics() throws {
        let emptyCategory = JunkCategory(id: .userCaches, items: [])
        expectEqual(emptyCategory.totalSize, 0)
        expectEqual(emptyCategory.selectedSize, 0)
        expectEqual(emptyCategory.selectedCount, 0)
        expectEqual(emptyCategory.hasInUseItems, false)
        expectEqual(emptyCategory.selectionState, .none)
        expect(emptyCategory.filteredItems(matching: "foo").isEmpty)

        let alphaURL = try fixture.createFile("Library/Caches/com.oldvendor.alpha/data.bin", bytes: 4_096)
        let betaURL = try fixture.createFile("Library/Logs/com.legacy.beta.log", bytes: 2_048)
        let gammaURL = try fixture.createFile(".Trash/com.removed.gamma.dmg", bytes: 1_024)

        guard let alphaID = FileIdentity(alphaURL),
              let betaID = FileIdentity(betaURL),
              let gammaID = FileIdentity(gammaURL) else {
            preconditionFailure("Expected valid FileIdentity for fixture files")
        }

        let alpha = JunkItem(url: alphaURL, name: "com.oldvendor.alpha", size: 4_096, identity: alphaID, isInUse: false, isSelected: true)
        let beta = JunkItem(url: betaURL, name: "com.legacy.beta.log", size: 2_048, identity: betaID, isInUse: true, isSelected: false)
        let gamma = JunkItem(url: gammaURL, name: "com.removed.gamma.dmg", size: 1_024, identity: gammaID, isInUse: false, isSelected: true)

        let mixed = JunkCategory(id: .userCaches, items: [alpha, beta, gamma])
        expectEqual(mixed.totalSize, 7_168)
        expectEqual(mixed.selectedSize, 5_120)
        expectEqual(mixed.selectedCount, 2)
        expectEqual(mixed.hasInUseItems, true)
        expectEqual(mixed.selectionState, .mixed)

        let allSelected = JunkCategory(id: .logs, items: [alpha, gamma])
        expectEqual(allSelected.selectionState, .all)

        let noneSelected = JunkCategory(id: .mlModelCaches, items: [beta])
        expectEqual(noneSelected.selectionState, .none)

        // Filtering by name, path segment, case-insensitively, and blank/whitespace query.
        expectEqual(mixed.filteredItems(matching: "   \n ").map(\.name), ["com.oldvendor.alpha", "com.legacy.beta.log", "com.removed.gamma.dmg"])
        expectEqual(mixed.filteredItems(matching: "OLDVENDOR").map(\.name), ["com.oldvendor.alpha"])
        expectEqual(mixed.filteredItems(matching: "  Logs  ").map(\.name), ["com.legacy.beta.log"])
        expectEqual(mixed.filteredItems(matching: ".Trash").map(\.name), ["com.removed.gamma.dmg"])
        expect(mixed.filteredItems(matching: "nonexistent-app").isEmpty)

        let plan = JunkCleanPlan(items: [alpha, beta], trashItemCount: 1)
        expectEqual(plan.itemCount, 2)
        expectEqual(plan.totalSize, 6_144)
        expectEqual(plan.trashItemCount, 1)
        expectEqual(plan.inUseItemCount, 1)
    }

    func testProtectedAndRunningAppMatching() {
        let running: Set<String> = ["com.google.chrome", "google chrome", "discord", ""]
        expect(SystemJunkService.isUsedByRunningApp(name: "com.google.Chrome", runningIdentifiers: running))
        expect(SystemJunkService.isUsedByRunningApp(name: "com.google.Chrome.helper", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "com.google.Chromecast", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "Homebrew", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "", runningIdentifiers: running))

        expect(SystemJunkService.isPathUsedByRunningApp(ownerComponents: ["Google", "Chrome", "Default"], runningIdentifiers: running))
        expect(SystemJunkService.isPathUsedByRunningApp(ownerComponents: ["discord"], runningIdentifiers: running))
        expect(!SystemJunkService.isPathUsedByRunningApp(ownerComponents: ["Slack"], runningIdentifiers: running))

        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/CloudKit")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.apple.AKD")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.1password.1password")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/my-AuthService")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.app.AuthService")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/login.keychain-db")))

        expect(!SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.apple.amsaccountsd")))
        expect(!SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.apple.appleaccountd")))
        expect(!SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.apple.AuthenticationServicesCore.AuthenticationServicesAgent")))
        expect(!SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.example.NormalApp")))
    }

    func testSafetyAllowlistSymlinksAndProtectedItems() throws {
        let service = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: [fixture.tempT, fixture.tempC]
        )

        for category in JunkCategoryID.allCases {
            for root in category.relativeRoots {
                expect(SystemJunkService.allowedRoots.contains(root))
                expect(!service.isDeletable(fixture.home.appendingPathComponent(root)))
            }
        }
        expect(!service.isDeletable(fixture.tempT))
        expect(!service.isDeletable(fixture.tempC))

        let blockedPaths = [
            "Library/Application Support/Google/Chrome/Default",
            "Library/Application Support/Google/Chrome/Default/CacheStorage",
            "Library/Application Support/Firefox/Profiles",
            "Library/Application Support/com.oldvendor.app",
            "Library/Preferences/com.oldvendor.app.plist",
            "Library/Mail/V10",
            "Library/Keychains/login.keychain-db",
            "Library/Cookies/Cookies.binarycookies",
            "Library/Containers/com.apple.Safari",
            "Library/Containers/com.apple.Safari/Data/Library/Caches",
            "Library/Containers/com.example.app/Data/Library/Preferences/prefs.plist",
            "Documents/thesis.docx",
            "Library/Caches/../Application Support/Google",
            "Library/Caches/CloudKit",
            "Library/Caches/com.apple.akd",
            "Library/Caches/com.1password.1password",
            "Library/Caches/com.app.AuthService"
        ]
        for relativePath in blockedPaths {
            expect(!service.isDeletable(fixture.home.appendingPathComponent(relativePath)))
        }

        // Symlinks on disk are always rejected by isDeletable.
        _ = try fixture.createDirectory("Library/Caches")
        _ = try fixture.createDirectory(".Trash")
        let cacheSymlink = fixture.home.appendingPathComponent("Library/Caches/SymlinkCache")
        let trashSymlink = fixture.home.appendingPathComponent(".Trash/SymlinkTrash")
        try FileManager.default.createSymbolicLink(at: cacheSymlink, withDestinationURL: fixture.root)
        try FileManager.default.createSymbolicLink(at: trashSymlink, withDestinationURL: fixture.root)
        expect(!service.isDeletable(cacheSymlink))
        expect(!service.isDeletable(trashSymlink))

        // Valid targets & Trash bypass of protectedWords.
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Caches/com.google.Chrome")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Caches/Homebrew")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Caches/com.apple.amsaccountsd")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Containers/com.example.app/Data/Library/Caches/CacheData")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Application Support/discord/Cache")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage")))
        expect(service.isDeletable(fixture.tempT.appendingPathComponent("old-temp.bin")))
        expect(!service.isDeletable(fixture.tempT.appendingPathComponent("nested/deep.bin")))
        expect(!service.isDeletable(fixture.tempT.appendingPathComponent("auth-token.tmp")))
        expect(service.isDeletable(fixture.home.appendingPathComponent(".Trash/old.dmg")))
        expect(service.isDeletable(fixture.home.appendingPathComponent(".Trash/passwords-backup.txt")))
    }

    func testScansAllEightCategoriesAndSortsDescending() throws {
        // 1. User Caches (running vs non-running + subdirectory name pairing + tie-breaking + excluded entries + App Caches)
        _ = try fixture.createFile("Library/Caches/com.google.Chrome/cache.bin", bytes: 8_192)
        _ = try fixture.createFile("Library/Caches/com.google.Chrome.helper/helper.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/Google/Chrome/sub.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/com.google.Chromecast/cast.bin", bytes: 16_384)
        _ = try fixture.createFile("Library/Caches/BetaCache/a.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/AlphaCache/a.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/CloudKit/sync.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/com.apple.amsaccountsd/cache.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/.DS_Store", bytes: 1_024)
        _ = try fixture.createFile("Library/Caches/zero-byte.bin", bytes: 0)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent("Library/Caches/SymlinkedCache"),
            withDestinationURL: fixture.home
        )

        // 2. App Caches
        _ = try fixture.createFile("Library/Containers/com.example.reader/Data/Library/Caches/render.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Slack/Cache/blob.bin", bytes: 8_192)
        // 3. Logs
        _ = try fixture.createFile("Library/Logs/app.log", bytes: 4_096)
        // 4. Developer Caches (expanded roots)
        _ = try fixture.createFile(".npm/_cacache/index-v5", bytes: 4_096)
        _ = try fixture.createFile("Library/pnpm/store/v3.bin", bytes: 4_096)
        _ = try fixture.createFile(".pnpm-store/v3-dot.bin", bytes: 4_096)
        _ = try fixture.createFile(".cache/uv/wheels.bin", bytes: 4_096)
        _ = try fixture.createFile(".bun/install/cache/pkg.bin", bytes: 4_096)
        _ = try fixture.createFile(".cargo/registry/cache/crate.bin", bytes: 4_096)
        _ = try fixture.createFile(".yarn/berry/cache/zip.bin", bytes: 4_096)
        _ = try fixture.createFile(".gradle/caches/modules.bin", bytes: 8_192)
        _ = try fixture.createFile(".gradle/wrapper/dists/gradle.zip", bytes: 4_096)
        // 5. ML Model Caches
        _ = try fixture.createFile(".cache/huggingface/model.safetensors", bytes: 12_288)
        _ = try fixture.createFile(".cache/torch/weights.pt", bytes: 4_096)
        // 6. Xcode Junk (expanded roots)
        _ = try fixture.createFile("Library/Developer/Xcode/DerivedData/MyApp/build.db", bytes: 8_192)
        _ = try fixture.createFile("Library/Developer/Xcode/iOS DeviceSupport/17.0/symbols", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/Xcode/watchOS DeviceSupport/10.0/symbols", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/Xcode/tvOS DeviceSupport/17.0/symbols", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/Xcode/visionOS DeviceSupport/2.0/symbols", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/Xcode/UserData/Previews/Simulator/preview.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/CoreSimulator/Caches/dyld.bin", bytes: 4_096)
        // 7. Mail Attachments
        _ = try fixture.createFile("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/invoice.pdf", bytes: 4_096)
        // 8. Temporary Files (aged)
        let nowDate = Date()
        let oldDate = nowDate.addingTimeInterval(-10 * 86_400)
        let oldTemp = try fixture.createFile(at: fixture.tempT.appendingPathComponent("stale.tmp"), bytes: 4_096)
        try fixture.setTimestamps(oldTemp, date: oldDate)
        // 9. Trash
        _ = try fixture.createFile(".Trash/old-installer.dmg", bytes: 4_096)

        let service = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: [fixture.tempT, fixture.tempC],
            now: { nowDate }
        )
        let categories = service.scan(runningIdentifiers: ["com.google.chrome", "google chrome"])

        expectEqual(categories.map(\.id), JunkCategoryID.allCases)

        func category(_ id: JunkCategoryID) -> JunkCategory {
            guard let found = categories.first(where: { $0.id == id }) else {
                preconditionFailure("Missing category \(id)")
            }
            return found
        }

        let caches = category(.userCaches)
        expectEqual(
            caches.items.map(\.name),
            [
                "com.google.Chromecast",
                "com.google.Chrome",
                "Slack / Cache",
                "AlphaCache",
                "BetaCache",
                "com.apple.amsaccountsd",
                "com.example.reader — render.bin",
                "com.google.Chrome.helper",
                "Google"
            ]
        )
        expectEqual(caches.items.first { $0.name == "com.google.Chrome" }?.isInUse, true)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome" }?.isSelected, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome.helper" }?.isInUse, true)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome.helper" }?.isSelected, false)
        expectEqual(caches.items.first { $0.name == "Google" }?.isInUse, true)
        expectEqual(caches.items.first { $0.name == "Google" }?.isSelected, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chromecast" }?.isInUse, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chromecast" }?.isSelected, true)
        expectEqual(caches.items.first { $0.name == "com.apple.amsaccountsd" }?.isSelected, true)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome" }?.tag, "User Cache")
        expectEqual(caches.items.first { $0.name == "Slack / Cache" }?.tag, "App Cache")
        expectEqual(caches.items.first { $0.name == "Slack / Cache" }?.isSelected, true)
        expectEqual(caches.items.first { $0.name == "com.example.reader — render.bin" }?.tag, "App Cache")
        expectEqual(caches.items.first { $0.name == "com.example.reader — render.bin" }?.isSelected, true)
        expectEqual(caches.filteredItems(matching: "App Cache").map(\.name), ["Slack / Cache", "com.example.reader — render.bin"])
        expectEqual(caches.filteredItems(matching: "User Cache").count, 7)
        expectEqual(caches.selectionState, .mixed)

        expectEqual(category(.logs).items.map(\.name), ["app.log"])
        expectEqual(category(.logs).items.first?.tag, nil)
        expectEqual(category(.logs).items.first?.isSelected, true)

        expectEqual(
            Set(category(.developerCaches).items.map(\.name)),
            ["index-v5", "v3.bin", "v3-dot.bin", "wheels.bin", "pkg.bin", "crate.bin", "zip.bin", "modules.bin", "gradle.zip"]
        )
        expect(category(.developerCaches).items.allSatisfy { !$0.isSelected })

        expectEqual(category(.mlModelCaches).items.map(\.name), ["model.safetensors", "weights.pt"])
        expect(category(.mlModelCaches).items.allSatisfy { !$0.isSelected })

        expectEqual(
            Set(category(.xcodeJunk).items.map(\.name)),
            ["MyApp", "17.0", "10.0", "2.0", "Simulator", "dyld.bin"]
        )
        expect(category(.xcodeJunk).items.allSatisfy(\.isSelected))

        expectEqual(category(.mailAttachments).items.map(\.name), ["invoice.pdf"])
        expectEqual(category(.mailAttachments).items.first?.isSelected, false)

        expectEqual(category(.temporaryFiles).items.map(\.name), ["stale.tmp"])
        expectEqual(category(.temporaryFiles).items.first?.isSelected, false)

        expectEqual(category(.trash).items.map(\.name), ["old-installer.dmg"])
        expectEqual(category(.trash).items.first?.isSelected, true)
    }

    func testAppCachesContainersAndChromiumDiscovery() throws {
        // Sandboxed containers: running vs idle vs protected vs symlink
        _ = try fixture.createFile("Library/Containers/com.apple.Safari/Data/Library/Caches/WebKitCache.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Containers/com.example.Notes/Data/Library/Caches/Thumbnails/a.bin", bytes: 8_192)
        _ = try fixture.createFile("Library/Containers/com.example.Notes/Data/Library/Preferences/notes.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Containers/com.1password.1password/Data/Library/Caches/vault.bin", bytes: 4_096)

        // Electron/Chromium caches in Application Support
        _ = try fixture.createFile("Library/Application Support/discord/Cache/data_0", bytes: 16_384)
        _ = try fixture.createFile("Library/Application Support/Code/Code Cache/js/code.bin", bytes: 8_192)
        _ = try fixture.createFile("Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage/sw.bin", bytes: 12_288)
        _ = try fixture.createFile("Library/Application Support/Google/Chrome/Default/Service Worker/ScriptCache/sc.bin", bytes: 4_096)
        // Non-cache profiles & invalid CacheStorage outside Service Worker must be excluded
        _ = try fixture.createFile("Library/Application Support/Google/Chrome/Default/Bookmarks", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Google/Chrome/Default/CacheStorage/not-sw.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Code/User/settings.json", bytes: 4_096)

        let service = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: []
        )
        let categories = service.scan(runningIdentifiers: ["com.apple.safari", "google chrome", "discord"])
        let userCaches = categories.first { $0.id == .userCaches }!

        let names = Set(userCaches.items.map(\.name))
        expectEqual(names, [
            "com.apple.Safari — WebKitCache.bin",
            "com.example.Notes — Thumbnails",
            "discord / Cache",
            "Code / Code Cache",
            "Google / Chrome / Default / Service Worker / CacheStorage",
            "Google / Chrome / Default / Service Worker / ScriptCache"
        ])
        expect(userCaches.items.allSatisfy { $0.tag == "App Cache" })

        // Protected container excluded, profile files excluded, misplaced CacheStorage excluded
        expect(!userCaches.items.contains { $0.url.path.contains("1password") })
        expect(!userCaches.items.contains { $0.url.path.contains("Bookmarks") })
        expect(!userCaches.items.contains { $0.url.path.contains("settings.json") })
        expect(!userCaches.items.contains { $0.url.path.contains("not-sw.bin") })

        // Running apps marked in use and unselected
        let safariItem = userCaches.items.first { $0.name == "com.apple.Safari — WebKitCache.bin" }!
        expectEqual(safariItem.isInUse, true)
        expectEqual(safariItem.isSelected, false)

        let discordItem = userCaches.items.first { $0.name == "discord / Cache" }!
        expectEqual(discordItem.isInUse, true)
        expectEqual(discordItem.isSelected, false)

        let chromeSWItem = userCaches.items.first { $0.name == "Google / Chrome / Default / Service Worker / CacheStorage" }!
        expectEqual(chromeSWItem.isInUse, true)
        expectEqual(chromeSWItem.isSelected, false)

        // Idle apps remain selected
        let notesItem = userCaches.items.first { $0.name == "com.example.Notes — Thumbnails" }!
        expectEqual(notesItem.isInUse, false)
        expectEqual(notesItem.isSelected, true)

        let codeItem = userCaches.items.first { $0.name == "Code / Code Cache" }!
        expectEqual(codeItem.isInUse, false)
        expectEqual(codeItem.isSelected, true)
    }

    func testTemporaryFilesAgeAndSafety() throws {
        let nowDate = Date()
        let tenDaysAgo = nowDate.addingTimeInterval(-10 * 86_400)
        let twoDaysAgo = nowDate.addingTimeInterval(-2 * 86_400)

        // Old standalone file -> included
        let oldFile = try fixture.createFile(at: fixture.tempT.appendingPathComponent("old-build.tmp"), bytes: 8_192)
        try fixture.setTimestamps(oldFile, date: tenDaysAgo)

        // Old directory containing only old files -> included
        let oldDir = fixture.tempC.appendingPathComponent("com.example.OldApp", isDirectory: true)
        let oldNested = try fixture.createFile(at: oldDir.appendingPathComponent("chunk.bin"), bytes: 4_096)
        try fixture.setTimestamps(oldNested, date: tenDaysAgo)
        try fixture.setTimestamps(oldDir, date: tenDaysAgo)

        // Directory with old root timestamp, but a recently modified nested file -> excluded!
        let mixedDir = fixture.tempT.appendingPathComponent("active-dir", isDirectory: true)
        let freshNested = try fixture.createFile(at: mixedDir.appendingPathComponent("fresh.sock"), bytes: 4_096)
        try fixture.setTimestamps(freshNested, date: twoDaysAgo)
        try fixture.setTimestamps(mixedDir, date: tenDaysAgo)

        // Recent standalone file -> excluded
        let freshFile = try fixture.createFile(at: fixture.tempT.appendingPathComponent("recent.tmp"), bytes: 4_096)
        try fixture.setTimestamps(freshFile, date: twoDaysAgo)

        // Protected name -> excluded even if old
        let protectedOld = try fixture.createFile(at: fixture.tempT.appendingPathComponent("auth-session.tmp"), bytes: 4_096)
        try fixture.setTimestamps(protectedOld, date: tenDaysAgo)

        // Symlink -> excluded even if old
        let symlinkTemp = fixture.tempT.appendingPathComponent("symlink.tmp")
        try FileManager.default.createSymbolicLink(at: symlinkTemp, withDestinationURL: fixture.root)

        let service = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: [fixture.tempT, fixture.tempC],
            temporaryFileMinimumAgeDays: 7,
            now: { nowDate }
        )
        let categories = service.scan(runningIdentifiers: ["com.example.oldapp"])
        let tempCategory = categories.first { $0.id == .temporaryFiles }!

        expectEqual(Set(tempCategory.items.map(\.name)), ["old-build.tmp", "com.example.OldApp"])
        expect(tempCategory.items.allSatisfy { !$0.isSelected })
        expectEqual(tempCategory.items.first { $0.name == "com.example.OldApp" }?.isInUse, true)
        expectEqual(tempCategory.items.first { $0.name == "old-build.tmp" }?.isInUse, false)
    }

    func testIncompleteScanReporting() throws {
        // Optional roots that don't exist must NOT mark categories incomplete.
        _ = try fixture.createFile("Library/Caches/ok.bin", bytes: 4_096)
        let lockedMailRoot = try fixture.createDirectory("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        let lockedSubdir = try fixture.createDirectory("Library/Caches/LockedFolder")
        _ = try fixture.createFile("Library/Caches/LockedFolder/secret.bin", bytes: 4_096)

        chmod(lockedMailRoot.path, 0o000)
        chmod(lockedSubdir.path, 0o000)
        defer {
            chmod(lockedMailRoot.path, 0o755)
            chmod(lockedSubdir.path, 0o755)
        }

        let service = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: []
        )
        let categories = service.scan(runningIdentifiers: [])

        let mail = categories.first { $0.id == .mailAttachments }!
        expect(mail.items.isEmpty)
        expect(mail.isIncomplete)
        expectEqual(mail.unreadableCount, 1)

        let caches = categories.first { $0.id == .userCaches }!
        expectEqual(caches.items.map(\.name), ["ok.bin"])
        expect(caches.isIncomplete)
        expect(caches.unreadableCount >= 1)

        // Missing optional roots stay complete.
        let xcode = categories.first { $0.id == .xcodeJunk }!
        expect(!xcode.isIncomplete)
        expectEqual(xcode.unreadableCount, 0)
    }

    func testCleanTOCTOUUnlockRetryAndFailureReporting() throws {
        let normalCache = try fixture.createFile("Library/Caches/normal.cache", bytes: 4_096)
        let replacedCache = try fixture.createFile("Library/Caches/replaced.cache", bytes: 4_096)
        let lockedCache = try fixture.createFile("Library/Caches/locked.cache", bytes: 4_096)
        let lockedTrash = try fixture.createFile(".Trash/locked.dmg", bytes: 8_192)

        let scanner = SystemJunkService(homeDirectory: fixture.home, temporaryDirectories: [])
        let scanned = scanner.scan(runningIdentifiers: [])

        // Simulate TOCTOU replacement after scan.
        try FileManager.default.removeItem(at: replacedCache)
        try Data(repeating: 9, count: 4_096).write(to: replacedCache)

        let unlocked = JunkUnlockedRecorder()
        let lockedTrashAttempted = JunkUnlockedRecorder()
        let cleanService = SystemJunkService(
            homeDirectory: fixture.home,
            temporaryDirectories: [],
            unlockItem: { url in unlocked.record(url.lastPathComponent) },
            removeItem: { url in
                if url == lockedCache {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if url == lockedTrash && lockedTrashAttempted.names.isEmpty {
                    lockedTrashAttempted.record("first-fail")
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            }
        )

        let planItems = scanned.flatMap(\.items)
        let trashCount = scanned.first { $0.id == .trash }?.items.count ?? 0
        let plan = JunkCleanPlan(items: planItems, trashItemCount: trashCount)
        let report = cleanService.clean(plan)

        // normalCache + lockedTrash = 2 cleaned; replacedCache (TOCTOU) + lockedCache = 2 failed.
        expectEqual(report.cleanedCount, 2)
        expectEqual(report.cleanedTrashCount, 1)
        expectEqual(report.failedCount, 2)
        expect(report.freedBytes > 0)
        expect(!FileManager.default.fileExists(atPath: normalCache.path))
        expect(!FileManager.default.fileExists(atPath: lockedTrash.path))
        expect(FileManager.default.fileExists(atPath: replacedCache.path))
        expect(FileManager.default.fileExists(atPath: lockedCache.path))
        // Only Trash items invoke unlockItem; non-Trash locked items must never invoke unlockItem.
        expectEqual(unlocked.names, ["locked.dmg"])
    }
}

private final class JunkUnlockedRecorder: @unchecked Sendable {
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

private struct JunkFixture {
    let root: URL
    let home: URL
    let tempT: URL
    let tempC: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("MacZestKitJunkTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        tempT = root.appendingPathComponent("DarwinTemp/T", isDirectory: true)
        tempC = root.appendingPathComponent("DarwinTemp/C", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempT, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempC, withIntermediateDirectories: true)
    }

    @discardableResult
    func createDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func createFile(_ relativePath: String, bytes: Int) throws -> URL {
        try createFile(at: home.appendingPathComponent(relativePath), bytes: bytes)
    }

    @discardableResult
    func createFile(at url: URL, bytes: Int) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    func setTimestamps(_ url: URL, date: Date) throws {
        let sec = __darwin_time_t(date.timeIntervalSince1970)
        var times = (timeval(tv_sec: sec, tv_usec: 0), timeval(tv_sec: sec, tv_usec: 0))
        let rc = withUnsafePointer(to: &times) { ptr in
            ptr.withMemoryRebound(to: timeval.self, capacity: 2) { tv in
                utimes(url.path, tv)
            }
        }
        guard rc == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "SystemJunkTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "SystemJunkTests line \(line): expected \(expected), got \(actual)")
}
