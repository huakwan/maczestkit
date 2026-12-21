import Darwin
import Foundation

struct SystemJunkService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var temporaryDirectories: [URL] = SystemJunkService.defaultTemporaryDirectories()
    var temporaryFileMinimumAgeDays: Int = 7
    var now: @Sendable () -> Date = { Date() }
    var unlockItem: @Sendable (URL) -> Void = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = ["-R", "nouchg", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
    var removeItem: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.removeItem(at: url)
    }

    static var current: Self { Self() }

    static let allowedRoots: [String] = JunkCategoryID.allCases.flatMap(\.relativeRoots)

    static let chromiumCacheDirectoryNames: Set<String> = [
        "Cache",
        "Code Cache",
        "GPUCache",
        "CacheStorage",
        "ScriptCache"
    ]

    static let serviceWorkerOnlyCacheNames: Set<String> = [
        "CacheStorage",
        "ScriptCache"
    ]

    static let applicationSupportSkippedDirectories: Set<String> = [
        "node_modules",
        ".git",
        "Extensions",
        "extensions",
        "Local Storage",
        "IndexedDB",
        "Session Storage",
        "databases",
        "Cookies",
        "Backups",
        "MobileSync",
        "CloudDocs"
    ]

    private static let applicationSupportMaxDepth = 5

    static func defaultTemporaryDirectories() -> [URL] {
        var seenPaths = Set<String>()
        var directories: [URL] = []
        for csName in [_CS_DARWIN_USER_TEMP_DIR, _CS_DARWIN_USER_CACHE_DIR] {
            guard let resolved = confstrDirectory(csName) else { continue }
            if seenPaths.insert(resolved.path).inserted {
                directories.append(resolved)
            }
        }
        return directories
    }

    private static func confstrDirectory(_ name: Int32) -> URL? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        let rawPath = String(cString: buffer)
        guard !rawPath.isEmpty else { return nil }
        return URL(fileURLWithPath: rawPath, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardized
    }

    static let protectedNames: Set<String> = [
        "cloudkit",
        "com.apple.akd",
        "com.apple.bird",
        "com.apple.clouddocs",
        "com.apple.cloudd",
        "com.apple.icloudhelper",
        "com.apple.homed",
        "com.apple.passd",
        "com.apple.nsurlsessiond",
        "com.apple.containermanagerd",
        "familycircle"
    ]

    private static let protectedBrandSubstrings: [String] = [
        "1password",
        "bitwarden",
        "lastpass",
        "dashlane",
        "keychain"
    ]

    static let protectedWords: [String] = [
        "password",
        "credential",
        "token",
        "auth",
        "account",
        "login"
    ]

    static func isProtected(_ url: URL) -> Bool {
        isProtectedName(url.lastPathComponent)
    }

    static func isProtectedName(_ rawName: String) -> Bool {
        let name = rawName.lowercased()
        if protectedNames.contains(name) || protectedBrandSubstrings.contains(where: { name.contains($0) }) {
            return true
        }
        let tokens = protectionTokens(in: rawName)
        return protectedWords.contains { word in
            tokens.contains { $0 == word || $0 == "\(word)s" }
        }
    }

    private static func protectionTokens(in name: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        let scalars = Array(name.unicodeScalars)

        func flush() {
            if !current.isEmpty {
                tokens.append(current.lowercased())
                current = ""
            }
        }

        for index in scalars.indices {
            let scalar = scalars[index]
            guard CharacterSet.alphanumerics.contains(scalar) else {
                flush()
                continue
            }

            if !current.isEmpty, CharacterSet.uppercaseLetters.contains(scalar) {
                let prev = scalars[index - 1]
                let prevIsLowerOrDigit = CharacterSet.lowercaseLetters.contains(prev) || CharacterSet.decimalDigits.contains(prev)
                let nextIsLower = (index + 1 < scalars.count) && CharacterSet.lowercaseLetters.contains(scalars[index + 1])
                if prevIsLowerOrDigit || (CharacterSet.uppercaseLetters.contains(prev) && nextIsLower) {
                    flush()
                }
            }

            current.unicodeScalars.append(scalar)
        }
        flush()
        return tokens
    }

    static func isUsedByRunningApp(name: String, runningIdentifiers: Set<String>) -> Bool {
        let lowercased = name.lowercased()
        return runningIdentifiers.contains { identifier in
            !identifier.isEmpty && (lowercased == identifier || lowercased.hasPrefix("\(identifier)."))
        }
    }

    static func isPathUsedByRunningApp(ownerComponents: [String], runningIdentifiers: Set<String>) -> Bool {
        guard !ownerComponents.isEmpty, !runningIdentifiers.isEmpty else { return false }
        if ownerComponents.contains(where: { isUsedByRunningApp(name: $0, runningIdentifiers: runningIdentifiers) }) {
            return true
        }
        guard ownerComponents.count >= 2 else { return false }
        for index in 0..<(ownerComponents.count - 1) {
            let pair = "\(ownerComponents[index]) \(ownerComponents[index + 1])"
            if isUsedByRunningApp(name: pair, runningIdentifiers: runningIdentifiers) {
                return true
            }
        }
        return false
    }

    func isDeletable(_ url: URL) -> Bool {
        let homePath = homeDirectory.standardized.path
        guard !homePath.isEmpty,
              !url.pathComponents.contains("..") else {
            return false
        }

        if url.lstatExists, !url.hasUnredirectedPath {
            return false
        }

        let homeCaseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        let matchesAllowedRoot = Self.allowedRoots.contains { root in
            let rootURL = homeDirectory.appendingPathComponent(root, isDirectory: true)
            guard let components = Self.relativeComponents(of: url, under: rootURL, caseInsensitive: homeCaseInsensitive),
                  !components.isEmpty else {
                return false
            }
            return root == ".Trash" || !Self.isProtected(url)
        }
        if matchesAllowedRoot {
            return true
        }

        // Sandboxed container caches: Library/Containers/<containerID>/Data/Library/Caches/<child>
        let containersRoot = homeDirectory.appendingPathComponent("Library/Containers", isDirectory: true)
        if let components = Self.relativeComponents(of: url, under: containersRoot, caseInsensitive: homeCaseInsensitive),
           components.count == 5,
           Self.nameMatches(components[1], "Data", caseInsensitive: homeCaseInsensitive),
           Self.nameMatches(components[2], "Library", caseInsensitive: homeCaseInsensitive),
           Self.nameMatches(components[3], "Caches", caseInsensitive: homeCaseInsensitive),
           !Self.isProtectedName(components[0]),
           !Self.isProtectedName(components[4]) {
            return true
        }

        // Allowlisted Electron/Chromium caches under Library/Application Support (depth 2...5)
        let appSupportRoot = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        if let components = Self.relativeComponents(of: url, under: appSupportRoot, caseInsensitive: homeCaseInsensitive),
           (2...Self.applicationSupportMaxDepth).contains(components.count) {
            let cacheName = components[components.count - 1]
            let validCacheName = Self.chromiumCacheDirectoryNames.contains(cacheName) &&
                (!Self.serviceWorkerOnlyCacheNames.contains(cacheName) || components[components.count - 2] == "Service Worker")
            let hasSkippedAncestor = components.dropLast().contains { Self.applicationSupportSkippedDirectories.contains($0) }
            if validCacheName,
               !hasSkippedAncestor,
               components.allSatisfy({ !Self.isProtectedName($0) }) {
                return true
            }
        }

        // Direct children of temporaryDirectories
        for tempRoot in temporaryDirectories {
            guard !tempRoot.path.isEmpty else { continue }
            if tempRoot.lstatExists, !tempRoot.hasUnredirectedPath { continue }
            let tempCaseInsensitive = !tempRoot.volumeSupportsCaseSensitiveNames
            if let components = Self.relativeComponents(of: url, under: tempRoot, caseInsensitive: tempCaseInsensitive),
               components.count == 1,
               !Self.isProtected(url) {
                return true
            }
        }

        return false
    }

    private static func relativeComponents(of url: URL, under rootURL: URL, caseInsensitive: Bool) -> [String]? {
        let itemComponents = url.standardized.pathComponents
        let rootComponents = rootURL.standardized.pathComponents
        guard itemComponents.count > rootComponents.count else { return nil }
        for index in rootComponents.indices {
            if !nameMatches(itemComponents[index], rootComponents[index], caseInsensitive: caseInsensitive) {
                return nil
            }
        }
        return Array(itemComponents.dropFirst(rootComponents.count))
    }

    private static func nameMatches(_ lhs: String, _ rhs: String, caseInsensitive: Bool) -> Bool {
        caseInsensitive ? lhs.caseInsensitiveCompare(rhs) == .orderedSame : lhs == rhs
    }

    func scan(runningIdentifiers: Set<String>) -> [JunkCategory] {
        JunkCategoryID.allCases.map { categoryID in
            switch categoryID {
            case .userCaches:
                return scanUserCaches(runningIdentifiers: runningIdentifiers)
            case .temporaryFiles:
                return scanTemporaryFiles(runningIdentifiers: runningIdentifiers)
            case .logs, .developerCaches, .mlModelCaches, .xcodeJunk, .mailAttachments, .trash:
                return scanRelativeRootsCategory(categoryID, runningIdentifiers: runningIdentifiers)
            }
        }
    }

    private func scanUserCaches(runningIdentifiers: Set<String>) -> JunkCategory {
        let userRoot = scanRelativeRootsCategory(.userCaches, runningIdentifiers: runningIdentifiers, itemTag: "User Cache")
        let appCaches = scanAppCaches(runningIdentifiers: runningIdentifiers)
        return JunkCategory(
            id: .userCaches,
            items: Self.sortedItems(userRoot.items + appCaches.items),
            unreadableCount: userRoot.unreadableCount + appCaches.unreadableCount
        )
    }

    private func scanRelativeRootsCategory(
        _ categoryID: JunkCategoryID,
        runningIdentifiers: Set<String>,
        itemTag: String? = nil
    ) -> JunkCategory {
        var items: [JunkItem] = []
        var unreadableCount = 0

        for root in categoryID.relativeRoots {
            let rootURL = homeDirectory.appendingPathComponent(root, isDirectory: true)
            guard rootURL.lstatExists else { continue }
            guard rootURL.hasUnredirectedPath else { continue }

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: nil,
                    options: []
                )
            } catch {
                if !Self.isNotFoundError(error) {
                    unreadableCount += 1
                }
                continue
            }

            for child in children {
                let name = child.lastPathComponent
                guard name != ".DS_Store",
                      isDeletable(child),
                      let identity = FileIdentity(child) else {
                    continue
                }

                let measurement = child.measureAllocatedDisk()
                unreadableCount += measurement.unreadableCount
                guard measurement.bytes > 0 else { continue }

                var isInUse = false
                if categoryID == .userCaches {
                    isInUse = Self.isUsedByRunningApp(name: name, runningIdentifiers: runningIdentifiers) ||
                        Self.isDirectoryUsedByRunningApp(child, name: name, runningIdentifiers: runningIdentifiers)
                }
                let isSelected = categoryID.defaultSelected && !isInUse

                items.append(
                    JunkItem(
                        url: child,
                        name: name,
                        size: measurement.bytes,
                        identity: identity,
                        isInUse: isInUse,
                        isSelected: isSelected,
                        tag: itemTag
                    )
                )
            }
        }

        return JunkCategory(id: categoryID, items: Self.sortedItems(items), unreadableCount: unreadableCount)
    }

    private func scanAppCaches(runningIdentifiers: Set<String>) -> (items: [JunkItem], unreadableCount: Int) {
        var items: [JunkItem] = []
        var unreadableCount = 0

        // 1. Sandboxed container caches: Library/Containers/<id>/Data/Library/Caches/<child>
        let containersRoot = homeDirectory.appendingPathComponent("Library/Containers", isDirectory: true)
        if containersRoot.lstatExists && containersRoot.hasUnredirectedPath {
            do {
                let containers = try FileManager.default.contentsOfDirectory(
                    at: containersRoot,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                )
                for containerURL in containers {
                    let containerName = containerURL.lastPathComponent
                    guard containerName != ".DS_Store",
                          !Self.isProtectedName(containerName),
                          containerURL.hasUnredirectedPath,
                          let containerValues = try? containerURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                          containerValues.isSymbolicLink != true,
                          containerValues.isDirectory == true else {
                        continue
                    }

                    let cachesURL = containerURL.appendingPathComponent("Data/Library/Caches", isDirectory: true)
                    guard cachesURL.lstatExists, cachesURL.hasUnredirectedPath else { continue }

                    let children: [URL]
                    do {
                        children = try FileManager.default.contentsOfDirectory(
                            at: cachesURL,
                            includingPropertiesForKeys: nil,
                            options: []
                        )
                    } catch {
                        if !Self.isNotFoundError(error) {
                            unreadableCount += 1
                        }
                        continue
                    }

                    for child in children {
                        let childName = child.lastPathComponent
                        guard childName != ".DS_Store",
                              isDeletable(child),
                              let identity = FileIdentity(child) else {
                            continue
                        }

                        let measurement = child.measureAllocatedDisk()
                        unreadableCount += measurement.unreadableCount
                        guard measurement.bytes > 0 else { continue }

                        let isInUse = Self.isPathUsedByRunningApp(
                            ownerComponents: [containerName, childName],
                            runningIdentifiers: runningIdentifiers
                        )
                        items.append(
                            JunkItem(
                                url: child,
                                name: "\(containerName) — \(childName)",
                                size: measurement.bytes,
                                identity: identity,
                                isInUse: isInUse,
                                isSelected: JunkCategoryID.userCaches.defaultSelected && !isInUse,
                                tag: "App Cache"
                            )
                        )
                    }
                }
            } catch {
                if !Self.isNotFoundError(error) {
                    unreadableCount += 1
                }
            }
        }

        // 2. Allowlisted Electron/Chromium caches in Library/Application Support
        let appSupportRoot = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        if appSupportRoot.lstatExists && appSupportRoot.hasUnredirectedPath {
            walkApplicationSupport(
                directory: appSupportRoot,
                ancestors: [],
                depth: 1,
                runningIdentifiers: runningIdentifiers,
                items: &items,
                unreadableCount: &unreadableCount
            )
        }

        return (items, unreadableCount)
    }

    private func walkApplicationSupport(
        directory: URL,
        ancestors: [String],
        depth: Int,
        runningIdentifiers: Set<String>,
        items: inout [JunkItem],
        unreadableCount: inout Int
    ) {
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            )
        } catch {
            if !Self.isNotFoundError(error) {
                unreadableCount += 1
            }
            return
        }

        for child in children {
            let name = child.lastPathComponent
            guard name != ".DS_Store",
                  !name.hasPrefix("."),
                  !Self.isProtectedName(name),
                  child.hasUnredirectedPath else {
                continue
            }

            let values: URLResourceValues
            do {
                values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            } catch {
                if !Self.isNotFoundError(error) {
                    unreadableCount += 1
                }
                continue
            }
            guard values.isSymbolicLink != true, values.isDirectory == true else {
                continue
            }

            if depth >= 2, Self.chromiumCacheDirectoryNames.contains(name) {
                if Self.serviceWorkerOnlyCacheNames.contains(name), ancestors.last != "Service Worker" {
                    continue
                }
                guard isDeletable(child), let identity = FileIdentity(child) else {
                    continue
                }

                let measurement = child.measureAllocatedDisk()
                unreadableCount += measurement.unreadableCount
                guard measurement.bytes > 0 else { continue }

                let isInUse = Self.isPathUsedByRunningApp(
                    ownerComponents: ancestors,
                    runningIdentifiers: runningIdentifiers
                )
                let displayName = (ancestors + [name]).joined(separator: " / ")
                items.append(
                    JunkItem(
                        url: child,
                        name: displayName,
                        size: measurement.bytes,
                        identity: identity,
                        isInUse: isInUse,
                        isSelected: JunkCategoryID.userCaches.defaultSelected && !isInUse,
                        tag: "App Cache"
                    )
                )
            } else if depth < Self.applicationSupportMaxDepth,
                      !Self.applicationSupportSkippedDirectories.contains(name) {
                walkApplicationSupport(
                    directory: child,
                    ancestors: ancestors + [name],
                    depth: depth + 1,
                    runningIdentifiers: runningIdentifiers,
                    items: &items,
                    unreadableCount: &unreadableCount
                )
            }
        }
    }

    private func scanTemporaryFiles(runningIdentifiers: Set<String>) -> JunkCategory {
        var items: [JunkItem] = []
        var unreadableCount = 0
        let cutoff = now().addingTimeInterval(-Double(temporaryFileMinimumAgeDays) * 86_400)

        for rootURL in temporaryDirectories {
            guard rootURL.lstatExists else { continue }
            guard rootURL.hasUnredirectedPath else { continue }

            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: nil,
                    options: []
                )
            } catch {
                if !Self.isNotFoundError(error) {
                    unreadableCount += 1
                }
                continue
            }

            for child in children {
                let name = child.lastPathComponent
                guard name != ".DS_Store",
                      isDeletable(child),
                      let identity = FileIdentity(child) else {
                    continue
                }

                let measurement = child.measureAllocatedDisk(trackActivityDate: true)
                unreadableCount += measurement.unreadableCount
                guard measurement.bytes > 0,
                      let latestActivityDate = measurement.latestActivityDate,
                      latestActivityDate <= cutoff else {
                    continue
                }

                let isInUse = Self.isUsedByRunningApp(name: name, runningIdentifiers: runningIdentifiers)
                items.append(
                    JunkItem(
                        url: child,
                        name: name,
                        size: measurement.bytes,
                        identity: identity,
                        isInUse: isInUse,
                        isSelected: JunkCategoryID.temporaryFiles.defaultSelected && !isInUse
                    )
                )
            }
        }

        return JunkCategory(id: .temporaryFiles, items: Self.sortedItems(items), unreadableCount: unreadableCount)
    }

    private static func isDirectoryUsedByRunningApp(
        _ directoryURL: URL,
        name: String,
        runningIdentifiers: Set<String>
    ) -> Bool {
        guard !runningIdentifiers.isEmpty,
              let values = try? directoryURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isSymbolicLink != true,
              values.isDirectory == true,
              let children = try? FileManager.default.contentsOfDirectory(
                  at: directoryURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: []
              ) else {
            return false
        }

        return children.contains { child in
            guard let childValues = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  childValues.isSymbolicLink != true,
                  childValues.isDirectory == true else {
                return false
            }
            return isPathUsedByRunningApp(
                ownerComponents: [name, child.lastPathComponent],
                runningIdentifiers: runningIdentifiers
            )
        }
    }

    private static func sortedItems(_ items: [JunkItem]) -> [JunkItem] {
        items.sorted { first, second in
            if first.size != second.size {
                return first.size > second.size
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }
    }

    static func isNotFoundError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) {
            return true
        }
        return false
    }

    func clean(_ plan: JunkCleanPlan) -> JunkCleanReport {
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        let trashPath = trashURL.standardized.path
        let trashPrefix = trashPath.hasSuffix("/") ? trashPath : trashPath + "/"
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        var freedBytes: Int64 = 0
        var cleanedCount = 0
        var failedCount = 0
        var cleanedTrashCount = 0

        for item in plan.items {
            guard isDeletable(item.url),
                  FileIdentity(item.url) == item.identity else {
                failedCount += 1
                continue
            }

            let itemPath = item.url.standardized.path
            let isInTrash = caseInsensitive
                ? itemPath.lowercased().hasPrefix(trashPrefix.lowercased())
                : itemPath.hasPrefix(trashPrefix)

            var didRemove = false
            do {
                try removeItem(item.url)
                didRemove = true
            } catch {
                if isInTrash {
                    unlockItem(item.url)
                    if (try? removeItem(item.url)) != nil {
                        didRemove = true
                    }
                }
            }

            if didRemove && !item.url.lstatExists {
                cleanedCount += 1
                freedBytes += item.size
                if isInTrash {
                    cleanedTrashCount += 1
                }
            } else {
                failedCount += 1
            }
        }

        return JunkCleanReport(
            freedBytes: freedBytes,
            cleanedCount: cleanedCount,
            failedCount: failedCount,
            cleanedTrashCount: cleanedTrashCount
        )
    }
}

struct DiskMeasurement: Sendable {
    let bytes: Int64
    let unreadableCount: Int
    let latestActivityDate: Date?
}

extension URLResourceValues {
    var allocatedDiskBytes: Int64 {
        Int64(max(0, totalFileAllocatedSize ?? fileAllocatedSize ?? fileSize ?? 0))
    }

    var latestActivityDate: Date? {
        switch (contentModificationDate, contentAccessDate) {
        case (.some(let mod), .some(let acc)): max(mod, acc)
        case (.some(let mod), .none): mod
        case (.none, .some(let acc)): acc
        case (.none, .none): nil
        }
    }
}

extension URL {
    var lstatExists: Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    var volumeSupportsCaseSensitiveNames: Bool {
        (try? resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
    }

    func allocatedDiskSize() -> Int64 {
        measureAllocatedDisk().bytes
    }

    func measureAllocatedDisk(trackActivityDate: Bool = false) -> DiskMeasurement {
        var keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        if trackActivityDate {
            keys.insert(.contentModificationDateKey)
            keys.insert(.contentAccessDateKey)
        }

        let rootValues: URLResourceValues
        do {
            rootValues = try resourceValues(forKeys: keys)
        } catch {
            return DiskMeasurement(
                bytes: 0,
                unreadableCount: SystemJunkService.isNotFoundError(error) ? 0 : 1,
                latestActivityDate: nil
            )
        }

        guard rootValues.isSymbolicLink != true else {
            return DiskMeasurement(bytes: 0, unreadableCount: 0, latestActivityDate: nil)
        }

        if rootValues.isDirectory != true {
            return DiskMeasurement(
                bytes: rootValues.allocatedDiskBytes,
                unreadableCount: 0,
                latestActivityDate: trackActivityDate ? rootValues.latestActivityDate : nil
            )
        }

        if access(path, R_OK | X_OK) != 0 {
            let err = errno
            return DiskMeasurement(
                bytes: 0,
                unreadableCount: err == ENOENT ? 0 : 1,
                latestActivityDate: nil
            )
        }

        var unreadableCount = 0
        guard let enumerator = FileManager.default.enumerator(
            at: self,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, error in
                if !SystemJunkService.isNotFoundError(error) {
                    unreadableCount += 1
                }
                return true
            }
        ) else {
            return DiskMeasurement(bytes: 0, unreadableCount: 1, latestActivityDate: nil)
        }

        var total: Int64 = 0
        var latestDate: Date? = trackActivityDate ? rootValues.latestActivityDate : nil
        for case let entry as URL in enumerator {
            let values: URLResourceValues
            do {
                values = try entry.resourceValues(forKeys: keys)
            } catch {
                if !SystemJunkService.isNotFoundError(error) {
                    unreadableCount += 1
                }
                continue
            }

            guard values.isSymbolicLink != true else { continue }

            if trackActivityDate, let entryDate = values.latestActivityDate {
                latestDate = latestDate.map { max($0, entryDate) } ?? entryDate
            }

            guard values.isDirectory != true else { continue }
            total += values.allocatedDiskBytes
        }

        return DiskMeasurement(
            bytes: total,
            unreadableCount: unreadableCount,
            latestActivityDate: latestDate
        )
    }
}
