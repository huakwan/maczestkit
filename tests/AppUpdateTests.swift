import Foundation

struct AppUpdateTests {
    static func runAll() async throws {
        let tests: [(String, () async throws -> Void)] = [
            ("AppVersionComparator orders semantic, suffixed, prerelease, and rolling versions", { testVersionComparator() }),
            ("AppUpdateService parses Sparkle appcast XML and selects highest macOS release", { testSparkleAppcastParsing() }),
            ("AppUpdateService parses Homebrew cask catalog and rejects false-positive bundle IDs", { try testCaskCatalogAndMatching() }),
            ("AppUpdateService checks Homebrew direct-update eligibility guards", { try testHomebrewUpdateEligibility() }),
            ("AppUpdateService checks App Store, Sparkle, Homebrew Cask, and groups unableToCheck apps", { try await testEndToEndUpdateChecking() }),
            ("GitHubRepo.parse validates slugs, GitHub URLs, and rejects invalid/non-GitHub inputs", { testGitHubRepoParsing() }),
            ("AppUpdateService extracts GitHub tags, versions, and parses releases Atom feed", { testGitHubTagVersionAndAtomParsing() }),
            ("AppUpdateService detects GitHub repo from app-update.yml and kMDItemWhereFroms", { try testGitHubBundleMetadataDetection() }),
            ("AppUpdateService persists custom GitHub repo mappings per bundle ID", { testCustomGitHubRepoPersistence() }),
            ("AppUpdateService checks manual and auto-detected GitHub releases end to end", { try await testGitHubEndToEndUpdateChecking() }),
            ("AppUpdateService prioritizes Homebrew Cask over Sparkle for Homebrew-installed apps", { try await testHomebrewInstalledPrioritizesCaskOverSparkle() }),
            ("AppUpdateService handles parenthesized Sparkle versions and build numbers", { try await testSparkleParenthesizedVersionAndBuildComparison() }),
            ("AppUpdateService validates external URL schemes and requires HTTPS for SUFeedURL", { try testExternalURLSchemeValidation() })
        ]

        for (name, test) in tests {
            try await test()
            print("PASS \(name)")
        }
    }

    private static func testVersionComparator() {
        expect(AppVersionComparator.isNewer("5.3.3", than: "5.2.1"))
        expect(AppVersionComparator.isNewer("1.10.0", than: "1.9.0"))
        expect(AppVersionComparator.isNewer("0.0.424", than: "0.0.423"))
        expect(AppVersionComparator.isNewer("2.36.0,5596661662220288", than: "2.35.1"))
        expect(AppVersionComparator.isNewer("v1.5.0+build9", than: "1.4.9"))
        expect(!AppVersionComparator.isNewer("1.2", than: "1.2.0"))
        expect(!AppVersionComparator.isNewer("1.2.0", than: "1.2"))
        expect(AppVersionComparator.isNewer("1.0.0", than: "1.0.0-beta.1"))
        expect(!AppVersionComparator.isNewer("1.0.0-beta.1", than: "1.0.0"))
        expect(AppVersionComparator.isRollingVersion("latest"))
        expect(AppVersionComparator.isRollingVersion("AUTO"))
        expect(!AppVersionComparator.isNewer("latest", than: "1.0.0"))
        expectEqual(AppVersionComparator.normalize("5.34(14042)"), "5.34")
        expectEqual(AppVersionComparator.normalize("5.34 (14042)"), "5.34")
        expect(!AppVersionComparator.isNewer("5.34(14042)", than: "5.34"))
        expect(!AppVersionComparator.isNewer("5.34 (14042)", than: "5.34"))
        expect(AppVersionComparator.isNewer("5.35(14050)", than: "5.34"))
        expect(!AppVersionComparator.isNewer("5.34-beta.1 (14042)", than: "5.34"))
    }

    private static func testSparkleAppcastParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 5.2.0</title>
              <enclosure url="https://example.com/App-5.2.0.zip" sparkle:shortVersionString="5.2.0" sparkle:version="520" sparkle:os="macos" />
            </item>
            <item>
              <title>Version 5.3.3</title>
              <sparkle:shortVersionString>5.3.3</sparkle:shortVersionString>
              <description><![CDATA[Bug fixes and improvements]]></description>
              <enclosure url="https://example.com/App-5.3.3.dmg" sparkle:version="533" />
            </item>
            <item>
              <title>Version 5.3.4</title>
              <sparkle:channel>internal</sparkle:channel>
              <enclosure url="https://example.com/App-5.3.4.zip" sparkle:shortVersionString="5.3.4" sparkle:version="534" />
            </item>
            <item>
              <title>Version 5.3.5</title>
              <sparkle:channel>pre</sparkle:channel>
              <enclosure url="https://example.com/App-5.3.5.dmg" sparkle:shortVersionString="5.3.5" sparkle:version="535" />
            </item>
            <item>
              <title>Windows 9.0.0</title>
              <enclosure url="https://example.com/App-9.0.0.exe" sparkle:shortVersionString="9.0.0" sparkle:os="windows" />
            </item>
          </channel>
        </rss>
        """
        let release = AppUpdateService.parseSparkleAppcast(Data(xml.utf8))
        expectEqual(release?.version, "5.3.3")
        expectEqual(release?.downloadURL, URL(string: "https://example.com/App-5.3.3.dmg"))
        expectEqual(release?.releaseNotes, "Bug fixes and improvements")
    }

    private static func testCaskCatalogAndMatching() throws {
        let catalogJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.3",
            "homepage": "https://betterdisplay.pro/",
            "url": "https://betterdisplay.pro/BetterDisplay.dmg",
            "artifacts": [
              { "app": ["BetterDisplay.app"] },
              { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
            ]
          },
          {
            "token": "pearcleaner",
            "version": "5.4.3",
            "homepage": "https://itsalin.com/appInfo/?id=pearcleaner",
            "artifacts": [
              { "app": ["Pearcleaner.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.alienator88.Pearcleaner.plist"] }] }
            ]
          },
          {
            "token": "calyx",
            "version": "0.50.1",
            "homepage": "https://example.com/calyx",
            "artifacts": [
              { "app": ["Calyx.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.other.calyx.plist"] }] }
            ]
          },
          {
            "token": "rolling-app",
            "version": "latest",
            "homepage": "https://example.com/rolling",
            "artifacts": [
              { "app": ["Rolling.app"] }
            ]
          }
        ]
        """

        let entries = try AppUpdateService.parseCaskCatalog(Data(catalogJSON.utf8))
        expectEqual(entries.count, 4)

        let betterDisplay = makeApp(name: "BetterDisplay", bundleID: "pro.betterdisplay.BetterDisplay", version: "5.2.1")
        let matchedBD = AppUpdateService.matchCask(for: betterDisplay, in: entries)
        expectEqual(matchedBD?.token, "betterdisplay")

        let pearcleaner = makeApp(name: "Pearcleaner", bundleID: "com.alienator88.Pearcleaner", version: "5.4.3")
        let matchedPear = AppUpdateService.matchCask(for: pearcleaner, in: entries)
        expectEqual(matchedPear?.token, "pearcleaner")

        let localCalyx = makeApp(name: "Calyx", bundleID: "com.huakwan.calyx", version: "1.0.0")
        let matchedCalyx = AppUpdateService.matchCask(for: localCalyx, in: entries)
        expectEqual(matchedCalyx, nil)

        let rollingApp = makeApp(name: "Rolling", bundleID: "com.example.rolling", version: "1.0.0")
        let matchedRolling = AppUpdateService.matchCask(for: rollingApp, in: entries)
        expectEqual(matchedRolling?.token, "rolling-app")
        expect(AppVersionComparator.isRollingVersion(matchedRolling?.version ?? ""))
    }

    private static func testHomebrewUpdateEligibility() throws {
        let catalogJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.3",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] }
            ]
          },
          {
            "token": "betterdisplay-suffixed",
            "version": "5.3.4,1234",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] }
            ]
          },
          {
            "token": "betterdisplay-rolling",
            "version": "latest",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] }
            ]
          },
          {
            "token": "gpg-suite",
            "version": "2024.1",
            "homepage": "https://gpgtools.org/",
            "artifacts": [
              { "pkg": ["Install.pkg"] },
              { "app": ["GPG Keychain.app"] }
            ]
          }
        ]
        """

        let entries = try AppUpdateService.parseCaskCatalog(Data(catalogJSON.utf8))
        let appCask = entries.first { $0.token == "betterdisplay" }
        let suffixedCask = entries.first { $0.token == "betterdisplay-suffixed" }
        let rollingCask = entries.first { $0.token == "betterdisplay-rolling" }
        let pkgCask = entries.first { $0.token == "gpg-suite" }

        let systemAppURL = URL(fileURLWithPath: "/Applications/BetterDisplay.app", isDirectory: true)
        let userAppURL = URL(fileURLWithPath: "/Users/test/Applications/BetterDisplay.app", isDirectory: true)

        expect(AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: appCask,
            isHomebrewAvailable: true,
            currentVersion: "5.2.1",
            targetVersion: "5.3.3"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: appCask,
            isHomebrewAvailable: true,
            currentVersion: "5.3.3",
            targetVersion: "5.3.4"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: appCask,
            isHomebrewAvailable: true,
            currentVersion: "5.2.1",
            targetVersion: "5.3.4"
        ))
        expect(AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: suffixedCask,
            isHomebrewAvailable: true,
            currentVersion: "5.3.3",
            targetVersion: "5.3.4"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: rollingCask,
            isHomebrewAvailable: true,
            currentVersion: "5.3.3",
            targetVersion: "5.3.4"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: pkgCask,
            isHomebrewAvailable: true,
            currentVersion: "2023.1",
            targetVersion: "2024.1"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: userAppURL,
            cask: appCask,
            isHomebrewAvailable: true,
            currentVersion: "5.2.1",
            targetVersion: "5.3.3"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: appCask,
            isHomebrewAvailable: false,
            currentVersion: "5.2.1",
            targetVersion: "5.3.3"
        ))
        expect(!AppUpdateService.canUpdateViaHomebrew(
            appURL: systemAppURL,
            cask: nil,
            isHomebrewAvailable: true,
            currentVersion: "5.2.1",
            targetVersion: "5.3.3"
        ))
    }

    private static func testEndToEndUpdateChecking() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-AppUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. App Store app
        let lineAppURL = try createAppBundle(
            in: root,
            name: "LINE",
            bundleID: "jp.naver.line.mac",
            version: "26.6.0",
            hasMASReceipt: true
        )
        // 2. Sparkle app
        let sparkleAppURL = try createAppBundle(
            in: root,
            name: "BetterDisplay",
            bundleID: "pro.betterdisplay.BetterDisplay",
            version: "5.2.1",
            sparkleFeedURL: "https://mock.local/sparkle.xml"
        )
        // 3. Homebrew Cask app (update available, installed via brew)
        let discordAppURL = try createAppBundle(
            in: root,
            name: "Discord",
            bundleID: "com.hnc.Discord",
            version: "0.0.423"
        )
        // 4. Homebrew Cask app (up to date)
        let pearAppURL = try createAppBundle(
            in: root,
            name: "Pearcleaner",
            bundleID: "com.alienator88.Pearcleaner",
            version: "5.4.3"
        )
        // 5. Rolling latest cask -> unableToCheck
        let rollingAppURL = try createAppBundle(
            in: root,
            name: "RollingTool",
            bundleID: "com.example.rollingtool",
            version: "1.0.0"
        )
        // 6. Unmatched third-party app -> unableToCheck
        let customAppURL = try createAppBundle(
            in: root,
            name: "MailX",
            bundleID: "com.huakwan.mailx",
            version: "1.0.4"
        )
        // 7. Apple system app -> unableToCheck
        let safariAppURL = try createAppBundle(
            in: root,
            name: "Safari",
            bundleID: "com.apple.Safari",
            version: "27.2"
        )

        let apps = [
            makeApp(url: lineAppURL, name: "LINE", bundleID: "jp.naver.line.mac", version: "26.6.0"),
            makeApp(url: sparkleAppURL, name: "BetterDisplay", bundleID: "pro.betterdisplay.BetterDisplay", version: "5.2.1"),
            makeApp(url: discordAppURL, name: "Discord", bundleID: "com.hnc.Discord", version: "0.0.423"),
            makeApp(url: pearAppURL, name: "Pearcleaner", bundleID: "com.alienator88.Pearcleaner", version: "5.4.3"),
            makeApp(url: rollingAppURL, name: "RollingTool", bundleID: "com.example.rollingtool", version: "1.0.0"),
            makeApp(url: customAppURL, name: "MailX", bundleID: "com.huakwan.mailx", version: "1.0.4"),
            makeApp(url: safariAppURL, name: "Safari", bundleID: "com.apple.Safari", version: "27.2")
        ]

        let mockCaskJSON = """
        [
          {
            "token": "betterdisplay",
            "version": "5.3.0",
            "homepage": "https://betterdisplay.pro/",
            "artifacts": [
              { "app": ["BetterDisplay.app"] },
              { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
            ]
          },
          {
            "token": "discord",
            "version": "0.0.424",
            "homepage": "https://discord.com/",
            "artifacts": [
              { "app": ["Discord.app"] },
              { "uninstall": [{ "quit": "com.hnc.Discord" }] }
            ]
          },
          {
            "token": "pearcleaner",
            "version": "5.4.3",
            "homepage": "https://itsalin.com/appInfo/?id=pearcleaner",
            "artifacts": [
              { "app": ["Pearcleaner.app"] },
              { "zap": [{ "trash": ["~/Library/Preferences/com.alienator88.Pearcleaner.plist"] }] }
            ]
          },
          {
            "token": "rollingtool",
            "version": "latest",
            "homepage": "https://example.com/rollingtool",
            "artifacts": [
              { "app": ["RollingTool.app"] }
            ]
          },
          {
            "token": "mockadopt",
            "version": "2.0.0",
            "homepage": "https://example.com/mockadopt",
            "artifacts": [
              { "app": ["MacZestKitMockAdopt.app"] },
              { "uninstall": [{ "quit": "com.example.mockadopt" }] }
            ]
          }
        ]
        """

        let mockSparkleXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <enclosure url="https://mock.local/BetterDisplay-5.3.3.dmg" sparkle:shortVersionString="5.3.3" sparkle:os="macos" />
            </item>
          </channel>
        </rss>
        """

        let mockITunesJSON = """
        {
          "resultCount": 1,
          "results": [
            { "version": "26.7.0", "trackId": 539883307 }
          ]
        }
        """

        let service = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data(mockCaskJSON.utf8)
                }
                if url.absoluteString == "https://mock.local/sparkle.xml" {
                    return Data(mockSparkleXML.utf8)
                }
                if url.host == "itunes.apple.com" {
                    return Data(mockITunesJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { ["discord"] },
            isHomebrewAvailableProvider: { true }
        )

        let summary = await service.checkUpdates(for: apps)
        expectEqual(summary.updatesAvailable.map(\.appName), ["BetterDisplay", "Discord", "LINE"])
        expectEqual(summary.upToDate.map(\.appName), ["Pearcleaner"])
        expectEqual(summary.unableToCheck.map(\.appName), ["MailX", "RollingTool", "Safari"])

        let bdResult = summary.updatesAvailable.first { $0.appName == "BetterDisplay" }
        expectEqual(bdResult?.source, .sparkle)
        expectEqual(bdResult?.latestVersion, "5.3.3")
        // Bundle lives in temp dir (not /Applications), so direct Homebrew update is ineligible.
        expectEqual(bdResult?.canUpdateViaHomebrew, false)

        let discordResult = summary.updatesAvailable.first { $0.appName == "Discord" }
        expectEqual(discordResult?.source, .homebrewCask)
        expectEqual(discordResult?.caskToken, "discord")
        expectEqual(discordResult?.installedViaHomebrew, true)
        expectEqual(discordResult?.canUpdateViaHomebrew, false)

        // When the app resides directly in /Applications and Homebrew is available, direct update is eligible.
        let systemAdoptCheck = await service.checkUpdates(for: [
            makeApp(
                url: URL(fileURLWithPath: "/Applications/MacZestKitMockAdopt.app", isDirectory: true),
                name: "MacZestKitMockAdopt",
                bundleID: "com.example.mockadopt",
                version: "1.0.0"
            )
        ])
        expectEqual(systemAdoptCheck.updatesAvailable.first?.canUpdateViaHomebrew, true)
        expectEqual(systemAdoptCheck.updatesAvailable.first?.installedViaHomebrew, false)

        let noBrewService = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data(mockCaskJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { false }
        )
        let noBrewAdoptCheck = await noBrewService.checkUpdates(for: [
            makeApp(
                url: URL(fileURLWithPath: "/Applications/MacZestKitMockAdopt.app", isDirectory: true),
                name: "MacZestKitMockAdopt",
                bundleID: "com.example.mockadopt",
                version: "1.0.0"
            )
        ])
        expectEqual(noBrewAdoptCheck.updatesAvailable.first?.canUpdateViaHomebrew, false)

        let lineResult = summary.updatesAvailable.first { $0.appName == "LINE" }
        expectEqual(lineResult?.source, .appStore)
        expectEqual(lineResult?.actionURL, URL(string: "macappstore://itunes.apple.com/app/id539883307"))
        expectEqual(lineResult?.canUpdateViaHomebrew, false)

        // Graceful fallback when cask.json fails: Sparkle and App Store still work, Cask-only falls into unableToCheck
        let failingCatalogService = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    throw URLError(.notConnectedToInternet)
                }
                if url.absoluteString == "https://mock.local/sparkle.xml" {
                    return Data(mockSparkleXML.utf8)
                }
                if url.host == "itunes.apple.com" {
                    return Data(mockITunesJSON.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { true }
        )

        let fallbackSummary = await failingCatalogService.checkUpdates(for: apps)
        expectEqual(fallbackSummary.updatesAvailable.map(\.appName), ["BetterDisplay", "LINE"])
        expect(fallbackSummary.unableToCheck.contains { $0.appName == "Discord" })
    }

    private static func testGitHubRepoParsing() {
        expectEqual(GitHubRepo.parse("jub0t/concat"), GitHubRepo(owner: "jub0t", name: "concat"))
        expectEqual(GitHubRepo.parse("  https://github.com/jub0t/concat  "), GitHubRepo(owner: "jub0t", name: "concat"))
        expectEqual(GitHubRepo.parse("https://github.com/jub0t/concat/releases/latest"), GitHubRepo(owner: "jub0t", name: "concat"))
        expectEqual(GitHubRepo.parse("http://www.github.com/jub0t/concat.git"), GitHubRepo(owner: "jub0t", name: "concat"))
        expectEqual(GitHubRepo.parse("github.com/huakwan/maczestkit/releases"), GitHubRepo(owner: "huakwan", name: "maczestkit"))

        expectEqual(GitHubRepo.parse(""), nil)
        expectEqual(GitHubRepo.parse("concat"), nil)
        expectEqual(GitHubRepo.parse("https://gitlab.com/jub0t/concat"), nil)
        expectEqual(GitHubRepo.parse("file:///Users/test/concat"), nil)
        expectEqual(GitHubRepo.parse("jub0t/.."), nil)
        expectEqual(GitHubRepo.parse("jub0t/."), nil)
        expectEqual(GitHubRepo.parse("jub0t/concat/extra"), nil)
    }

    private static func testGitHubTagVersionAndAtomParsing() {
        let releaseURL = URL(string: "https://github.com/jub0t/concat/releases/tag/v0.2.14")!
        expectEqual(AppUpdateService.extractTag(fromReleaseURL: releaseURL), "v0.2.14")
        expectEqual(
            AppUpdateService.extractTag(fromReleaseURL: URL(string: "https://github.com/org/app/releases/tag/app%2Fv1.2.3")!),
            "app/v1.2.3"
        )
        expectEqual(AppUpdateService.extractTag(fromReleaseURL: URL(string: "https://gitlab.com/jub0t/concat/releases/tag/v0.2.14")!), nil)

        expectEqual(AppUpdateService.extractVersion(fromGitHubTag: "v0.2.13"), "0.2.13")
        expectEqual(AppUpdateService.extractVersion(fromGitHubTag: "concat-v0.2.13"), "0.2.13")
        expectEqual(AppUpdateService.extractVersion(fromGitHubTag: "release-1.2.0-beta.1"), "1.2.0-beta.1")
        expectEqual(AppUpdateService.extractVersion(fromGitHubTag: "mac_2.1.0"), "2.1.0")

        let atomWithStableAndPrerelease = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.3.0-beta.1</id>
            <link rel="alternate" type="text/html" href="https://github.com/jub0t/concat/releases/tag/v0.3.0-beta.1"/>
            <content type="html">Beta release</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.2.14</id>
            <link rel="alternate" type="text/html" href="https://github.com/jub0t/concat/releases/tag/v0.2.14"/>
            <content type="html">Stable release</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.2.13</id>
            <link rel="alternate" type="text/html" href="https://github.com/jub0t/concat/releases/tag/v0.2.13"/>
            <content type="html">Previous stable</content>
          </entry>
        </feed>
        """
        let bestStable = AppUpdateService.parseGitHubReleasesAtom(Data(atomWithStableAndPrerelease.utf8))
        expectEqual(bestStable?.version, "0.2.14")
        expectEqual(bestStable?.releaseURL, URL(string: "https://github.com/jub0t/concat/releases/tag/v0.2.14"))
        expectEqual(bestStable?.releaseNotes, "Stable release")

        let atomPrereleaseOnly = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.3.0-beta.2</id>
            <link rel="alternate" type="text/html" href="https://github.com/jub0t/concat/releases/tag/v0.3.0-beta.2"/>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.3.0-beta.1</id>
            <link rel="alternate" type="text/html" href="https://github.com/jub0t/concat/releases/tag/v0.3.0-beta.1"/>
          </entry>
        </feed>
        """
        let bestPre = AppUpdateService.parseGitHubReleasesAtom(Data(atomPrereleaseOnly.utf8))
        expectEqual(bestPre?.version, "0.3.0-beta.2")
    }

    private static func testGitHubBundleMetadataDetection() throws {
        let yaml = """
        # electron-builder config
        provider: github
        owner: "example-org"
        repo: 'desktop-app' # trailing comment
        releaseType: release
        """
        expectEqual(
            AppUpdateService.parseElectronAppUpdateYAML(yaml),
            GitHubRepo(owner: "example-org", name: "desktop-app")
        )
        expectEqual(
            AppUpdateService.parseElectronAppUpdateYAML("provider: generic\nurl: https://example.com"),
            nil
        )

        let whereFroms = ["https://github.com/jub0t/concat/releases/download/v0.2.13/Concat.zip"]
        let plistData = try PropertyListSerialization.data(fromPropertyList: whereFroms, format: .binary, options: 0)
        expectEqual(
            AppUpdateService.parseWhereFromsGitHubRepo(plistData: plistData),
            GitHubRepo(owner: "jub0t", name: "concat")
        )

        let nonReleaseWhereFroms = ["https://github.com/jub0t/concat/issues/1"]
        let nonReleasePlist = try PropertyListSerialization.data(fromPropertyList: nonReleaseWhereFroms, format: .binary, options: 0)
        expectEqual(AppUpdateService.parseWhereFromsGitHubRepo(plistData: nonReleasePlist), nil)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-GitHubMetaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let electronAppURL = try createAppBundle(
            in: root,
            name: "ElectronSample",
            bundleID: "com.example.electron",
            version: "1.0.0"
        )
        let resourcesDir = electronAppURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        try Data("provider: github\nowner: acme\nrepo: electron-sample\n".utf8)
            .write(to: resourcesDir.appendingPathComponent("app-update.yml"))

        let meta = AppUpdateService.readBundleMetadata(at: electronAppURL)
        expectEqual(meta.detectedGitHubRepo, GitHubRepo(owner: "acme", name: "electron-sample"))
    }

    private static func testCustomGitHubRepoPersistence() {
        let suiteName = "MacZestKit.AppUpdateTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Failed to create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let concatRepo = GitHubRepo(owner: "jub0t", name: "concat")
        AppUpdateService.saveCustomGitHubRepo(concatRepo, forBundleID: "  APP.Concat.Editor ", defaults: defaults)

        let loaded = AppUpdateService.loadCustomGitHubRepos(defaults: defaults)
        expectEqual(loaded, ["app.concat.editor": concatRepo])

        AppUpdateService.saveCustomGitHubRepo(nil, forBundleID: "app.concat.editor", defaults: defaults)
        expectEqual(AppUpdateService.loadCustomGitHubRepos(defaults: defaults), [:])
    }

    private static func testGitHubEndToEndUpdateChecking() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-GitHubE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Concat manually linked -> redirect returns v0.2.14 (update available)
        let concatURL = try createAppBundle(
            in: root,
            name: "Concat",
            bundleID: "app.concat.editor",
            version: "0.2.13"
        )
        // 2. Auto-detected Electron app -> redirect fails, falls back to Atom feed (up to date)
        let autoAppURL = try createAppBundle(
            in: root,
            name: "AutoGitHubApp",
            bundleID: "com.example.autogithub",
            version: "2.1.0"
        )
        let resourcesDir = autoAppURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        try Data("provider: github\nowner: example\nrepo: auto-app\n".utf8)
            .write(to: resourcesDir.appendingPathComponent("app-update.yml"))
        // 3. Manually linked app where both redirect and Atom fail -> unableToCheck preserving repo
        let failingManualURL = try createAppBundle(
            in: root,
            name: "BrokenLinkApp",
            bundleID: "com.example.brokenlink",
            version: "1.0.0"
        )

        let concatApp = makeApp(url: concatURL, name: "Concat", bundleID: "app.concat.editor", version: "0.2.13")
        let autoApp = makeApp(url: autoAppURL, name: "AutoGitHubApp", bundleID: "com.example.autogithub", version: "2.1.0")
        let brokenApp = makeApp(url: failingManualURL, name: "BrokenLinkApp", bundleID: "com.example.brokenlink", version: "1.0.0")

        let concatRepo = GitHubRepo(owner: "jub0t", name: "concat")
        let brokenRepo = GitHubRepo(owner: "example", name: "missing-repo")

        let autoAtomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/2/v2.1.0</id>
            <link rel="alternate" type="text/html" href="https://github.com/example/auto-app/releases/tag/v2.1.0"/>
          </entry>
        </feed>
        """

        let service = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data("[]".utf8)
                }
                if url == GitHubRepo(owner: "example", name: "auto-app").releasesAtomURL {
                    return Data(autoAtomXML.utf8)
                }
                throw URLError(.badServerResponse)
            },
            redirectResolver: { url in
                if url == concatRepo.latestReleaseURL {
                    return URL(string: "https://github.com/jub0t/concat/releases/tag/v0.2.14")
                }
                return nil
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { false },
            customGitHubReposProvider: {
                [
                    "app.concat.editor": concatRepo,
                    "com.example.brokenlink": brokenRepo
                ]
            }
        )

        let summary = await service.checkUpdates(for: [concatApp, autoApp, brokenApp])
        expectEqual(summary.updatesAvailable.map(\.appName), ["Concat"])
        expectEqual(summary.upToDate.map(\.appName), ["AutoGitHubApp"])
        expectEqual(summary.unableToCheck.map(\.appName), ["BrokenLinkApp"])

        let concatResult = summary.updatesAvailable.first
        expectEqual(concatResult?.source, .githubRelease)
        expectEqual(concatResult?.latestVersion, "0.2.14")
        expectEqual(concatResult?.actionURL, URL(string: "https://github.com/jub0t/concat/releases/tag/v0.2.14"))
        expectEqual(concatResult?.githubRepo, concatRepo)
        expectEqual(concatResult?.isManualGitHubRepo, true)

        let autoResult = summary.upToDate.first
        expectEqual(autoResult?.source, .githubRelease)
        expectEqual(autoResult?.latestVersion, "2.1.0")
        expectEqual(autoResult?.githubRepo, GitHubRepo(owner: "example", name: "auto-app"))
        expectEqual(autoResult?.isManualGitHubRepo, false)

        let brokenResult = summary.unableToCheck.first
        expectEqual(brokenResult?.githubRepo, brokenRepo)
        expectEqual(brokenResult?.isManualGitHubRepo, true)

        // Single-app checkUpdate(for:) works directly for manually linked apps
        let singleConcat = await service.checkUpdate(for: concatApp)
        expectEqual(singleConcat.latestVersion, "0.2.14")
        expectEqual(singleConcat.source, .githubRelease)
        expectEqual(singleConcat.githubRepo, concatRepo)

        // End-to-end: GitHub release newer than stale Homebrew cask disables Update via Brew until cask catches up
        let bdRepo = GitHubRepo(owner: "waydabber", name: "BetterDisplay")
        let bdApp = makeApp(
            url: URL(fileURLWithPath: "/Applications/BetterDisplay.app", isDirectory: true),
            name: "BetterDisplay",
            bundleID: "pro.betterdisplay.BetterDisplay",
            version: "5.3.3"
        )
        let makeBDCaskService: @Sendable (String) -> AppUpdateService = { caskVersion in
            let bdCatalogJSON = """
            [
              {
                "token": "betterdisplay",
                "version": "\(caskVersion)",
                "homepage": "https://betterdisplay.pro/",
                "artifacts": [
                  { "app": ["BetterDisplay.app"] },
                  { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
                ]
              }
            ]
            """
            return AppUpdateService(
                fetcher: { url in
                    if url == AppUpdateService.defaultCaskAPIURL {
                        return Data(bdCatalogJSON.utf8)
                    }
                    throw URLError(.badServerResponse)
                },
                redirectResolver: { url in
                    if url == bdRepo.latestReleaseURL {
                        return URL(string: "https://github.com/waydabber/BetterDisplay/releases/tag/v5.3.4")
                    }
                    return nil
                },
                installedCaskTokensProvider: { ["betterdisplay"] },
                isHomebrewAvailableProvider: { true },
                customGitHubReposProvider: { ["pro.betterdisplay.betterdisplay": bdRepo] }
            )
        }

        let staleCaskSummary = await makeBDCaskService("5.3.3").checkUpdates(for: [bdApp])
        let staleBDResult = staleCaskSummary.updatesAvailable.first
        expectEqual(staleBDResult?.source, .githubRelease)
        expectEqual(staleBDResult?.latestVersion, "5.3.4")
        expectEqual(staleBDResult?.caskToken, "betterdisplay")
        expectEqual(staleBDResult?.canUpdateViaHomebrew, false)

        let caughtUpCaskSummary = await makeBDCaskService("5.3.4").checkUpdates(for: [bdApp])
        let caughtUpBDResult = caughtUpCaskSummary.updatesAvailable.first
        expectEqual(caughtUpBDResult?.source, .githubRelease)
        expectEqual(caughtUpBDResult?.latestVersion, "5.3.4")
        expectEqual(caughtUpBDResult?.caskToken, "betterdisplay")
        expectEqual(caughtUpBDResult?.canUpdateViaHomebrew, true)
    }

    private static func testHomebrewInstalledPrioritizesCaskOverSparkle() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-BrewPriorityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let bdURL = try createAppBundle(
            in: root,
            name: "BetterDisplay",
            bundleID: "pro.betterdisplay.BetterDisplay",
            version: "5.3.3",
            sparkleFeedURL: "https://mock.local/betterdisplay-appcast.xml"
        )
        let bdApp = makeApp(
            url: bdURL,
            name: "BetterDisplay",
            bundleID: "pro.betterdisplay.BetterDisplay",
            version: "5.3.3"
        )

        let sparkleXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <sparkle:channel>internal</sparkle:channel>
              <enclosure url="https://mock.local/BetterDisplay-5.3.5.zip" sparkle:shortVersionString="5.3.5" />
            </item>
            <item>
              <enclosure url="https://mock.local/BetterDisplay-5.3.4.dmg" sparkle:shortVersionString="5.3.4" />
            </item>
          </channel>
        </rss>
        """

        let makeService: @Sendable (String, Set<String>) -> AppUpdateService = { caskVersion, installedTokens in
            let catalogJSON = """
            [
              {
                "token": "betterdisplay",
                "version": "\(caskVersion)",
                "homepage": "https://betterdisplay.pro/",
                "artifacts": [
                  { "app": ["BetterDisplay.app"] },
                  { "uninstall": [{ "quit": "pro.betterdisplay.BetterDisplay" }] }
                ]
              }
            ]
            """
            return AppUpdateService(
                fetcher: { url in
                    if url == AppUpdateService.defaultCaskAPIURL {
                        return Data(catalogJSON.utf8)
                    }
                    if url.absoluteString == "https://mock.local/betterdisplay-appcast.xml" {
                        return Data(sparkleXML.utf8)
                    }
                    throw URLError(.fileDoesNotExist)
                },
                installedCaskTokensProvider: { installedTokens },
                isHomebrewAvailableProvider: { true }
            )
        }

        // 1. Installed via Homebrew and cask is 5.3.3 -> uses Homebrew Cask and reports Up to Date
        let brewUpToDate = await makeService("5.3.3", ["betterdisplay"]).checkUpdates(for: [bdApp])
        expectEqual(brewUpToDate.updatesAvailable.count, 0)
        expectEqual(brewUpToDate.upToDate.first?.source, .homebrewCask)
        expectEqual(brewUpToDate.upToDate.first?.latestVersion, "5.3.3")
        expectEqual(brewUpToDate.upToDate.first?.installedViaHomebrew, true)

        // 2. Installed via Homebrew and cask is 5.3.4 -> uses Homebrew Cask and reports Update Available
        let brewUpdate = await makeService("5.3.4", ["betterdisplay"]).checkUpdates(for: [bdApp])
        expectEqual(brewUpdate.updatesAvailable.first?.source, .homebrewCask)
        expectEqual(brewUpdate.updatesAvailable.first?.latestVersion, "5.3.4")
        expectEqual(brewUpdate.updatesAvailable.first?.installedViaHomebrew, true)

        // 3. Installed via Homebrew but cask tracks rolling 'latest' -> falls back to Sparkle (ignoring internal 5.3.5)
        let brewRolling = await makeService("latest", ["betterdisplay"]).checkUpdates(for: [bdApp])
        expectEqual(brewRolling.updatesAvailable.first?.source, .sparkle)
        expectEqual(brewRolling.updatesAvailable.first?.latestVersion, "5.3.4")

        // 4. Not installed via Homebrew -> uses Sparkle (ignoring internal 5.3.5)
        let nonBrew = await makeService("5.3.3", []).checkUpdates(for: [bdApp])
        expectEqual(nonBrew.updatesAvailable.first?.source, .sparkle)
        expectEqual(nonBrew.updatesAvailable.first?.latestVersion, "5.3.4")
        expectEqual(nonBrew.updatesAvailable.first?.installedViaHomebrew, false)
    }

    private static func testSparkleParenthesizedVersionAndBuildComparison() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-SparkleFolxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let folxFeedURL = "https://mock.local/folx/settings.xml"
        let folxAppcastXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 5.34(14042)</title>
              <enclosure url="https://mock.local/folx/Folx.dmg" sparkle:shortVersionString="5.34(14042)" sparkle:version="14042" />
            </item>
          </channel>
        </rss>
        """

        let multiBuildAppcastXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <enclosure url="https://mock.local/folx/Folx-14041.dmg" sparkle:shortVersionString="5.34(14041)" sparkle:version="14041" />
            </item>
            <item>
              <enclosure url="https://mock.local/folx/Folx-14042.dmg" sparkle:shortVersionString="5.34(14042)" sparkle:version="14042" />
            </item>
          </channel>
        </rss>
        """
        let bestRelease = AppUpdateService.parseSparkleAppcast(Data(multiBuildAppcastXML.utf8))
        expectEqual(bestRelease?.version, "5.34(14042)")
        expectEqual(bestRelease?.buildVersion, "14042")

        let service = AppUpdateService(
            fetcher: { url in
                if url == AppUpdateService.defaultCaskAPIURL {
                    return Data("[]".utf8)
                }
                if url.absoluteString == folxFeedURL {
                    return Data(folxAppcastXML.utf8)
                }
                throw URLError(.fileDoesNotExist)
            },
            installedCaskTokensProvider: { [] },
            isHomebrewAvailableProvider: { false }
        )

        let cases: [(name: String, bundleVersion: String?, expectUpdate: Bool)] = [
            ("FolxSameBuild", "14042", false),
            ("FolxOlderBuild", "14041", true),
            ("FolxNewerBuild", "14050", false),
            ("FolxNoBuild", nil, false)
        ]

        for testCase in cases {
            let appURL = try createAppBundle(
                in: root,
                name: testCase.name,
                bundleID: "com.eltima.Folx3.\(testCase.name)",
                version: "5.34",
                bundleVersion: testCase.bundleVersion,
                sparkleFeedURL: folxFeedURL
            )
            let app = makeApp(
                url: appURL,
                name: testCase.name,
                bundleID: "com.eltima.Folx3.\(testCase.name)",
                version: "5.34"
            )
            let result = await service.checkUpdate(for: app)
            if testCase.expectUpdate {
                expectEqual(result.isUpdateAvailable, true)
                expectEqual(result.source, .sparkle)
                expectEqual(result.latestVersion, "5.34(14042)")
            } else {
                expectEqual(result.isUpToDate, true)
                expectEqual(result.source, .sparkle)
            }
        }
    }

    private static func testExternalURLSchemeValidation() throws {
        // Direct URL helpers
        expect(URL(string: "https://example.com/update")!.isSafeHTTPSURL)
        expect(!URL(string: "http://example.com/update")!.isSafeHTTPSURL)
        expect(URL(string: "http://example.com/update")!.isSafeExternalWebURL)
        expect(!URL(string: "file:///Applications/Calculator.app")!.isSafeExternalWebURL)
        expect(!URL(string: "smb://attacker.local/share")!.isSafeExternalWebURL)
        expect(!URL(string: "ssh://user@host")!.isSafeExternalWebURL)
        expect(!URL(string: "javascript:alert(1)")!.isSafeExternalWebURL)
        expect(URL(string: "macappstore://itunes.apple.com/app/id123")!.isSafeExternalUpdateURL)
        expect(!URL(string: "macappstore://")!.isSafeExternalUpdateURL)
        expect(!URL(string: "file:///tmp/evil.sh")!.isSafeExternalUpdateURL)
        expect(!URL(string: "vscode://extension/install")!.isSafeExternalUpdateURL)

        // SUFeedURL must be HTTPS
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppUpdateURLTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let httpsApp = try createAppBundle(
            in: root,
            name: "HTTPSFeedApp",
            bundleID: "com.example.httpsfeed",
            version: "1.0.0",
            sparkleFeedURL: "https://example.com/appcast.xml"
        )
        expectEqual(AppUpdateService.readBundleMetadata(at: httpsApp).sparkleFeedURL, URL(string: "https://example.com/appcast.xml"))

        let httpApp = try createAppBundle(
            in: root,
            name: "HTTPFeedApp",
            bundleID: "com.example.httpfeed",
            version: "1.0.0",
            sparkleFeedURL: "http://example.com/appcast.xml"
        )
        expectEqual(AppUpdateService.readBundleMetadata(at: httpApp).sparkleFeedURL, nil)

        let fileApp = try createAppBundle(
            in: root,
            name: "FileFeedApp",
            bundleID: "com.example.filefeed",
            version: "1.0.0",
            sparkleFeedURL: "file:///tmp/appcast.xml"
        )
        expectEqual(AppUpdateService.readBundleMetadata(at: fileApp).sparkleFeedURL, nil)

        // Sparkle appcast strips unsafe enclosure and link URLs
        let unsafeSparkleXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 2.0.0</title>
              <link>smb://evil.example/share</link>
              <enclosure url="file:///Applications/Calculator.app" sparkle:shortVersionString="2.0.0" sparkle:version="200" />
            </item>
          </channel>
        </rss>
        """
        let unsafeSparkle = AppUpdateService.parseSparkleAppcast(Data(unsafeSparkleXML.utf8))
        expectEqual(unsafeSparkle?.version, "2.0.0")
        expectEqual(unsafeSparkle?.downloadURL, nil)

        // Cask catalog strips unsafe homepage/url
        let unsafeCaskJSON = """
        [
          {
            "token": "evil-cask",
            "version": "1.2.3",
            "homepage": "file:///etc/passwd",
            "url": "ssh://attacker@host/pkg",
            "artifacts": [{ "app": ["Evil.app"] }]
          }
        ]
        """
        let casks = try AppUpdateService.parseCaskCatalog(Data(unsafeCaskJSON.utf8))
        expectEqual(casks.first?.homepage, nil)
        expectEqual(casks.first?.downloadURL, nil)

        // iTunes lookup allows https/macappstore trackViewUrl, rejects file://
        let unsafeLookupJSON = """
        { "results": [{ "version": "2.0.0", "trackViewUrl": "file:///tmp/evil.app" }] }
        """
        expectEqual(AppUpdateService.parseITunesLookup(Data(unsafeLookupJSON.utf8))?.storeURL, nil)
        let safeLookupJSON = """
        { "results": [{ "version": "2.0.0", "trackViewUrl": "https://apps.apple.com/app/id123" }] }
        """
        expectEqual(
            AppUpdateService.parseITunesLookup(Data(safeLookupJSON.utf8))?.storeURL,
            URL(string: "https://apps.apple.com/app/id123")
        )

        // GitHub Atom feed rejects non-web link href
        let unsafeAtomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1/v2.0.0</id>
            <link rel="alternate" href="file:///Applications/Calculator.app" />
          </entry>
        </feed>
        """
        expectEqual(AppUpdateService.parseGitHubReleasesAtom(Data(unsafeAtomXML.utf8)), nil)
    }

    // MARK: - Helpers

    private static func createAppBundle(
        in root: URL,
        name: String,
        bundleID: String,
        version: String,
        bundleVersion: String? = nil,
        hasMASReceipt: Bool = false,
        sparkleFeedURL: String? = nil
    ) throws -> URL {
        let appURL = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)

        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": version,
            "CFBundlePackageType": "APPL"
        ]
        if let bundleVersion {
            plist["CFBundleVersion"] = bundleVersion
        }
        if let sparkleFeedURL {
            plist["SUFeedURL"] = sparkleFeedURL
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        if hasMASReceipt {
            let receiptDir = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
            try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
            try Data([0x01]).write(to: receiptDir.appendingPathComponent("receipt"))
        }

        return appURL
    }

    private static func makeApp(
        url: URL? = nil,
        name: String,
        bundleID: String,
        version: String
    ) -> InstalledApplication {
        let resolvedURL = url ?? URL(fileURLWithPath: "/Applications/\(name).app", isDirectory: true)
        return InstalledApplication(
            url: resolvedURL,
            name: name,
            bundleID: bundleID,
            version: version,
            size: 100,
            identity: FileIdentity(URL(fileURLWithPath: "/Applications", isDirectory: true))
                ?? FileIdentity(URL(fileURLWithPath: "/tmp", isDirectory: true))!,
            relatedFiles: [],
            sharesSupportFiles: false,
            isRunning: false
        )
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "AppUpdateTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "AppUpdateTests line \(line): expected \(expected), got \(actual)")
}
