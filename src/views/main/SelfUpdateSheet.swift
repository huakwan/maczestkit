import SwiftUI

struct SelfUpdateSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.openURL) private var openURL

    private var theme: SectionTheme { state.selectedSection.theme }

    private var isInstalling: Bool {
        if case .installing = state.selfUpdateState { return true }
        return false
    }

    var body: some View {
        RemovalDialog(
            title: titleText,
            summary: summaryText,
            symbol: symbolName,
            symbolColor: theme.accentDeep,
            theme: theme
        ) {
            contentView
        } actions: {
            actionButtons
        }
    }

    private var titleText: String {
        switch state.selfUpdateState {
        case .idle, .checking:
            "Checking for Updates"
        case .upToDate:
            "MacZestKit is Up to Date"
        case .available:
            "MacZestKit Update Available"
        case .downloading:
            "Downloading Update"
        case .verifying:
            "Verifying Update"
        case .installing:
            "Installing Update"
        case .failed:
            "Update Check Failed"
        }
    }

    private var summaryText: String {
        let current = AppVersionComparator.normalize(state.currentAppVersion)
        switch state.selfUpdateState {
        case .idle, .checking:
            return "Current version v\(current)"
        case .upToDate(let currentVer, let latestVer):
            return "v\(currentVer) is the latest release (v\(latestVer))"
        case .available(let release),
             .downloading(let release, _),
             .verifying(let release),
             .installing(let release):
            return "v\(current) → v\(release.version)"
        case .failed(_, let release):
            if let release {
                return "v\(current) → v\(release.version)"
            }
            return "Current version v\(current)"
        }
    }

    private var symbolName: String {
        switch state.selfUpdateState {
        case .upToDate:
            "checkmark.circle.fill"
        case .failed:
            "exclamationmark.triangle.fill"
        default:
            "arrow.down.circle.fill"
        }
    }

    @ViewBuilder
    private var contentView: some View {
        switch state.selfUpdateState {
        case .idle, .checking:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub Releases for a newer version of MacZestKit…")
                    .font(.callout)
                    .foregroundStyle(theme.secondary)
            }
            .padding(.vertical, 8)

        case .upToDate(let currentVer, _):
            Text("You're running MacZestKit v\(currentVer), which matches the latest published release.")
                .font(.callout)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                if let notes = release.releaseNotes {
                    RemovalDialogDetails {
                        SelfUpdateNotesView(notes: notes, theme: theme)
                    }
                } else {
                    Text("A new version of MacZestKit (v\(release.version)) is ready to download and install.")
                        .font(.callout)
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Label(
                    "MacZestKit will quit, replace the app bundle, and relaunch automatically. For ad-hoc signed builds, remove (−) and re-add (+) MacZestKit in Full Disk Access after updating—toggling the switch off and on is not enough on recent macOS versions.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

        case .downloading(_, let progress):
            VStack(alignment: .leading, spacing: 8) {
                if let progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text("Downloading update… \(Int(progress * 100))%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(theme.secondary)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                    Text("Downloading update archive…")
                        .font(.callout)
                        .foregroundStyle(theme.secondary)
                }
            }
            .padding(.vertical, 6)

        case .verifying:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("Verifying checksum and application signature…")
                    .font(.callout)
                    .foregroundStyle(theme.secondary)
            }
            .padding(.vertical, 8)

        case .installing:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("Replacing MacZestKit and relaunching…")
                    .font(.callout)
                    .foregroundStyle(theme.secondary)
            }
            .padding(.vertical, 8)

        case .failed(let message, _):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Text("You can retry or download the latest release directly from GitHub.")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch state.selfUpdateState {
        case .idle, .checking:
            Button("Close", role: .cancel) {
                state.showsSelfUpdateSheet = false
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))
            .keyboardShortcut(.cancelAction)

        case .upToDate:
            Button("Check Again") {
                Task { await state.checkForSelfUpdate(userInitiated: true) }
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))

            Button("Done") {
                state.showsSelfUpdateSheet = false
            }
            .buttonStyle(RemovalDialogButtonStyle(theme: theme))
            .keyboardShortcut(.defaultAction)

        case .available(let release):
            Button("View on GitHub") {
                if release.htmlURL.isSafeHTTPSURL {
                    openURL(release.htmlURL)
                }
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))

            Button("Later", role: .cancel) {
                state.showsSelfUpdateSheet = false
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))
            .keyboardShortcut(.cancelAction)

            Button("Update & Relaunch") {
                Task { await state.installSelfUpdate(release) }
            }
            .buttonStyle(RemovalDialogButtonStyle(theme: theme))
            .keyboardShortcut(.defaultAction)

        case .downloading, .verifying, .installing:
            Button("Close", role: .cancel) {
                state.showsSelfUpdateSheet = false
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))
            .disabled(isInstalling)

        case .failed(_, let release):
            Button("Open Releases Page") {
                let target = release?.htmlURL ?? URL(string: "https://github.com/huakwan/maczestkit/releases")!
                if target.isSafeHTTPSURL {
                    openURL(target)
                }
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))

            Button("Close", role: .cancel) {
                state.showsSelfUpdateSheet = false
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: false))
            .keyboardShortcut(.cancelAction)

            Button("Retry") {
                if let release {
                    Task { await state.installSelfUpdate(release) }
                } else {
                    Task { await state.checkForSelfUpdate(userInitiated: true) }
                }
            }
            .buttonStyle(RemovalDialogButtonStyle(theme: theme))
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct SelfUpdateNotesView: View {
    let notes: String
    let theme: SectionTheme

    private var blocks: [SelfUpdateNoteBlock] {
        SelfUpdateService.parseReleaseNoteBlocks(notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .versionHeading(let text):
                    Text(text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.top, index == 0 ? 0 : 6)
                case .sectionHeading(let text):
                    Text(text)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.secondary)
                        .padding(.top, index == 0 ? 0 : 4)
                case .bullet(let text):
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.callout)
                            .foregroundStyle(theme.accent)
                        Text(Self.attributedInlineMarkdown(text))
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(let text):
                    Text(Self.attributedInlineMarkdown(text))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private static func attributedInlineMarkdown(_ text: String) -> AttributedString {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attributed
        }
        return AttributedString(text)
    }
}
