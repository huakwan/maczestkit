import Foundation

struct DiskSpaceInfo: Equatable, Sendable {
    let name: String
    let totalBytes: Int64
    let availableBytes: Int64

    var usedBytes: Int64 {
        max(0, totalBytes - availableBytes)
    }

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    var freeFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(availableBytes) / Double(totalBytes)))
    }

    var freePercent: Int {
        Int((freeFraction * 100).rounded())
    }

    var isNearlyFull: Bool {
        usedFraction > 0.9
    }
}

enum TrashStatus: Equatable, Sendable {
    case loading
    case needsAccess
    case available(bytes: Int64, itemCount: Int)

    var hasItems: Bool {
        if case .available(let bytes, let itemCount) = self {
            return bytes > 0 || itemCount > 0
        }
        return false
    }
}

struct EmptyTrashResult: Equatable, Sendable {
    let freedBytes: Int64
    let removedCount: Int
    let failedCount: Int
}
