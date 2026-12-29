import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct LargeOldFilesView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @FocusState private var focusedSort: LargeFileSort?
    private let theme = SectionTheme.largeOldFiles

    private var visibleFiles: [LargeOldFile] {
        filterAndSortLargeOldFiles(
            state.largeOldFiles,
            kind: state.largeOldSelectedKind,
            oldOnly: state.largeOldOnlyOld,
            query: search,
            sort: state.largeOldSort
        )
    }

    var body: some View {
        Group {
            if state.isRemovingLargeOldFiles {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Moving to Trash…",
                    message: "Moving selected large files to Trash.",
                    theme: theme
                )
            } else if state.isScanningLargeOldFiles {
                ZStack {
                    ApplicationProgressView(
                        symbol: "magnifyingglass",
                        title: "Searching your home folder…",
                        message: "\(state.largeOldScanCheckedCount) \(state.largeOldScanCheckedCount == 1 ? "item" : "items") checked",
                        theme: theme
                    )

                    VStack {
                        Spacer()
                        Button {
                            state.stopLargeOldFilesScan()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.18))
                        .font(.system(size: 13, weight: .medium))
                        .padding(.bottom, 52)
                    }
                }
            } else {
                switch state.largeOldFilesStage {
                case .intro:
                    introView
                case .results:
                    resultsView
                case .done(let report):
                    doneView(report)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.largeOldRemovalConfirmation) { plan in
            LargeOldRemovalConfirmationSheet(plan: plan) {
                state.largeOldRemovalConfirmation = nil
            } confirm: {
                Task { await state.confirmRemoveLargeOldFiles(plan) }
            }
        }
    }

    private var introView: some View {
        VStack(spacing: 22) {
            Spacer()
            heroEmblem(symbol: "folder.fill")
            VStack(spacing: 8) {
                Text("Large & Old Files")
                    .font(.system(size: 30, weight: .semibold))
                Text("Find big files you forgot about — old downloads,\nvideos, disk images and model checkpoints.")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 8) {
                ForEach(LargeFileThreshold.allCases) { threshold in
                    let isSelected = state.largeOldMinThreshold == threshold
                    Button {
                        state.largeOldMinThreshold = threshold
                    } label: {
                        Text(threshold.pillLabel)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(HeaderPillStyle(fill: isSelected ? 0.30 : 0.10))
                    .overlay {
                        if isSelected {
                            Capsule().strokeBorder(theme.accent.opacity(0.75), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }

            Button("Scan") {
                Task { await state.scanLargeOldFiles() }
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))

            Label(
                "App data, Photos and Music libraries, the Trash and iCloud-only files are never listed.",
                systemImage: "lock.fill"
            )
            .font(.caption)
            .foregroundStyle(theme.secondary.opacity(0.9))
            .multilineTextAlignment(.center)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func doneView(_ report: LargeOldRemovalReport) -> some View {
        let subtitle: String
        if report.failedCount > 0 {
            let noun = report.failedCount == 1 ? "1 file" : "\(report.failedCount) files"
            subtitle = "\(noun) could not be moved to Trash."
        } else {
            subtitle = "Empty the Trash (bottom-left) to get the space back."
        }

        let fileNoun = report.movedCount == 1 ? "file" : "files"
        return VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: report.failedCount > 0 ? "exclamationmark" : "checkmark")
            VStack(spacing: 8) {
                Text("\(report.movedCount) \(fileNoun) · \(formattedSize(report.freedBytes)) moved to Trash")
                    .font(.system(size: 28, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }

            if !report.failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.failures.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "exclamationmark.circle")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text(report.failures[index])
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .scrollIndicators(.never)
                .frame(maxWidth: 560, maxHeight: 160)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppPalette.border) }
            }

            if report.hasPermissionError {
                let message = FullDiskAccessService.permissionErrorMessage(
                    context: "macOS protects certain folders.",
                    status: state.fullDiskAccessStatus,
                    isAdHocSigned: state.isAdHocSigned
                )
                VStack(spacing: 8) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)

                    if state.fullDiskAccessStatus != .granted {
                        Button("Open Full Disk Access…") {
                            state.openFullDiskAccessSettings()
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.18))
                        .font(.system(size: 13, weight: .medium))
                    }
                }
            }

            Button("Done") {
                state.dismissLargeOldFilesDone()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heroEmblem(symbol: String) -> some View {
        ZStack {
            RadialGradient(
                colors: [theme.accent.opacity(0.32), .clear],
                center: .center,
                startRadius: 30,
                endRadius: 112
            )

            Circle()
                .strokeBorder(.white.opacity(0.20), lineWidth: 2)
                .frame(width: 162, height: 162)

            Image(systemName: symbol)
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 134, height: 134)
                .background {
                    Circle().fill(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom)
                    )
                }
                .overlay { Circle().strokeBorder(.white.opacity(0.28)) }
        }
        .frame(width: 224, height: 224)
        .accessibilityHidden(true)
    }

    private var resultsView: some View {
        let ageFiles = filterLargeOldFilesByAge(state.largeOldFiles, oldOnly: state.largeOldOnlyOld)
        let items = filterAndSortLargeOldFiles(
            state.largeOldFiles,
            kind: state.largeOldSelectedKind,
            oldOnly: state.largeOldOnlyOld,
            query: search,
            sort: state.largeOldSort
        )
        return VStack(spacing: 16) {
            header(ageFiles: ageFiles)
            HStack(alignment: .top, spacing: 16) {
                kindSidebar(ageFiles: ageFiles)
                    .frame(minWidth: 240, idealWidth: 265, maxWidth: 300, maxHeight: .infinity)
                fileListCard(items)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            }
            .disabled(state.isLargeOldBusy)
            footer(visibleItems: items)
        }
    }

    private func header(ageFiles: [LargeOldFile]) -> some View {
        let totalSize = ageFiles.reduce(0) { $0 + $1.size }
        let fileCount = ageFiles.count
        let subtitleSuffix = state.largeOldOnlyOld ? " · not opened in a year" : ""

        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(formattedSize(totalSize))
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                    Text("in \(fileCount) \(fileCount == 1 ? "file" : "files") larger than \(state.largeOldMinThreshold.limitLabel)\(subtitleSuffix)")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                    if state.largeOldScanWasPartial {
                        Label("Scan stopped early — results are incomplete", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.35))
                            .lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    state.toggleLargeOldOnlyOld()
                } label: {
                    Label(
                        "Not opened in a year",
                        systemImage: state.largeOldOnlyOld ? "checkmark.circle.fill" : "circle"
                    )
                }
                .buttonStyle(HeaderPillStyle(fill: state.largeOldOnlyOld ? 0.26 : 0.08))
                .fixedSize()
                .help("Show only files not opened in over a year")
                .disabled(state.isLargeOldBusy)
                .accessibilityAddTraits(state.largeOldOnlyOld ? [.isSelected] : [])

                Button("Change size") {
                    search = ""
                    state.resetLargeOldFilesToIntro()
                }
                .buttonStyle(HeaderPillStyle(fill: 0.10))
                .fixedSize()
                .disabled(state.isLargeOldBusy)
                .help("Pick a different minimum file size")

                Button {
                    Task { await state.scanLargeOldFiles() }
                } label: {
                    Label("Scan again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isLargeOldBusy)
                .opacity(state.isLargeOldBusy ? 0.72 : 1)
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    private func kindSidebar(ageFiles: [LargeOldFile]) -> some View {
        let totalSize = ageFiles.reduce(0) { $0 + $1.size }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                kindRow(
                    kind: nil,
                    title: "All Files",
                    symbol: "folder.fill",
                    tint: theme.accent,
                    count: ageFiles.count,
                    size: totalSize
                )

                ForEach(LargeFileKind.allCases) { kind in
                    let matching = ageFiles.filter { $0.kind == kind }
                    if !matching.isEmpty {
                        let total = matching.reduce(0) { $0 + $1.size }
                        kindRow(
                            kind: kind,
                            title: kind.title,
                            symbol: kind.symbol,
                            tint: kind.tintColor,
                            count: matching.count,
                            size: total
                        )
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .accessibilityLabel("Large File Kinds")
    }

    private func kindRow(
        kind: LargeFileKind?,
        title: String,
        symbol: String,
        tint: Color,
        count: Int,
        size: Int64
    ) -> some View {
        let isFocused = state.largeOldSelectedKind == kind
        return Button {
            state.largeOldSelectedKind = kind
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text("\(count) \(count == 1 ? "file" : "files")")
                        .font(.caption2)
                        .foregroundStyle(theme.secondary)
                }

                Spacer(minLength: 4)

                Text(formattedSize(size))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isFocused ? AppPalette.selected : AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isFocused ? [.isSelected] : [])
    }

    private func fileListCard(_ items: [LargeOldFile]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                sortControls
                searchField
                Spacer(minLength: 4)
                if state.largeOldSelectedCount > 0 {
                    Button("Deselect all") {
                        state.clearLargeOldFileSelection()
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.12))
                    .font(.caption.weight(.medium))
                }
            }

            Divider().overlay(AppPalette.border)

            if state.largeOldFiles.isEmpty {
                ContentUnavailableView(
                    "No Large Files Found",
                    systemImage: "checkmark.circle",
                    description: Text("No files larger than \(state.largeOldMinThreshold.limitLabel) were found in your home folder.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "magnifyingglass",
                    description: Text("Try clearing the search filter, changing the file kind, or turning off \"Not opened in a year\".")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { file in
                            fileRow(file)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Large & Old Files")
            }
        }
        .padding(16)
    }

    private var sortControls: some View {
        HStack(spacing: 6) {
            Text("Sort")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .accessibilityHidden(true)

            ForEach(LargeFileSort.allCases) { option in
                Button {
                    state.largeOldSort = option
                } label: {
                    Text(option.rawValue)
                }
                .buttonStyle(HeaderPillStyle(fill: state.largeOldSort == option ? 0.26 : 0.08))
                .focused($focusedSort, equals: option)
                .accessibilityLabel("Sort by \(option.rawValue.lowercased())")
                .accessibilityAddTraits(state.largeOldSort == option ? [.isSelected] : [])
            }
        }
        .font(.system(size: 12.5, weight: .medium))
        .fixedSize()
        .onMoveCommand { direction in
            let cases = LargeFileSort.allCases
            guard let currentIndex = cases.firstIndex(of: state.largeOldSort) else { return }
            switch direction {
            case .left:
                state.largeOldSort = cases[max(0, currentIndex - 1)]
            case .right:
                state.largeOldSort = cases[min(cases.count - 1, currentIndex + 1)]
            default:
                return
            }
            focusedSort = state.largeOldSort
        }
    }

    private var searchField: some View {
        let prompt = Text("Filter files").foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            TextField("Filter files", text: $search, prompt: prompt)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(minWidth: 140, idealWidth: 175, maxWidth: 210)
        .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    private func fileRow(_ file: LargeOldFile) -> some View {
        let isOld = file.isOld()
        let parentPath = file.url.deletingLastPathComponent().displayPath

        return HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { file.isSelected },
                set: { state.setLargeOldFileSelected(file.url, selected: $0) }
            )) {
                EmptyView()
            }
            .toggleStyle(SelectionCheckboxStyle())
            .labelsHidden()

            Image(systemName: file.kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(file.kind.tintColor.gradient, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(parentPath)
                    .font(.caption2)
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(formatFileAge(file.lastUsed))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isOld ? Color(red: 1.0, green: 0.72, blue: 0.30) : theme.secondary)
                .frame(minWidth: 88, alignment: .trailing)

            Text(formattedSize(file.size))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)
                .frame(minWidth: 68, alignment: .trailing)

            FinderRevealButton(url: file.url)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            }
            Button("Quick Look") {
                quickLook(url: file.url)
            }
        }
    }

    private func footer(visibleItems: [LargeOldFile]) -> some View {
        let count = state.largeOldSelectedCount
        let selectedSize = state.largeOldSelectedSize
        let visibleURLs = Set(visibleItems.map(\.url))
        let hiddenCount = state.largeOldFiles.filter { $0.isSelected && !visibleURLs.contains($0.url) }.count

        let caption: String
        if count == 0 {
            caption = "Select files to move to Trash"
        } else {
            let noun = count == 1 ? "file" : "files"
            var text = "\(count) \(noun) · \(formattedSize(selectedSize)) to Trash"
            if hiddenCount > 0 {
                text += " · \(hiddenCount) not shown in this view"
            }
            caption = text
        }

        return VStack(spacing: 9) {
            Button("Trash Files") {
                state.requestRemoveLargeOldFiles(visibleURLs: visibleURLs)
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(
                count == 0
                    || state.isLargeOldBusy
                    || state.isEmptyingTrash
                    || state.isRemoving
                    || state.isCleaningJunk
                    || state.isRemovingOrphans
                    || state.isSlimmingApps
            )

            Text(caption)
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
    }

    private func quickLook(url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-p", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

private struct LargeOldRemovalConfirmationSheet: View {
    let plan: LargeOldRemovalPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.largeOldFiles

    var body: some View {
        let noun = plan.itemCount == 1 ? "file" : "files"
        RemovalDialog(
            title: "Move \(plan.itemCount) \(noun) to Trash?",
            summary: "\(formattedSize(plan.totalSize)) will be moved to Trash",
            symbol: "trash",
            symbolColor: theme.accent,
            theme: theme
        ) {
            Text(
                plan.itemCount == 1
                    ? "You can put it back from the Trash until you empty it."
                    : "You can put them back from the Trash until you empty it."
            )
            .font(.callout)
            .foregroundStyle(theme.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if plan.hiddenSelectedCount > 0 {
                let verb = plan.hiddenSelectedCount == 1 ? "is" : "are"
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("\(plan.hiddenSelectedCount) of them \(verb) hidden by the current filter.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.items) { item in
                        HStack(spacing: 8) {
                            Label(item.url.displayPath, systemImage: item.kind.symbol)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(theme.secondary)
                            Spacer(minLength: 8)
                            Text(formattedSize(item.size))
                                .monospacedDigit()
                                .foregroundStyle(theme.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)
            Button("Move to Trash", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private extension LargeFileKind {
    var tintColor: Color {
        switch self {
        case .video: Color(red: 226.0 / 255, green: 74.0 / 255, blue: 106.0 / 255)
        case .archive: Color(red: 201.0 / 255, green: 138.0 / 255, blue: 42.0 / 255)
        case .installer: Color(red: 106.0 / 255, green: 111.0 / 255, blue: 224.0 / 255)
        case .model: Color(red: 217.0 / 255, green: 108.0 / 255, blue: 43.0 / 255)
        case .audio: Color(red: 47.0 / 255, green: 181.0 / 255, blue: 124.0 / 255)
        case .image: Color(red: 43.0 / 255, green: 156.0 / 255, blue: 196.0 / 255)
        case .document: Color(red: 79.0 / 255, green: 134.0 / 255, blue: 232.0 / 255)
        case .other: Color(red: 125.0 / 255, green: 125.0 / 255, blue: 140.0 / 255)
        }
    }
}
