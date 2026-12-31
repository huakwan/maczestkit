import Darwin
import Foundation

struct SystemStorageService: Sendable {
    var volumeURL: URL = URL(fileURLWithPath: "/", isDirectory: true)
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var volumesDirectory: URL = URL(fileURLWithPath: "/Volumes", isDirectory: true)
    var uid: uid_t = getuid()
    var unlockItem: @Sendable (URL) -> Void = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = ["-R", "nouchg", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    static var current: Self { Self() }

    func diskSpace() -> DiskSpaceInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        let queryURL = URL(fileURLWithPath: volumeURL.path, isDirectory: true)
        guard let values = try? queryURL.resourceValues(forKeys: keys),
              let totalInt = values.volumeTotalCapacity,
              totalInt > 0 else {
            return nil
        }

        let total = Int64(totalInt)
        let baseAvailable = Int64(max(0, values.volumeAvailableCapacity ?? 0))
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage,
           important >= baseAvailable, important <= total {
            available = important
        } else {
            available = baseAvailable
        }

        let name = values.volumeName.flatMap { $0.isEmpty ? nil : $0 } ?? "Macintosh HD"
        return DiskSpaceInfo(name: name, totalBytes: total, availableBytes: available)
    }

    func trashDirectories() -> [URL] {
        var directories = [homeDirectory.appendingPathComponent(".Trash", isDirectory: true)]
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey]
        guard let volumeEntries = try? FileManager.default.contentsOfDirectory(
            at: volumesDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return directories
        }

        for volume in volumeEntries {
            guard let volumeValues = try? volume.resourceValues(forKeys: keys),
                  volumeValues.isSymbolicLink != true,
                  volumeValues.isDirectory == true else {
                continue
            }
            let trash = volume.appendingPathComponent(".Trashes/\(uid)", isDirectory: true)
            if let trashValues = try? trash.resourceValues(forKeys: keys),
               trashValues.isSymbolicLink != true,
               trashValues.isDirectory == true {
                directories.append(trash)
            }
        }
        return directories
    }

    func trashSignature() -> UInt64 {
        trashDirectories().reduce(0 as UInt64) { hash, directory in
            var st = stat()
            guard lstat(directory.path, &st) == 0 else { return hash }
            let sec = UInt64(bitPattern: Int64(st.st_mtimespec.tv_sec))
            let nsec = UInt64(bitPattern: Int64(st.st_mtimespec.tv_nsec))
            let links = UInt64(st.st_nlink)
            let entryHash = (sec &* 1_000_000_007) ^ nsec ^ links
            return hash &* 31 &+ entryHash
        }
    }

    func trashStatus() -> TrashStatus {
        let directories = trashDirectories()
        guard let primary = directories.first else {
            return .available(bytes: 0, itemCount: 0)
        }

        do {
            _ = try FileManager.default.contentsOfDirectory(
                at: primary,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            if isPermissionDenied(error) {
                return .needsAccess
            }
        }

        var totalBytes: Int64 = 0
        var totalItems = 0
        for directory in directories {
            guard let rawItems = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                continue
            }
            let items = rawItems.filter { !Self.isIgnoredTrashEntry($0) }
            totalItems += items.count
            for item in items {
                totalBytes += item.allocatedDiskSize()
            }
        }
        return .available(bytes: totalBytes, itemCount: totalItems)
    }

    func emptyTrash() -> EmptyTrashResult {
        var freedBytes: Int64 = 0
        var removedCount = 0
        var failedCount = 0

        for directory in trashDirectories() {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                continue
            }
            for item in items where !Self.isIgnoredTrashEntry(item) {
                let itemSize = item.allocatedDiskSize()
                let wasSymlink = isSymbolicLink(item)
                do {
                    try FileManager.default.removeItem(at: item)
                } catch {
                    if !wasSymlink {
                        unlockItem(item)
                        try? FileManager.default.removeItem(at: item)
                    }
                }

                if entryExists(item) {
                    failedCount += 1
                } else {
                    freedBytes += itemSize
                    removedCount += 1
                }
            }
        }

        return EmptyTrashResult(
            freedBytes: freedBytes,
            removedCount: removedCount,
            failedCount: failedCount
        )
    }

    private static func isIgnoredTrashEntry(_ url: URL) -> Bool {
        url.lastPathComponent == ".DS_Store"
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private func entryExists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        var candidates: [NSError] = [nsError]
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            candidates.append(underlying)
        }
        for candidate in candidates {
            let isCocoa = candidate.domain == NSCocoaErrorDomain && candidate.code == NSFileReadNoPermissionError
            let isPOSIX = candidate.domain == NSPOSIXErrorDomain
                && (candidate.code == Int(EPERM) || candidate.code == Int(EACCES))
            if isCocoa || isPOSIX {
                return true
            }
        }
        return false
    }
}
