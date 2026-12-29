import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct SystemJunkView: View {
    private enum CacheTagFilter: String, CaseIterable {
        case all = "All"
        case userCache = "User Cache"
        case appCache = "App Cache"
    }

    @ObservedObject var state: AppState
    @LocalState private var itemSearch = ""
    @LocalState private var cacheTagFilter: CacheTagFilter = .all
    @LocalState private var showInUse = true
    private let theme = SectionTheme.systemJunk

    var body: some View {
        Group {
            if state.isCleaningJunk {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Cleaning up…",
                    message: "Permanently removing selected system junk items.",
                    theme: theme
                )
            } else if state.isScanningJunk {
                ApplicationProgressView(
                    symbol: "sparkles",
                    title: "Looking for junk…",
                    message: "Measuring caches, logs, developer leftovers, and Trash.",
                    theme: theme
                )
            } else {
                switch state.junkStage {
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
        .onChange(of: state.focusedJunkCategoryID) { _, _ in
            itemSearch = ""
            cacheTagFilter = .all
        }
        .sheet(item: $state.junkCleanConfirmation) { plan in
            JunkCleanConfirmationSheet(plan: plan) {
                state.junkCleanConfirmation = nil
            } confirm: {
                Task { await state.confirmCleanSystemJunk(plan) }
            }
        }
    }

    private var introView: some View {
        VStack(spacing: 24) {
            Spacer()
            heroEmblem(symbol: "sparkles")
            VStack(spacing: 8) {
                Text("System Junk")
                    .font(.system(size: 30, weight: .semibold))
                Text("Clean caches, logs, build leftovers, and the Trash\nto free up space and keep your Mac tidy.")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Scan") {
                Task { await state.scanSystemJunk() }
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func doneView(_ report: JunkCleanReport) -> some View {
        let subtitle: String
        if report.failedCount > 0 {
            let verb = report.failedCount == 1 ? "was" : "were"
            let noun = report.failedCount == 1 ? "1 item" : "\(report.failedCount) items"
            subtitle = "\(noun) \(verb) in use or protected and \(verb) skipped."
        } else {
            subtitle = "Your Mac is a little lighter now."
        }

        return VStack(spacing: 24) {
            Spacer()
            heroEmblem(symbol: "checkmark")
            VStack(spacing: 8) {
                Text("\(formattedSize(report.freedBytes)) cleaned")
                    .font(.system(size: 30, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Done") {
                state.dismissJunkDone()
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
        VStack(spacing: 20) {
            header
            HStack(alignment: .top, spacing: 16) {
                categoryList
                    .frame(minWidth: 250, maxWidth: 340, maxHeight: .infinity)
                categoryDetails
                    .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            }
            .disabled(state.isJunkBusy)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(formattedSize(state.junkTotalFound))
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                    HStack(spacing: 5) {
                        Text("of junk found on your Mac")
                            .foregroundStyle(theme.secondary)
                        Text("·")
                            .foregroundStyle(theme.secondary)
                        Label(
                            "Browser profiles, passwords, email, and installed app data are never touched",
                            systemImage: "lock.fill"
                        )
                        .foregroundStyle(Color(red: 0.72, green: 0.96, blue: 0.85))
                    }
                    .font(.caption)
                    .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            Button {
                Task { await state.scanSystemJunk() }
            } label: {
                Label("Scan again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(HeaderPillStyle(fill: 0.15))
            .font(.system(size: 13, weight: .medium))
            .fixedSize()
            .keyboardShortcut("r", modifiers: .command)
            .disabled(state.isJunkBusy)
            .opacity(state.isJunkBusy ? 0.72 : 1)
        }
    }

    private var categoryList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(state.junkCategories) { category in
                    categoryRow(category)
                }
            }
        }
        .scrollIndicators(.never)
        .accessibilityLabel("System Junk Categories")
    }

    private func categoryRow(_ category: JunkCategory) -> some View {
        let isFocused = state.focusedJunkCategoryID == category.id
        let checkboxState: SelectionCheckbox.State
        switch category.selectionState {
        case .none: checkboxState = .unchecked
        case .mixed: checkboxState = .mixed
        case .all: checkboxState = .checked
        }

        return HStack(spacing: 10) {
            Button {
                state.toggleJunkCategory(category.id)
            } label: {
                SelectionCheckbox(state: checkboxState)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 8)
            .disabled(category.items.isEmpty)
            .accessibilityLabel(category.id.title)
            .accessibilityValue(category.selectionState == .all ? "Selected" : (category.selectionState == .mixed ? "Partially selected" : "Unselected"))

            Button {
                state.focusedJunkCategoryID = category.id
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: category.id.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(category.id.tintColor.gradient, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.id.title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        if category.items.isEmpty && category.isIncomplete {
                            Text("Incomplete scan")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if category.isIncomplete {
                            Text("\(category.items.count) \(category.items.count == 1 ? "item" : "items") · Partial")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Text(category.items.isEmpty
                                 ? "Nothing to clean"
                                 : "\(category.items.count) \(category.items.count == 1 ? "item" : "items")")
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                        }
                    }

                    Spacer(minLength: 4)

                    if category.items.isEmpty && category.isIncomplete {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Incomplete scan")
                    } else {
                        Text(category.items.isEmpty ? "—" : formattedSize(category.totalSize))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.secondary)
                    }
                }
                .frame(minHeight: 52)
                .padding(.trailing, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isFocused ? [.isSelected] : [])
        }
        .background(
            isFocused ? AppPalette.selected : AppPalette.surface,
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private var categoryDetails: some View {
        let category = state.focusedJunkCategory
        let query = itemSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let inUseCount = category.items.filter(\.isInUse).count
        let visibleItems = category.filteredItems(matching: query).filter { item in
            if category.id == .userCaches, cacheTagFilter != .all, item.tag != cacheTagFilter.rawValue {
                return false
            }
            if !showInUse, item.isInUse {
                return false
            }
            return true
        }
        let isFiltered = !query.isEmpty ||
            (category.id == .userCaches && cacheTagFilter != .all) ||
            (!showInUse && inUseCount > 0)
        let summarySuffix = isFiltered
            ? " · Showing \(visibleItems.count) of \(category.items.count)"
            : ""
        let visibleSelectableItems = visibleItems.filter { !$0.isInUse }
        let hasVisibleSelected = visibleItems.contains(where: \.isSelected)
        let allVisibleSelectableSelected = !visibleSelectableItems.isEmpty && visibleSelectableItems.allSatisfy(\.isSelected)
        let shouldUnselect = allVisibleSelectableSelected || (visibleSelectableItems.isEmpty && hasVisibleSelected)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: category.id.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(category.id.tintColor.gradient, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(category.id.title)
                        .font(.title2.weight(.semibold))
                    Text(category.id.detail)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }

                Spacer(minLength: 12)

                if !category.items.isEmpty {
                    itemSearchField
                }
            }

            HStack(spacing: 10) {
                Text("\(formattedSize(category.selectedSize)) of \(formattedSize(category.totalSize)) selected\(summarySuffix)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondary)

                Spacer(minLength: 8)

                if !visibleItems.isEmpty {
                    Button(shouldUnselect ? "Unselect all" : "Select all") {
                        state.setJunkItemsSelected(
                            Set(visibleItems.map(\.url)),
                            in: category.id,
                            selected: !shouldUnselect
                        )
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.12))
                    .font(.caption.weight(.medium))
                    .disabled(!shouldUnselect && visibleSelectableItems.isEmpty)
                }
            }

            if (category.id == .userCaches && !category.items.isEmpty) || inUseCount > 0 {
                HStack(spacing: 8) {
                    if category.id == .userCaches && !category.items.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(CacheTagFilter.allCases, id: \.self) { filter in
                                Button(filter.rawValue) {
                                    cacheTagFilter = filter
                                }
                                .buttonStyle(HeaderPillStyle(fill: cacheTagFilter == filter ? 0.24 : 0.10))
                                .font(.caption.weight(.medium))
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if inUseCount > 0 {
                        Button {
                            showInUse.toggle()
                        } label: {
                            Label(
                                "Show in use (\(inUseCount))",
                                systemImage: showInUse ? "checkmark.circle.fill" : "circle"
                            )
                        }
                        .buttonStyle(HeaderPillStyle(fill: showInUse ? 0.26 : 0.08))
                        .font(.caption.weight(.medium))
                        .accessibilityAddTraits(showInUse ? [.isSelected] : [])
                    }
                }
            }

            if category.isIncomplete {
                let hasFDA = state.fullDiskAccessStatus == .granted
                let bannerMessage = FullDiskAccessService.systemJunkBannerMessage(
                    unreadableCount: category.unreadableCount,
                    status: state.fullDiskAccessStatus,
                    isAdHocSigned: state.isAdHocSigned
                )
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: hasFDA ? "info.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hasFDA ? theme.secondary : .orange)
                        .accessibilityHidden(true)
                    Text(bannerMessage)
                        .font(.caption)
                        .foregroundStyle(hasFDA ? theme.secondary : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !hasFDA {
                        Button("Open Full Disk Access…") {
                            state.openFullDiskAccessSettings()
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.18))
                        .font(.caption.weight(.medium))
                        .fixedSize()
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    hasFDA ? AppPalette.surface : .orange.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8)
                )
            }

            Divider().overlay(AppPalette.border)

            if category.items.isEmpty && category.isIncomplete {
                if state.fullDiskAccessStatus == .granted {
                    ContentUnavailableView(
                        "Protected by macOS",
                        systemImage: "lock.shield",
                        description: Text("This location is protected by macOS and cannot be scanned.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "Scan Incomplete",
                        systemImage: "exclamationmark.triangle",
                        description: Text(
                            state.isAdHocSigned
                                ? "Couldn't read this location. Grant Full Disk Access in System Settings and reopen MacZestKit. If it is already enabled from an earlier build, remove it (−) and add it (+) again."
                                : "Couldn't read this location. Grant Full Disk Access in System Settings, reopen MacZestKit, and scan again."
                        )
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if category.items.isEmpty {
                ContentUnavailableView(
                    "All Clean Here",
                    systemImage: "checkmark.circle",
                    description: Text("No items found in \(category.id.title.lowercased()).")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "magnifyingglass",
                    description: Text("Try adjusting your search or filter options.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visibleItems) { item in
                            itemRow(item, in: category.id)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var itemSearchField: some View {
        let prompt = Text("Filter items").foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            TextField("Filter items", text: $itemSearch, prompt: prompt)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !itemSearch.isEmpty {
                Button {
                    itemSearch = ""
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
        .frame(minWidth: 150, idealWidth: 185, maxWidth: 200)
        .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    private func itemRow(_ item: JunkItem, in categoryID: JunkCategoryID) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { item.isSelected },
                set: { state.setJunkItemSelected(item.url, in: categoryID, selected: $0) }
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

            if let tag = item.tag {
                let tagColor = tag == "App Cache"
                    ? Color(red: 0.35, green: 0.78, blue: 0.98)
                    : Color(red: 0.42, green: 0.88, blue: 0.68)
                Text(tag)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tagColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tagColor.opacity(0.16), in: Capsule())
            }

            if item.isInUse {
                Text("In use")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.16), in: Capsule())
            }

            Text(formattedSize(item.size))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)

            FinderRevealButton(url: item.url)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private var footer: some View {
        let count = state.junkSelectedCount
        let selectedSize = state.junkSelectedTotal

        return VStack(spacing: 9) {
            Button("Clean") {
                state.requestCleanSystemJunk()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(count == 0 || state.isJunkBusy || state.isEmptyingTrash || state.isRemoving || state.isRemovingOrphans)

            Text(count == 0
                 ? "Select junk items to clean permanently"
                 : "\(formattedSize(selectedSize)) selected · removed permanently")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
    }
}

private struct JunkCleanConfirmationSheet: View {
    let plan: JunkCleanPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.systemJunk

    var body: some View {
        RemovalDialog(
            title: "Delete \(plan.itemCount) \(plan.itemCount == 1 ? "item" : "items") permanently?",
            summary: "\(formattedSize(plan.totalSize)) will be freed immediately",
            symbol: "trash",
            symbolColor: .orange,
            theme: theme
        ) {
            Text("Caches and logs are rebuilt by apps when needed. This can't be undone.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if plan.trashItemCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("Includes \(plan.trashItemCount) \(plan.trashItemCount == 1 ? "item" : "items") in your Trash. They can't be put back after this.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if plan.inUseItemCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("Includes \(plan.inUseItemCount) \(plan.inUseItemCount == 1 ? "item" : "items") currently in use by open apps. Quit those apps first to avoid glitches or skipped files.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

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
            Button("Clean \(formattedSize(plan.totalSize))", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private extension JunkCategoryID {
    var tintColor: Color {
        switch self {
        case .userCaches: Color(red: 0.18, green: 0.71, blue: 0.49)
        case .logs: Color(red: 0.23, green: 0.55, blue: 0.87)
        case .xcodeJunk: Color(red: 0.31, green: 0.42, blue: 0.94)
        case .developerCaches: Color(red: 0.54, green: 0.36, blue: 0.90)
        case .mlModelCaches: Color(red: 0.85, green: 0.42, blue: 0.17)
        case .mailAttachments: Color(red: 0.17, green: 0.61, blue: 0.77)
        case .temporaryFiles: Color(red: 0.68, green: 0.52, blue: 0.24)
        case .trash: Color(red: 0.88, green: 0.31, blue: 0.37)
        }
    }
}
