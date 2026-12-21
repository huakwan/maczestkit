import Foundation

enum JunkCategoryID: String, CaseIterable, Identifiable, Hashable, Sendable {
    case userCaches
    case logs
    case developerCaches
    case mlModelCaches
    case xcodeJunk
    case mailAttachments
    case temporaryFiles
    case trash

    var id: Self { self }

    var title: String {
        switch self {
        case .userCaches: "Cache Files"
        case .logs: "User Log Files"
        case .developerCaches: "Developer Caches"
        case .mlModelCaches: "ML Model Caches"
        case .xcodeJunk: "Xcode Junk"
        case .mailAttachments: "Mail Attachments"
        case .temporaryFiles: "Temporary Files"
        case .trash: "Trash"
        }
    }

    var detail: String {
        switch self {
        case .userCaches: "User, sandboxed, and Electron/Chromium caches rebuilt automatically"
        case .logs: "App activity and crash logs"
        case .developerCaches: "npm, pnpm, Yarn, Bun, uv, Cargo, and Gradle caches"
        case .mlModelCaches: "Hugging Face and PyTorch models — re-downloaded when needed"
        case .xcodeJunk: "DerivedData, DeviceSupport, Previews, and simulator caches"
        case .mailAttachments: "Downloaded Mail attachments saved locally"
        case .temporaryFiles: "System temp files and caches untouched for 7+ days"
        case .trash: "Items currently in your Trash"
        }
    }

    var symbol: String {
        switch self {
        case .userCaches: "sparkles"
        case .logs: "doc.text"
        case .developerCaches: "terminal"
        case .mlModelCaches: "brain"
        case .xcodeJunk: "hammer"
        case .mailAttachments: "envelope"
        case .temporaryFiles: "clock.arrow.circlepath"
        case .trash: "trash"
        }
    }

    var relativeRoots: [String] {
        switch self {
        case .userCaches: ["Library/Caches"]
        case .logs: ["Library/Logs"]
        case .developerCaches: [
            ".npm/_cacache",
            "Library/pnpm/store",
            ".pnpm-store",
            ".cache/uv",
            ".bun/install/cache",
            ".cargo/registry/cache",
            ".yarn/berry/cache",
            ".gradle/caches",
            ".gradle/wrapper/dists"
        ]
        case .mlModelCaches: [".cache/huggingface", ".cache/torch"]
        case .xcodeJunk: [
            "Library/Developer/Xcode/DerivedData",
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/Xcode/watchOS DeviceSupport",
            "Library/Developer/Xcode/tvOS DeviceSupport",
            "Library/Developer/Xcode/visionOS DeviceSupport",
            "Library/Developer/Xcode/UserData/Previews",
            "Library/Developer/CoreSimulator/Caches"
        ]
        case .mailAttachments: ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads"]
        case .temporaryFiles: []
        case .trash: [".Trash"]
        }
    }

    var defaultSelected: Bool {
        switch self {
        case .userCaches, .logs, .xcodeJunk, .trash:
            true
        case .developerCaches, .mlModelCaches, .mailAttachments, .temporaryFiles:
            false
        }
    }
}

enum JunkSelectionState: Equatable, Sendable {
    case none
    case mixed
    case all
}

struct JunkItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let size: Int64
    let identity: FileIdentity
    let isInUse: Bool
    var isSelected: Bool
    var tag: String? = nil

    var id: URL { url }
}

struct JunkCategory: Identifiable, Hashable, Sendable {
    let id: JunkCategoryID
    var items: [JunkItem]
    var unreadableCount: Int = 0

    var isIncomplete: Bool {
        unreadableCount > 0
    }

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var selectedSize: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    var selectedCount: Int {
        items.filter(\.isSelected).count
    }

    var hasInUseItems: Bool {
        items.contains(where: \.isInUse)
    }

    var selectionState: JunkSelectionState {
        let count = selectedCount
        if count == 0 {
            return .none
        } else if count == items.count {
            return .all
        } else {
            return .mixed
        }
    }

    func filteredItems(matching query: String) -> [JunkItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.name.localizedStandardContains(trimmed) ||
                $0.url.displayPath.localizedStandardContains(trimmed) ||
                ($0.tag?.localizedStandardContains(trimmed) == true)
        }
    }
}

struct JunkCleanPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [JunkItem]
    let trashItemCount: Int

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var itemCount: Int {
        items.count
    }

    var inUseItemCount: Int {
        items.filter(\.isInUse).count
    }
}

struct JunkCleanReport: Equatable, Sendable {
    let freedBytes: Int64
    let cleanedCount: Int
    let failedCount: Int
    let cleanedTrashCount: Int

    init(
        freedBytes: Int64,
        cleanedCount: Int,
        failedCount: Int,
        cleanedTrashCount: Int = 0
    ) {
        self.freedBytes = freedBytes
        self.cleanedCount = cleanedCount
        self.failedCount = failedCount
        self.cleanedTrashCount = cleanedTrashCount
    }
}

enum JunkStage: Equatable, Sendable {
    case intro
    case results
    case done(JunkCleanReport)
}
