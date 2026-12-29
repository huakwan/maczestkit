import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct OrphanedFilesView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @LocalState private var sort = Sort.size
    @LocalState private var showNeedsReview = false
    @FocusState private var focusedSort: Sort?
    private let theme = SectionTheme.orphanedFiles

    private enum Sort: String, CaseIterable {
        case size = "Size"
        case name = "Name"
    }

    private var needsReviewCount: Int {
        state.orphanedFiles.filter { $0.confidence == .needsReview }.count
    }

    private var visibleFiles: [OrphanedFile] {
        let scoped = showNeedsReview
            ? state.orphanedFiles
            : state.orphanedFiles.filter { $0.confidence == .likely }
        return filterOrphanedFiles(scoped, matching: search).sorted { first, second in
            if first.confidence != second.confidence {
                return first.confidence < second.confidence
            }
            if sort == .size, first.size != second.size {
                return first.size > second.size
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if state.isRemovingOrphans {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Moving to Trash…",
                    message: "Moving selected orphaned items to Trash.",
                    theme: theme
                )
            } else if state.isScanningOrphans {
                ApplicationProgressView(
                    symbol: "folder.badge.questionmark",
                    title: "Looking for orphaned files…",
                    message: "Checking Library folders for leftovers from uninstalled apps.",
                    theme: theme
                )
            } else {
                switch state.orphanedStage {
                case .intro:
                    introView
                case .results:
                    resultsView
                case .done(let report):
                    doneView(report)
                case .error(let message):
                    errorView(message)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.orphanedRemovalConfirmation) { plan in
            OrphanedRemovalConfirmationSheet(plan: plan) {
                state.orphanedRemovalConfirmation = nil
            } confirm: {
                Task { await state.confirmRemoveOrphanedFiles(plan) }
            }
        }
    }

    private var introView: some View {
        VStack(spacing: 24) {
            Spacer()
            heroEmblem(symbol: "folder.badge.questionmark")
            VStack(spacing: 8) {
                Text("Orphaned Files")
                    .font(.system(size: 30, weight: .semibold))
                Text("Find leftover support files, preferences, and containers\nfrom apps you have already uninstalled.")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Scan") {
                Task { await state.scanOrphanedFiles() }
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func doneView(_ report: OrphanedRemovalReport) -> some View {
        let subtitle: String
        if report.failedCount > 0 {
            let noun = report.failedCount == 1 ? "1 item" : "\(report.failedCount) items"
            subtitle = "\(noun) could not be moved to Trash."
        } else {
            subtitle = "You can put items back from Trash anytime."
        }

        return VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: report.failedCount > 0 ? "exclamationmark" : "checkmark")
            VStack(spacing: 8) {
                Text("\(formattedSize(report.freedBytes)) moved to Trash")
                    .font(.system(size: 30, weight: .semibold))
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
                    context: "macOS protects folders such as Containers and Preferences.",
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
                state.dismissOrphanedDone()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: "exclamationmark.triangle")
            VStack(spacing: 8) {
                Text("Scan Stopped for Safety")
                    .font(.system(size: 30, weight: .semibold))
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            Button("Try Again") {
                Task { await state.scanOrphanedFiles() }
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
        VStack(spacing: 16) {
            header
            reviewBanner
            listCard
                .disabled(state.isOrphanBusy)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    let scope = showNeedsReview ? state.orphanedFiles : state.orphanedFiles.filter { $0.confidence == .likely }
                    let scopeSize = scope.reduce(0) { $0 + $1.size }
                    Text("\(scope.count) orphaned \(scope.count == 1 ? "item" : "items")")
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                    Text("\(formattedSize(scopeSize)) total across user Library folders")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                searchField
                    .padding(.trailing, 4)
                sortControls
                    .padding(.trailing, 4)
                Button {
                    Task { await state.scanOrphanedFiles() }
                } label: {
                    Label("Scan again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.15))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isOrphanBusy)
                .opacity(state.isOrphanBusy ? 0.72 : 1)
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    private var searchField: some View {
        let prompt = Text("Filter items").foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            TextField("Filter items", text: $search, prompt: prompt)
                .textFieldStyle(.plain)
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
        .frame(minWidth: 140, idealWidth: 180, maxWidth: 195)
        .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    private var sortControls: some View {
        HStack(spacing: 6) {
            Text("Sort")
                .foregroundStyle(theme.secondary)
                .accessibilityHidden(true)

            ForEach(Sort.allCases, id: \.self) { option in
                Button {
                    sort = option
                } label: {
                    Text(option.rawValue)
                }
                .buttonStyle(HeaderPillStyle(fill: sort == option ? 0.26 : 0.08))
                .focused($focusedSort, equals: option)
                .accessibilityLabel("Sort by \(option.rawValue.lowercased())")
                .accessibilityAddTraits(sort == option ? [.isSelected] : [])
            }
        }
        .fixedSize()
        .onMoveCommand { direction in
            switch direction {
            case .left: sort = .size
            case .right: sort = .name
            default: return
            }
            focusedSort = sort
        }
    }

    private var reviewBanner: some View {
        let items = visibleFiles
        let allVisibleSelected = !items.isEmpty && items.allSatisfy(\.isSelected)

        return HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            Text("Review each item before moving it to Trash. Nothing is selected automatically.")
                .font(.caption)
                .foregroundStyle(theme.secondary)
            Spacer()
            if !items.isEmpty {
                Button(allVisibleSelected ? "Unselect all" : "Select all") {
                    state.setOrphansSelected(Set(items.map(\.url)), selected: !allVisibleSelected)
                }
                .buttonStyle(HeaderPillStyle(fill: 0.12))
                .font(.caption.weight(.medium))
            }
            if needsReviewCount > 0 {
                Button(showNeedsReview ? "Hide unverified (\(needsReviewCount))" : "Show \(needsReviewCount) needing review") {
                    showNeedsReview.toggle()
                    if !showNeedsReview {
                        state.deselectOrphans(confidence: .needsReview)
                    }
                }
                .buttonStyle(HeaderPillStyle(fill: showNeedsReview ? 0.24 : 0.12))
                .font(.caption.weight(.medium))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(AppPalette.border) }
    }

    private var listCard: some View {
        let items = visibleFiles

        return Group {
            if state.orphanedFiles.isEmpty {
                ContentUnavailableView(
                    "No Orphaned Files Found",
                    systemImage: "checkmark.circle",
                    description: Text("No leftover files from uninstalled apps were detected.")
                )
            } else if items.isEmpty, !showNeedsReview, search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView(
                    "No Verified Orphaned Files",
                    systemImage: "checkmark.shield",
                    description: Text("Only \(needsReviewCount) unverified \(needsReviewCount == 1 ? "item was" : "items were") found. Use \"Show \(needsReviewCount) needing review\" above to inspect them manually.")
                )
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different file name, folder, or Library location.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            orphanRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Orphaned Files")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func orphanRow(_ item: OrphanedFile) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { item.isSelected },
                set: { state.setOrphanSelected(item.url, selected: $0) }
            )) {
                EmptyView()
            }
            .toggleStyle(SelectionCheckboxStyle())
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.url.displayPath)
                    .font(.caption2)
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.confidence == .needsReview {
                Text("Needs review")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.14), in: Capsule())
            }

            Text(item.location)
                .font(.caption2.weight(.medium))
                .foregroundStyle(theme.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AppPalette.selected.opacity(0.65), in: Capsule())

            Text(formattedSize(item.size))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)
                .frame(minWidth: 64, alignment: .trailing)

            FinderRevealButton(url: item.url)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private var footer: some View {
        let count = state.orphanedSelectedCount
        let selectedSize = state.orphanedSelectedSize

        return VStack(spacing: 9) {
            Button("Trash Files") {
                state.requestRemoveOrphanedFiles()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(
                count == 0 || state.isOrphanBusy || state.isRemoving || state.isCleaningJunk || state.isEmptyingTrash
            )

            Text(count == 0
                 ? "Select orphaned files to move to Trash"
                 : "\(count) \(count == 1 ? "item" : "items") · \(formattedSize(selectedSize)) to Trash")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
    }
}

private struct OrphanedRemovalConfirmationSheet: View {
    let plan: OrphanedRemovalPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.orphanedFiles

    var body: some View {
        RemovalDialog(
            title: "Move \(plan.itemCount) orphaned \(plan.itemCount == 1 ? "item" : "items") to Trash?",
            summary: "\(formattedSize(plan.totalSize)) will be moved to Trash",
            symbol: "trash",
            symbolColor: theme.accent,
            theme: theme
        ) {
            Text("Items will be moved to the Trash so you can put them back if needed.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.items) { item in
                        HStack(spacing: 8) {
                            Label(item.url.displayPath, systemImage: "doc")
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
        }
    }
}
