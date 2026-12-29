import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct LaunchServicesView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @LocalState private var filter: LaunchServiceFilter = .all
    @LocalState private var sort: Sort = .orphaned
    @FocusState private var focusedSort: Sort?
    private let theme = SectionTheme.launchServices

    private enum Sort: String, CaseIterable {
        case orphaned = "Orphaned"
        case status = "Status"
        case name = "Name"
    }

    private var visibleItems: [LaunchServiceItem] {
        filterLaunchServices(state.launchServices, filter: filter, search: search).sorted { first, second in
            switch sort {
            case .orphaned:
                if first.isOrphaned != second.isOrphaned {
                    return first.isOrphaned && !second.isOrphaned
                }
                if first.status.sortPriority != second.status.sortPriority {
                    return first.status.sortPriority < second.status.sortPriority
                }
            case .status:
                if first.status.sortPriority != second.status.sortPriority {
                    return first.status.sortPriority < second.status.sortPriority
                }
                if first.isOrphaned != second.isOrphaned {
                    return first.isOrphaned && !second.isOrphaned
                }
            case .name:
                break
            }
            let order = first.label.localizedStandardCompare(second.label)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if state.isRemovingLaunchServices {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Moving to Trash…",
                    message: "Unloading selected user agents and moving launch files to Trash.",
                    theme: theme
                )
            } else if state.isScanningLaunchServices || !state.hasScannedLaunchServices {
                ApplicationProgressView(
                    symbol: "gearshape.2",
                    title: "Scanning Launch Services…",
                    message: "Checking launch agents, daemons, app services, and live launchd status.",
                    theme: theme
                )
            } else {
                switch state.launchServicesStage {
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
        .sheet(item: $state.launchServiceRemovalConfirmation) { plan in
            LaunchServicesRemovalConfirmationSheet(plan: plan) {
                state.launchServiceRemovalConfirmation = nil
            } confirm: {
                Task { await state.confirmRemoveLaunchServices(plan) }
            }
        }
    }

    private var resultsView: some View {
        VStack(spacing: 14) {
            header
            filterBar
            if let feedback = state.launchServiceActionFeedback {
                feedbackBanner(feedback)
            }
            listContent
                .disabled(state.isRemovingLaunchServices)
            footer
        }
    }

    private var header: some View {
        let total = state.launchServices.count
        let orphaned = state.orphanedLaunchServiceCount
        let running = state.launchServices.filter { $0.status.isRunning }.count
        let loaded = state.launchServices.filter { $0.status.isLoaded }.count

        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "gearshape.2")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(total) launch \(total == 1 ? "service" : "services")")
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                    Text("\(orphaned) orphaned · \(running) running · \(loaded) loaded")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .monospacedDigit()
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
                    Task { await state.scanLaunchServices() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.15))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isLaunchServicesBusy)
                .opacity(state.isLaunchServicesBusy ? 0.72 : 1)
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    private var searchField: some View {
        let prompt = Text("Filter services").foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            TextField("Filter services", text: $search, prompt: prompt)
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
            let cases = Sort.allCases
            guard let index = cases.firstIndex(of: sort) else { return }
            switch direction {
            case .left where index > 0:
                sort = cases[index - 1]
            case .right where index + 1 < cases.count:
                sort = cases[index + 1]
            default:
                return
            }
            focusedSort = sort
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(LaunchServiceFilter.allCases) { option in
                        Button {
                            filter = option
                        } label: {
                            Text(option.rawValue)
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(HeaderPillStyle(fill: filter == option ? 0.28 : 0.08))
                        .accessibilityAddTraits(filter == option ? [.isSelected] : [])
                    }
                }
            }
            .scrollIndicators(.never)

            if state.orphanedLaunchServiceCount > 0 {
                Button("Select Orphaned") {
                    state.selectAllOrphanedLaunchServices()
                }
                .font(.caption.weight(.medium))
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .fixedSize()
                .disabled(state.isRemovingLaunchServices)
            }
        }
    }

    private func feedbackBanner(_ feedback: LaunchServiceActionResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feedback.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(feedback.succeeded ? theme.accent : .orange)
                .accessibilityHidden(true)
            Text(feedback.message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
            Spacer()
            Button {
                state.clearLaunchServiceFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(feedback.succeeded ? AppPalette.border : Color.orange.opacity(0.45))
        }
    }

    private var listContent: some View {
        let items = visibleItems

        return Group {
            if state.launchServices.isEmpty {
                ContentUnavailableView(
                    "No Launch Services Found",
                    systemImage: "checkmark.circle",
                    description: Text("No non-Apple launch agents, daemons, or app services were detected.")
                )
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "magnifyingglass",
                    description: Text("Try adjusting your search query or selected filter.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            serviceRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Launch Services")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func serviceRow(_ item: LaunchServiceItem) -> some View {
        let isRowBusy = state.busyLaunchServiceIDs.contains(item.id)

        return HStack(spacing: 10) {
            Button {
                state.toggleLaunchServiceSelection(item.id)
            } label: {
                SelectionCheckbox(state: item.isSelected ? .checked : .unchecked)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!item.canRemoveToTrash || state.isRemovingLaunchServices)
            .accessibilityLabel("Select \(item.label)")
            .help(item.canRemoveToTrash
                  ? "Select for Trash removal"
                  : "\(item.scope.rawValue) items cannot be trashed directly")

            ZStack(alignment: .bottomTrailing) {
                Image(systemName: item.type.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(item.isOrphaned ? Color.orange : theme.accent)
                    .frame(width: 30, height: 30)
                    .background(AppPalette.selected.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))

                Circle()
                    .fill(statusColor(for: item.status))
                    .frame(width: 8, height: 8)
                    .overlay {
                        Circle().strokeBorder(.black.opacity(0.45), lineWidth: 1)
                    }
                    .offset(x: 2, y: 2)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.label)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if item.isOrphaned {
                        badge("Orphaned", color: .orange)
                    }

                    badge(item.scope.rawValue, color: .white.opacity(0.65), fillOpacity: 0.12)

                    statusBadge(for: item.status)
                }

                if let programPath = item.programPath {
                    Text(programPath)
                        .font(.caption2)
                        .foregroundStyle(item.isOrphaned ? Color.orange.opacity(0.95) : theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Text(item.displayPath)
                    .font(.caption2)
                    .foregroundStyle(theme.secondary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !item.embeddedPlistURLs.isEmpty {
                    ForEach(item.embeddedPlistURLs, id: \.self) { embeddedURL in
                        Text("Also in: \(embeddedURL.displayPath)")
                            .font(.caption2)
                            .foregroundStyle(.orange.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.canControlLifecycle {
                lifecycleControls(for: item, isBusy: isRowBusy)
            }

            if let plistURL = item.plistURL {
                FinderRevealButton(url: plistURL)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            if item.canStart {
                Button("Start") {
                    Task { await state.performLaunchServiceAction(.start, on: item) }
                }
            }
            if item.canStop {
                Button("Stop") {
                    Task { await state.performLaunchServiceAction(.stop, on: item) }
                }
            }
            if item.canRestart {
                Button("Restart") {
                    Task { await state.performLaunchServiceAction(.restart, on: item) }
                }
            }
            if let plistURL = item.plistURL {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([plistURL])
                }
            }
        }
    }

    @ViewBuilder
    private func lifecycleControls(for item: LaunchServiceItem, isBusy: Bool) -> some View {
        HStack(spacing: 5) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.horizontal, 6)
            } else if item.canStart {
                Button("Start") {
                    Task { await state.performLaunchServiceAction(.start, on: item) }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(HeaderPillStyle(fill: 0.22))
                .foregroundStyle(theme.accent)
            } else {
                Button("Stop") {
                    Task { await state.performLaunchServiceAction(.stop, on: item) }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .foregroundStyle(.orange)

                Button("Restart") {
                    Task { await state.performLaunchServiceAction(.restart, on: item) }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .foregroundStyle(.white.opacity(0.92))
            }
        }
        .disabled(state.isRemovingLaunchServices || isBusy)
    }

    private func badge(_ text: String, color: Color, fillOpacity: Double = 0.20) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(fillOpacity), in: Capsule())
    }

    private func statusBadge(for status: LaunchServiceRuntimeStatus) -> some View {
        let text: String
        if let pid = status.pid {
            text = "\(status.displayText) · PID \(pid)"
        } else {
            text = status.displayText
        }
        return badge(text, color: statusColor(for: status), fillOpacity: 0.18)
    }

    private func statusColor(for status: LaunchServiceRuntimeStatus) -> Color {
        switch status {
        case .running: Color(red: 0.45, green: 0.95, blue: 0.62)
        case .loaded: Color(red: 0.48, green: 0.78, blue: 1.0)
        case .error: .red
        case .notLoaded: .orange
        }
    }

    private var footer: some View {
        let plan = state.launchServiceRemovalPlan
        let count = plan.itemCount

        return VStack(spacing: 9) {
            Button("Move to Trash") {
                state.requestRemoveSelectedLaunchServices()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(
                count == 0
                    || state.isRemovingLaunchServices
                    || state.isScanningLaunchServices
                    || state.isRemoving
                    || state.isCleaningJunk
                    || state.isEmptyingTrash
            )

            Text(count == 0
                 ? "Select user or system launch agents to move to Trash"
                 : "\(count) \(count == 1 ? "item" : "items") selected · moved to Trash")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
    }

    private func doneView(_ report: LaunchServiceRemovalReport) -> some View {
        let subtitle: String
        if report.failedCount > 0 {
            let noun = report.failedCount == 1 ? "1 item" : "\(report.failedCount) items"
            subtitle = "\(noun) could not be moved to Trash."
        } else if report.systemItemRemoved {
            subtitle = "User agents were stopped immediately. Global or system items finish stopping after a restart."
        } else {
            subtitle = "Selected launch items were unloaded and moved to Trash."
        }

        return VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: report.failedCount > 0 ? "exclamationmark" : "checkmark")
            VStack(spacing: 8) {
                Text("Moved \(report.removedCount) \(report.removedCount == 1 ? "item" : "items") to Trash")
                    .font(.system(size: 30, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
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
                    context: "Global /Library/LaunchAgents and /Library/LaunchDaemons items may require administrator permissions or Full Disk Access.",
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
                state.dismissLaunchServicesDone()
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
}

private struct LaunchServicesRemovalConfirmationSheet: View {
    let plan: LaunchServiceRemovalPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.launchServices

    var body: some View {
        RemovalDialog(
            title: "Move \(plan.itemCount) launch \(plan.itemCount == 1 ? "item" : "items") to Trash?",
            summary: "\(plan.orphanedCount) orphaned · \(plan.activeAppCount) linked to existing binaries",
            symbol: "trash",
            symbolColor: plan.activeAppCount > 0 ? .orange : theme.accent,
            theme: theme
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("User launch agents are unloaded via launchctl before moving their plist to the Trash.")
                    .font(.callout)
                    .foregroundStyle(theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if plan.activeAppCount > 0 {
                    let noun = plan.activeAppCount == 1 ? "1 item belongs" : "\(plan.activeAppCount) items belong"
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text("\(noun) to an executable or app still on this Mac. Removing it may stop background helpers or auto-updates from working.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }

                if plan.systemScopeCount > 0 {
                    Text("Global agents and system daemons may require administrator permissions and finish stopping after a restart.")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.items) { item in
                            HStack(spacing: 8) {
                                Label(item.label, systemImage: item.type.symbol)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(item.isOrphaned ? theme.secondary : .orange)
                                Spacer(minLength: 8)
                                Text(item.scope.rawValue)
                                    .foregroundStyle(theme.secondary)
                            }
                            .font(.caption)
                        }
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
