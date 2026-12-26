import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct HomebrewView: View {
    @ObservedObject var state: AppState
    @LocalState private var browseQuery = ""
    @LocalState private var browseFilter: HomebrewBrowseFilter = .all
    @LocalState private var focusedPackageID: String?
    @LocalState private var tapQuery = ""
    @LocalState private var newTapName = ""
    @LocalState private var tapError: String?
    @LocalState private var focusedTapID: String?

    private let theme = SectionTheme.homebrew

    private static let installCommand = "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""

    var body: some View {
        Group {
            if let session = state.homebrewCLISession {
                cliSessionView(session)
            } else if state.isLoadingHomebrew {
                ApplicationProgressView(
                    symbol: "mug",
                    title: state.hasLoadedHomebrew ? "Refreshing Homebrew…" : "Loading Homebrew…",
                    message: "Checking Homebrew version, outdated packages, and taps.",
                    theme: theme
                )
            } else if state.hasLoadedHomebrew && state.homebrewStatus?.environment == nil {
                missingView
            } else {
                mainWorkspace
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.homebrewCleanupConfirmation) { confirmation in
            HomebrewCleanupConfirmationSheet(confirmation: confirmation, theme: theme) {
                state.homebrewCleanupConfirmation = nil
            } confirm: {
                Task { await state.confirmHomebrewCleanup(confirmation) }
            }
        }
        .sheet(item: $state.homebrewUninstallConfirmation) { package in
            HomebrewUninstallConfirmationSheet(package: package, theme: theme) {
                state.homebrewUninstallConfirmation = nil
            } confirm: {
                Task { await state.confirmUninstallHomebrewPackage(package) }
            }
        }
        .sheet(item: $state.homebrewUntapConfirmation) { tap in
            HomebrewUntapConfirmationSheet(tap: tap, theme: theme) {
                state.homebrewUntapConfirmation = nil
            } confirm: {
                Task { await state.confirmUntapHomebrewTap(tap) }
            }
        }
    }

    // MARK: - Missing Homebrew State

    private var missingView: some View {
        VStack(spacing: 22) {
            Spacer()
            heroEmblem(symbol: "mug")
            VStack(spacing: 8) {
                Text("Homebrew Not Installed")
                    .font(.system(size: 30, weight: .semibold))
                Text("Install Homebrew to manage packages, run doctor diagnostics,\nclean cached downloads, and configure taps.")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Terminal install command")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondary)
                Text(Self.installCommand)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 10) {
                    Button {
                        copyToPasteboard(Self.installCommand)
                    } label: {
                        Label("Copy Command", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.18))

                    Button {
                        if let url = URL(string: "https://brew.sh") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("Open brew.sh", systemImage: "safari")
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.12))
                }
                .font(.system(size: 13, weight: .medium))
            }
            .padding(16)
            .frame(maxWidth: 620)
            .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppPalette.border) }

            Button("Check Again") {
                Task { await state.refreshHomebrew() }
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(state.isHomebrewBusy)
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

    // MARK: - Main Workspace

    private var mainWorkspace: some View {
        VStack(spacing: 16) {
            header

            if let activeOperation = state.homebrewActiveOperation {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(activeOperation)
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.accent.opacity(0.45)) }
            }

            Group {
                switch state.selectedHomebrewTab {
                case .maintenance:
                    maintenanceTab
                case .browse:
                    browseTab
                case .taps:
                    tapsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        let env = state.homebrewStatus?.environment
        let formulaCount = state.homebrewStatus?.installedFormulae.count ?? 0
        let caskCount = state.homebrewStatus?.installedCasks.count ?? 0
        let subtitle: String
        if let env {
            subtitle = "Homebrew \(env.version) · \(env.prefix) · \(formulaCount) formulae · \(caskCount) casks"
        } else {
            subtitle = "Inspecting Homebrew installation…"
        }

        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "mug")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Homebrew")
                        .font(.system(size: 25, weight: .semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(HomebrewTab.allCases) { tab in
                        let isSelected = state.selectedHomebrewTab == tab
                        Button {
                            state.selectedHomebrewTab = tab
                        } label: {
                            Text(tab.rawValue)
                        }
                        .buttonStyle(HeaderPillStyle(fill: isSelected ? 0.26 : 0.08))
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    }
                }
                .padding(.trailing, 8)

                Button {
                    Task { await state.refreshHomebrew() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.15))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isHomebrewBusy)
                .opacity(state.isHomebrewBusy ? 0.72 : 1)
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    // MARK: - CLI Execution Screen

    private func cliSessionView(_ session: HomebrewCLISession) -> some View {
        let outputText = session.output.isEmpty
            ? (session.isRunning ? "Running \(session.command)…\n" : "(no output)")
            : session.output
        let exitCode = session.exitCode ?? 0
        let isDoctorWarnings = session.isFinished
            && !session.isSuccess
            && session.command == "brew doctor"
            && exitCode == 1
            && session.output.contains("Warning:")
        let isFailed = session.isFinished && !session.isSuccess && !isDoctorWarnings

        return VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "terminal")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.system(size: 25, weight: .semibold))
                    Text("$ \(session.command)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("CLI Output")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.secondary)
                    if !session.isFinished {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(session.isRefreshingStatus ? "Refreshing…" : "Running…")
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.20), in: Capsule())
                        .overlay { Capsule().strokeBorder(theme.accent.opacity(0.40)) }
                    } else if isFailed {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)
                            Text("Command failed (exit \(exitCode))")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.18), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.red.opacity(0.42)) }
                    } else if isDoctorWarnings {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text("Completed with warnings")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.orange.opacity(0.42)) }
                    }
                    Spacer()
                    Button {
                        copyToPasteboard(outputText)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.14))
                    .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().overlay(AppPalette.border)

                HomebrewCLIOutputView(text: outputText)
                    .id(session.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppPalette.border) }

            Button(session.isFinished ? "Back" : "Running") {
                state.dismissHomebrewCLISession()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(!session.isFinished)
            .keyboardShortcut(.escape, modifiers: [])
        }
    }

    // MARK: - Maintenance Tab

    private var maintenanceTab: some View {
        ScrollView {
            VStack(spacing: 14) {
                versionAndUpdatesCard
                doctorCard
                cleanupCard
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.never)
    }

    private var versionAndUpdatesCard: some View {
        let outdated = state.homebrewStatus?.outdated ?? []
        let env = state.homebrewStatus?.environment

        return cardContainer {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Version & Updates")
                            .font(.headline)
                        statusPill(
                            outdated.isEmpty ? "Up to date" : "\(outdated.count) outdated",
                            color: outdated.isEmpty ? .green : .orange
                        )
                    }
                    if let env {
                        let versionText = if env.hasNewerVersion, let latest = env.latestVersion {
                            "Homebrew \(env.version) · \(latest) available · \(env.executablePath)"
                        } else {
                            "Homebrew \(env.version) · \(env.executablePath)"
                        }
                        Text(versionText)
                            .font(.caption)
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if env?.hasNewerVersion == true {
                        Button {
                            Task { await state.runHomebrewUpdate() }
                        } label: {
                            Label("Update Homebrew", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.16))
                        .disabled(state.isHomebrewBusy)
                    }

                    Button {
                        Task { await state.runHomebrewUpgradeAll() }
                    } label: {
                        Label(
                            outdated.isEmpty ? "Upgrade All" : "Upgrade All (\(outdated.count))",
                            systemImage: "arrow.up.circle"
                        )
                    }
                    .buttonStyle(HeaderPillStyle(fill: outdated.isEmpty ? 0.08 : 0.24))
                    .disabled(outdated.isEmpty || state.isHomebrewBusy)
                    .opacity(outdated.isEmpty ? 0.55 : 1)
                }
                .font(.system(size: 13, weight: .medium))
            }

            if !outdated.isEmpty {
                Divider().overlay(AppPalette.border)
                VStack(spacing: 6) {
                    ForEach(outdated) { pkg in
                        HStack(spacing: 10) {
                            Text(pkg.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)

                            kindBadge(pkg.kind)

                            if pkg.isPinned {
                                statusPill("Pinned", color: .secondary)
                            }

                            Spacer(minLength: 8)

                            Text("\(pkg.installedVersion) → \(pkg.currentVersion)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.secondary)
                                .lineLimit(1)

                            Button("Upgrade") {
                                Task { await state.runHomebrewUpgrade(pkg) }
                            }
                            .buttonStyle(HeaderPillStyle(fill: 0.16))
                            .font(.caption.weight(.medium))
                            .disabled(pkg.isPinned || state.isHomebrewBusy)
                            .opacity(pkg.isPinned ? 0.5 : 1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private var doctorCard: some View {
        let report = state.homebrewDoctorReport

        return cardContainer {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Doctor Diagnostics")
                            .font(.headline)
                        if let report {
                            statusPill(
                                report.isHealthy ? "Ready to brew" : "\(report.warnings.count) \(report.warnings.count == 1 ? "warning" : "warnings")",
                                color: report.isHealthy ? .green : .orange
                            )
                        } else {
                            statusPill("Not checked", color: .secondary)
                        }
                    }
                    Text("Check your Homebrew installation for potential configuration or permission issues.")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }

                Spacer(minLength: 8)

                Button {
                    Task { await state.runHomebrewDoctor() }
                } label: {
                    Label("Run Doctor", systemImage: "stethoscope")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.18))
                .font(.system(size: 13, weight: .medium))
                .disabled(state.isHomebrewBusy)
            }

            if let report {
                Divider().overlay(AppPalette.border)
                if report.isHealthy {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Your system is ready to brew.")
                            .font(.callout)
                            .foregroundStyle(theme.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.warnings.indices, id: \.self) { index in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                                    .padding(.top, 2)
                                Text(report.warnings[index])
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.92))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private var cleanupCard: some View {
        let preview = state.homebrewStatus?.cleanupPreview
        let hasItems = (preview?.itemCount ?? 0) > 0
        let summaryText: String
        if let preview {
            if preview.itemCount == 0 {
                summaryText = "No old caches or versions found."
            } else if let size = preview.estimatedReclaimable {
                summaryText = "\(preview.itemCount) \(preview.itemCount == 1 ? "item" : "items") · ~\(size) reclaimable"
            } else {
                summaryText = "\(preview.itemCount) \(preview.itemCount == 1 ? "item" : "items") ready to remove"
            }
        } else {
            summaryText = "Preview removable Homebrew caches and outdated formulae."
        }

        return cardContainer {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Cleanup")
                            .font(.headline)
                        if state.isPreviewingHomebrewCleanup {
                            ProgressView()
                                .controlSize(.small)
                        } else if let preview {
                            statusPill(
                                hasItems ? "\(preview.itemCount) items" : "Clean",
                                color: hasItems ? theme.accent : .green
                            )
                        }
                    }
                    Text(summaryText)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button {
                        state.homebrewCleanupPruneAll.toggle()
                        Task { await state.refreshHomebrewCleanupPreview() }
                    } label: {
                        Label(
                            "Prune All",
                            systemImage: state.homebrewCleanupPruneAll ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    .buttonStyle(HeaderPillStyle(fill: state.homebrewCleanupPruneAll ? 0.26 : 0.08))
                    .help("Include all cached downloads (--prune=all)")
                    .disabled(state.isHomebrewBusy)
                    .accessibilityAddTraits(state.homebrewCleanupPruneAll ? [.isSelected] : [])

                    Button {
                        state.requestHomebrewCleanup()
                    } label: {
                        Label("Run Cleanup", systemImage: "trash")
                    }
                    .buttonStyle(HeaderPillStyle(fill: hasItems ? 0.24 : 0.10))
                    .disabled(!hasItems || state.isHomebrewBusy)
                    .opacity(hasItems ? 1 : 0.55)
                }
                .font(.system(size: 13, weight: .medium))
            }

            if let preview, !preview.entries.isEmpty {
                Divider().overlay(AppPalette.border)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(preview.entries.prefix(50).enumerated()), id: \.offset) { _, entry in
                            Text(entry)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if preview.entries.count > 50 {
                            Text("…and \(preview.entries.count - 50) more items")
                                .font(.caption2)
                                .foregroundStyle(theme.secondary.opacity(0.8))
                                .padding(.top, 2)
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 150)
                .padding(10)
                .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - Browse Tab

    private var browseTab: some View {
        let filtered = filterHomebrewPackages(state.homebrewCatalog, query: browseQuery, filter: browseFilter)
        let displayed = Array(filtered.prefix(250))
        let selectedPackage = filtered.first { $0.id == focusedPackageID } ?? displayed.first

        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                searchField(text: $browseQuery, prompt: "Search formulae & casks")

                HStack(spacing: 6) {
                    ForEach(HomebrewBrowseFilter.allCases) { option in
                        Button(option.rawValue) {
                            browseFilter = option
                        }
                        .buttonStyle(HeaderPillStyle(fill: browseFilter == option ? 0.26 : 0.08))
                    }
                }
                .font(.system(size: 13, weight: .medium))

                Spacer(minLength: 8)

                Text("\(filtered.count) matches")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondary)

                Button {
                    Task { await state.loadHomebrewCatalog(force: true) }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.14))
                .font(.system(size: 13, weight: .medium))
                .disabled(state.isLoadingHomebrewCatalog)
            }

            if state.isLoadingHomebrewCatalog && state.homebrewCatalog.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .controlSize(.large)
                    Text("Loading Homebrew formula and cask catalog…")
                        .font(.callout)
                        .foregroundStyle(theme.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            } else if let error = state.homebrewCatalogError, state.homebrewCatalog.isEmpty {
                VStack(spacing: 14) {
                    ContentUnavailableView(
                        "Catalog Unavailable",
                        systemImage: "wifi.exclamationmark",
                        description: Text(error)
                    )
                    Button("Retry") {
                        Task { await state.loadHomebrewCatalog(force: true) }
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.20))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    browseList(displayed: displayed, totalMatches: filtered.count, selectedID: selectedPackage?.id)
                        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

                    browseDetail(package: selectedPackage)
                        .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
                }
            }
        }
        .task {
            if state.homebrewCatalog.isEmpty && !state.isLoadingHomebrewCatalog && state.homebrewCatalogError == nil {
                await state.loadHomebrewCatalog()
            }
        }
    }

    private func browseList(
        displayed: [HomebrewCatalogPackage],
        totalMatches: Int,
        selectedID: String?
    ) -> some View {
        Group {
            if displayed.isEmpty {
                ContentUnavailableView(
                    "No Matching Packages",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different search term or filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(displayed) { pkg in
                            let isSelected = pkg.id == selectedID
                            let isOutdated = state.homebrewOutdatedByID[pkg.id] != nil

                            Button {
                                focusedPackageID = pkg.id
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(pkg.displayName)
                                                .font(.callout.weight(.medium))
                                                .lineLimit(1)
                                            kindBadge(pkg.kind)
                                            if pkg.isInstalled {
                                                statusPill("Installed", color: .green)
                                            }
                                            if isOutdated {
                                                statusPill("Outdated", color: .orange)
                                            }
                                        }
                                        if !pkg.summary.isEmpty {
                                            Text(pkg.summary)
                                                .font(.caption)
                                                .foregroundStyle(theme.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    Text(pkg.version)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(theme.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(
                                    isSelected ? AppPalette.selected : AppPalette.surface,
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }

                        if totalMatches > displayed.count {
                            Text("Showing \(displayed.count) of \(totalMatches) matches — type to narrow results")
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                                .padding(.vertical, 8)
                        }
                    }
                    .padding(2)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func browseDetail(package: HomebrewCatalogPackage?) -> some View {
        Group {
            if let pkg = package {
                let outdatedInfo = state.homebrewOutdatedByID[pkg.id]

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(pkg.displayName)
                                .font(.title2.weight(.semibold))
                            if pkg.displayName != pkg.name {
                                Text(pkg.name)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(theme.secondary)
                            }
                            HStack(spacing: 6) {
                                kindBadge(pkg.kind)
                                statusPill(pkg.tap, color: theme.accent)
                                statusPill(pkg.version, color: .secondary)
                                if pkg.isDeprecated {
                                    statusPill("Deprecated", color: .orange)
                                }
                                if pkg.isInstalled {
                                    statusPill("Installed", color: .green)
                                }
                            }
                        }

                        if !pkg.summary.isEmpty {
                            Text(pkg.summary)
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Divider().overlay(AppPalette.border)

                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                            GridRow {
                                Text("Identifier").foregroundStyle(theme.secondary)
                                Text(pkg.name)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                            GridRow {
                                Text("Tap").foregroundStyle(theme.secondary)
                                Text(pkg.tap)
                            }
                            GridRow {
                                Text("Version").foregroundStyle(theme.secondary)
                                if let outdatedInfo {
                                    Text("\(outdatedInfo.installedVersion) → \(outdatedInfo.currentVersion)")
                                        .foregroundStyle(.orange)
                                } else {
                                    Text(pkg.version)
                                }
                            }
                            if let homepage = pkg.homepage, let url = URL.safeExternalWebURL(homepage) {
                                GridRow {
                                    Text("Homepage").foregroundStyle(theme.secondary)
                                    Button(homepage) {
                                        NSWorkspace.shared.open(url)
                                    }
                                    .buttonStyle(.link)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                }
                            }
                        }
                        .font(.caption)

                        Divider().overlay(AppPalette.border)

                        HStack(spacing: 10) {
                            if !pkg.isInstalled {
                                Button {
                                    Task { await state.installHomebrewPackage(pkg) }
                                } label: {
                                    Label("Install", systemImage: "arrow.down.circle")
                                }
                                .buttonStyle(HeaderPillStyle(fill: 0.24))
                                .disabled(state.isHomebrewBusy)
                            } else {
                                if outdatedInfo != nil {
                                    Button {
                                        Task { await state.upgradeHomebrewCatalogPackage(pkg) }
                                    } label: {
                                        Label("Upgrade", systemImage: "arrow.up.circle")
                                    }
                                    .buttonStyle(HeaderPillStyle(fill: 0.24))
                                    .disabled(state.isHomebrewBusy)
                                }

                                Button {
                                    state.requestUninstallHomebrewPackage(pkg)
                                } label: {
                                    Label("Uninstall", systemImage: "trash")
                                }
                                .buttonStyle(HeaderPillStyle(fill: 0.16))
                                .disabled(state.isHomebrewBusy)
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            } else {
                ContentUnavailableView(
                    "Select a Package",
                    systemImage: "square.grid.2x2",
                    description: Text("Inspect package metadata, homepage, and install or uninstall it.")
                )
            }
        }
    }

    // MARK: - Taps Tab

    private var tapsTab: some View {
        let taps = filterHomebrewTaps(state.homebrewStatus?.taps ?? [], query: tapQuery)
        let selectedTap = taps.first { $0.id == focusedTapID } ?? taps.first

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    searchField(text: $tapQuery, prompt: "Filter taps")

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.secondary.opacity(0.75))
                        TextField(
                            "Add tap",
                            text: $newTapName,
                            prompt: Text("user/repo (e.g. homebrew/cask-fonts)")
                                .foregroundStyle(theme.secondary.opacity(0.55))
                        )
                        .textFieldStyle(.plain)
                        .onSubmit {
                            submitAddTap()
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .frame(minWidth: 230, idealWidth: 270, maxWidth: 310)
                    .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))

                    Button {
                        submitAddTap()
                    } label: {
                        Label("Add Tap", systemImage: "plus")
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.22))
                    .font(.system(size: 13, weight: .medium))
                    .disabled(state.isHomebrewBusy || newTapName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let tapError {
                    Text(tapError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                tapsList(taps: taps, selectedID: selectedTap?.id)
                    .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

                tapDetail(tap: selectedTap)
                    .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            }
        }
    }

    private func submitAddTap() {
        let candidate = newTapName
        tapError = nil
        Task {
            if let error = await state.addHomebrewTap(candidate) {
                tapError = error
            } else {
                newTapName = ""
            }
        }
    }

    private func tapsList(taps: [HomebrewTap], selectedID: String?) -> some View {
        Group {
            if taps.isEmpty {
                ContentUnavailableView(
                    "No Taps Found",
                    systemImage: "spigot",
                    description: Text("Add a third-party tap using user/repo above.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(taps) { tap in
                            let isSelected = tap.id == selectedID
                            Button {
                                focusedTapID = tap.id
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(tap.name)
                                                .font(.callout.weight(.medium))
                                                .lineLimit(1)
                                            statusPill(
                                                tap.isOfficial ? "Official" : "Custom",
                                                color: tap.isOfficial ? theme.accent : .secondary
                                            )
                                        }
                                        Text("\(tap.formulaCount) formulae · \(tap.caskCount) casks")
                                            .font(.caption)
                                            .foregroundStyle(theme.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(
                                    isSelected ? AppPalette.selected : AppPalette.surface,
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func tapDetail(tap: HomebrewTap?) -> some View {
        Group {
            if let tap {
                let isProtectedCoreTap = tap.name == "homebrew/core" || tap.name == "homebrew/cask"
                let installedFormulae = state.homebrewStatus?.installedFormulae ?? []
                let installedCasks = state.homebrewStatus?.installedCasks ?? []

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(tap.name)
                                    .font(.title2.weight(.semibold))
                                HStack(spacing: 6) {
                                    statusPill(
                                        tap.isOfficial ? "Official" : "Custom",
                                        color: tap.isOfficial ? theme.accent : .secondary
                                    )
                                    statusPill("\(tap.formulaCount) formulae", color: .secondary)
                                    statusPill("\(tap.caskCount) casks", color: .secondary)
                                }
                            }
                            Spacer()
                            Button {
                                state.requestUntapHomebrewTap(tap)
                            } label: {
                                Label("Untap", systemImage: "minus.circle")
                            }
                            .buttonStyle(HeaderPillStyle(fill: 0.16))
                            .font(.system(size: 13, weight: .medium))
                            .disabled(isProtectedCoreTap || state.isHomebrewBusy)
                            .opacity(isProtectedCoreTap ? 0.45 : 1)
                        }

                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                            if !tap.path.isEmpty {
                                GridRow {
                                    Text("Location").foregroundStyle(theme.secondary)
                                    Button {
                                        let url = URL(fileURLWithPath: tap.path)
                                        NSWorkspace.shared.activateFileViewerSelecting([url])
                                    } label: {
                                        Text(tap.path)
                                            .underline()
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if let remote = tap.remoteURL, !remote.isEmpty {
                                GridRow {
                                    Text("Remote").foregroundStyle(theme.secondary)
                                    Text(remote)
                                        .textSelection(.enabled)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        }
                        .font(.caption)

                        if !tap.formulaNames.isEmpty || !tap.caskTokens.isEmpty {
                            Divider().overlay(AppPalette.border)
                            Text("Packages in Tap (\(tap.totalPackages))")
                                .font(.headline)

                            LazyVStack(spacing: 6) {
                                ForEach(tap.formulaNames, id: \.self) { fullName in
                                    let shortName = fullName.split(separator: "/").last.map(String.init) ?? fullName
                                    let isInstalled = installedFormulae.contains(fullName) || installedFormulae.contains(shortName)
                                    tapPackageRow(
                                        fullName: fullName,
                                        kind: .formula,
                                        isInstalled: isInstalled
                                    )
                                }

                                ForEach(tap.caskTokens, id: \.self) { fullToken in
                                    let shortToken = fullToken.split(separator: "/").last.map(String.init) ?? fullToken
                                    let isInstalled = installedCasks.contains(fullToken) || installedCasks.contains(shortToken)
                                    tapPackageRow(
                                        fullName: fullToken,
                                        kind: .cask,
                                        isInstalled: isInstalled
                                    )
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            } else {
                ContentUnavailableView(
                    "Select a Tap",
                    systemImage: "spigot",
                    description: Text("Inspect a tap's repository path and included formulae or casks.")
                )
            }
        }
    }

    private func tapPackageRow(fullName: String, kind: HomebrewPackageKind, isInstalled: Bool) -> some View {
        HStack(spacing: 8) {
            Text(fullName)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            kindBadge(kind)
            Spacer(minLength: 8)
            if isInstalled {
                statusPill("Installed", color: .green)
            } else {
                Button("Install") {
                    let pkg = HomebrewCatalogPackage(
                        name: fullName,
                        displayName: fullName,
                        kind: kind,
                        version: "",
                        summary: "",
                        homepage: nil,
                        tap: "",
                        isInstalled: false,
                        isDeprecated: false
                    )
                    Task { await state.installHomebrewPackage(pkg) }
                }
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .font(.caption.weight(.medium))
                .disabled(state.isHomebrewBusy)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Shared Helpers

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
    }

    private func searchField(text: Binding<String>, prompt: String) -> some View {
        let promptText = Text(prompt).foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            TextField(prompt, text: text, prompt: promptText)
                .textFieldStyle(.plain)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(minWidth: 160, idealWidth: 210, maxWidth: 240)
        .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    private func kindBadge(_ kind: HomebrewPackageKind) -> some View {
        statusPill(kind.rawValue, color: kind == .cask ? .purple : .cyan)
    }

    private func statusPill(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.22), in: Capsule())
            .overlay { Capsule().strokeBorder(color.opacity(0.45)) }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Confirmation Sheets

private struct HomebrewCleanupConfirmationSheet: View {
    let confirmation: HomebrewCleanupConfirmation
    let theme: SectionTheme
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        let count = confirmation.preview?.itemCount ?? 0
        let sizeText = confirmation.preview?.estimatedReclaimable

        RemovalDialog(
            title: "Run Homebrew Cleanup?",
            summary: sizeText.map { "\(count) items · ~\($0) reclaimable" } ?? "Remove stale downloads and old package versions",
            symbol: "trash",
            symbolColor: theme.accent,
            theme: theme
        ) {
            Text(confirmation.pruneAll
                 ? "This runs `brew cleanup --prune=all`, removing all cached downloads and old versions."
                 : "This runs `brew cleanup`, removing stale downloads and outdated formula/cask versions.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let entries = confirmation.preview?.entries, !entries.isEmpty {
                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(entries.prefix(50).enumerated()), id: \.offset) { _, entry in
                            Text(entry)
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)
            Button("Run Cleanup", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct HomebrewUninstallConfirmationSheet: View {
    let package: HomebrewCatalogPackage
    let theme: SectionTheme
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        RemovalDialog(
            title: "Uninstall \(package.displayName)?",
            summary: "\(package.kind.rawValue) · \(package.name)",
            symbol: "trash",
            symbolColor: theme.accent,
            theme: theme
        ) {
            Text("This runs `brew uninstall \(package.kind == .cask ? "--cask " : "")\(package.name)`.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)
            Button("Uninstall", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct HomebrewUntapConfirmationSheet: View {
    let tap: HomebrewTap
    let theme: SectionTheme
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        RemovalDialog(
            title: "Remove Tap \(tap.name)?",
            summary: "\(tap.formulaCount) formulae · \(tap.caskCount) casks",
            symbol: "spigot",
            symbolColor: theme.accent,
            theme: theme
        ) {
            Text("This runs `brew untap \(tap.name)`. Already installed packages remain installed, but updates from this tap stop.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)
            Button("Untap", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct HomebrewCLIOutputView: NSViewRepresentable {
    let text: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textColor = NSColor.white.withAlphaComponent(0.92)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        if context.coordinator.lastText != text {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92)
            ]

            if !context.coordinator.lastText.isEmpty, text.hasPrefix(context.coordinator.lastText) {
                let suffix = String(text.dropFirst(context.coordinator.lastText.count))
                textView.textStorage?.append(NSAttributedString(string: suffix, attributes: attributes))
            } else {
                textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            }
            context.coordinator.lastText = text

            Self.scrollToBottom(textView, in: scrollView)
            DispatchQueue.main.async { [weak textView, weak scrollView] in
                guard let textView, let scrollView else { return }
                Self.scrollToBottom(textView, in: scrollView)
            }
        }
    }

    private static func scrollToBottom(_ textView: NSTextView, in scrollView: NSScrollView) {
        guard let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        let clipBounds = scrollView.contentView.bounds
        let clipWidth = clipBounds.width
        if clipWidth > 0, textView.frame.width != clipWidth {
            textView.setFrameSize(NSSize(width: clipWidth, height: textView.frame.height))
        }

        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height + textView.textContainerInset.height * 2
        let targetHeight = max(usedHeight, clipBounds.height)
        if textView.frame.height != targetHeight {
            textView.setFrameSize(NSSize(width: textView.frame.width, height: targetHeight))
        }

        let maxY = max(0, textView.frame.height - scrollView.contentView.bounds.height)
        if maxY > 0 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    final class Coordinator {
        var lastText = ""
    }
}
