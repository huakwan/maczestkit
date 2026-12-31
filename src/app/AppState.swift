import AppKit
import Darwin
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case systemJunk
    case largeOldFiles
    case orphanedFiles
    case applications
    case appSlimmer
    case appUpdates
    case devEnvironments
    case launchServices
    case homebrew

    var id: Self { self }

    var title: String {
        switch self {
        case .systemJunk: "System Junk"
        case .largeOldFiles: "Large & Old Files"
        case .orphanedFiles: "Orphaned Files"
        case .applications: "Applications"
        case .appSlimmer: "App Slimmer"
        case .appUpdates: "App Updates"
        case .devEnvironments: "Dev Environments"
        case .launchServices: "Launch Services"
        case .homebrew: "Homebrew"
        }
    }

    var symbol: String {
        switch self {
        case .systemJunk: "sparkles"
        case .largeOldFiles: "folder.fill"
        case .orphanedFiles: "folder.badge.questionmark"
        case .applications: "shippingbox"
        case .appSlimmer: "scissors"
        case .appUpdates: "arrow.down.app"
        case .devEnvironments: "terminal"
        case .launchServices: "gearshape.2"
        case .homebrew: "mug"
        }
    }
}

private final class LargeOldScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

@MainActor
final class AppState: ObservableObject {
    private let inventory = ApplicationInventory.current
    private let storageService = SystemStorageService.current
    private let junkService = SystemJunkService.current
    private let largeOldFilesService = LargeOldFilesService.current
    private let orphanedService = OrphanedFilesService.current
    private let slimmerService = AppSlimmerService.current
    private let appUpdateService = AppUpdateService.current
    private let devEnvService = DevEnvironmentsService.current
    private let launchServicesService = LaunchServicesService.current
    private let homebrewService = HomebrewService.current
    private let selfUpdateService = SelfUpdateService.current
    private let fullDiskAccessService = FullDiskAccessService.current
    private let soundService = SystemSoundService.shared

    @Published private(set) var fullDiskAccessStatus: FullDiskAccessStatus = FullDiskAccessService.current.status()
    let isAdHocSigned: Bool = FullDiskAccessService.isCurrentProcessAdHocSigned()

    @Published var selectedSection: SidebarSection = .systemJunk
    @Published var navigationBlockedMessage: String?

    @Published private(set) var apps: [InstalledApplication] = []
    @Published private var selections: [URL: ApplicationSelection] = [:]
    @Published private(set) var isScanning = false
    private(set) var hasScanned = false
    @Published private(set) var isRemoving = false
    @Published var focusedAppID: URL?
    @Published var confirmation: RemovalPlan?
    @Published var report: RemovalReport?

    @Published private(set) var appUpdateSummary: AppUpdateSummary?
    @Published private(set) var isCheckingAppUpdates = false
    @Published private(set) var hasCheckedAppUpdates = false
    @Published var appHomebrewUpdateConfirmation: AppHomebrewUpdatePlan?
    @Published var appGitHubLinkTarget: AppGitHubLinkTarget?
    @Published var appUpdateActionError: String?

    @Published private(set) var selfUpdateState: SelfUpdateState = .idle
    @Published var showsSelfUpdateSheet = false
    private var hasCheckedSelfUpdateOnLaunch = false

    @Published private(set) var junkCategories: [JunkCategory] = JunkCategoryID.allCases.map {
        JunkCategory(id: $0, items: [])
    }
    @Published private(set) var junkStage: JunkStage = .intro
    @Published private(set) var isScanningJunk = false
    @Published private(set) var isCleaningJunk = false
    @Published var focusedJunkCategoryID: JunkCategoryID = .userCaches
    @Published var junkCleanConfirmation: JunkCleanPlan?

    @Published private(set) var orphanedFiles: [OrphanedFile] = []
    @Published private(set) var orphanedStage: OrphanedStage = .intro
    @Published private(set) var isScanningOrphans = false
    @Published private(set) var isRemovingOrphans = false
    @Published var orphanedRemovalConfirmation: OrphanedRemovalPlan?

    @Published private(set) var largeOldFiles: [LargeOldFile] = []
    @Published private(set) var largeOldFilesStage: LargeOldFilesStage = .intro
    @Published var largeOldMinThreshold: LargeFileThreshold = .mb100
    @Published var largeOldSelectedKind: LargeFileKind?
    @Published var largeOldOnlyOld = false
    @Published var largeOldSort: LargeFileSort = .size
    @Published private(set) var isScanningLargeOldFiles = false
    @Published private(set) var largeOldScanCheckedCount = 0
    @Published private(set) var largeOldScanWasPartial = false
    @Published private(set) var isRemovingLargeOldFiles = false
    @Published var largeOldRemovalConfirmation: LargeOldRemovalPlan?

    @Published private(set) var slimmableApps: [SlimmableApplication] = []
    @Published private(set) var slimmerStage: AppSlimmerStage = .results
    @Published private(set) var isScanningSlimmer = false
    private(set) var hasScannedSlimmer = false
    @Published private(set) var isSlimmingApps = false
    @Published var appSlimConfirmation: AppSlimPlan?

    @Published private(set) var devEnvironmentGroups: [DevEnvironmentGroup] = []
    @Published private(set) var devEnvironmentStage: DevEnvironmentStage = .results
    @Published private(set) var isScanningDevEnvironments = false
    private(set) var hasScannedDevEnvironments = false
    @Published private(set) var isCleaningDevEnvironments = false
    @Published var focusedDevEnvironment: DevEnvironmentFocus = .all
    @Published var devEnvironmentRemovalConfirmation: DevEnvironmentRemovalPlan?
    @Published private(set) var orphanedWorkspaces: [DevEnvironmentID: [OrphanedIDEWorkspace]] = [:]
    @Published private(set) var isScanningWorkspaces = false
    @Published private(set) var scannedWorkspaceIDEs: Set<DevEnvironmentID> = []
    @Published var workspaceRemovalConfirmation: OrphanedWorkspaceRemovalPlan?
    @Published private(set) var pipPythonPath = ""
    @Published private(set) var pipPackages: [PipPackageInfo] = []
    @Published private(set) var isScanningPipPackages = false
    @Published private(set) var hasScannedPipPackages = false
    @Published private(set) var isUninstallingPipPackages = false
    @Published var pipErrorMessage: String?
    @Published var pipUninstallConfirmation: PipUninstallPlan?

    @Published private(set) var launchServices: [LaunchServiceItem] = []
    @Published private(set) var launchServicesStage: LaunchServicesStage = .results
    @Published private(set) var isScanningLaunchServices = false
    private(set) var hasScannedLaunchServices = false
    @Published private(set) var isRemovingLaunchServices = false
    @Published private(set) var busyLaunchServiceIDs: Set<String> = []
    @Published var launchServiceActionFeedback: LaunchServiceActionResult?
    @Published var launchServiceRemovalConfirmation: LaunchServiceRemovalPlan?

    @Published var selectedHomebrewTab: HomebrewTab = .maintenance
    @Published private(set) var homebrewStatus: HomebrewStatusSnapshot?
    @Published private(set) var hasLoadedHomebrew = false
    @Published private(set) var isLoadingHomebrew = false
    @Published private(set) var isPreviewingHomebrewCleanup = false
    @Published private(set) var homebrewActiveOperation: String?
    @Published private(set) var homebrewCLISession: HomebrewCLISession?
    @Published private(set) var homebrewDoctorReport: HomebrewDoctorReport?
    @Published private(set) var homebrewLastResult: HomebrewCommandResult?
    @Published private(set) var homebrewCatalog: [HomebrewCatalogPackage] = []
    @Published private(set) var isLoadingHomebrewCatalog = false
    @Published private(set) var homebrewCatalogError: String?
    @Published var homebrewCleanupPruneAll = false
    @Published var homebrewCleanupConfirmation: HomebrewCleanupConfirmation?
    @Published var homebrewUninstallConfirmation: HomebrewCatalogPackage?
    @Published var homebrewUntapConfirmation: HomebrewTap?

    @Published private(set) var diskSpace: DiskSpaceInfo?
    @Published private(set) var trashStatus: TrashStatus = .loading
    @Published private(set) var isEmptyingTrash = false
    @Published private(set) var isConfirmingEmptyTrash = false
    @Published private(set) var trashEmptyNote: String?

    private var lastTrashSignature: UInt64?
    private var isMeasuringTrash = false
    private var confirmResetTask: Task<Void, Never>?
    private var emptyNoteResetTask: Task<Void, Never>?
    private var appScanTask: Task<[InstalledApplication], Never>?
    private var junkScanTask: Task<[JunkCategory], Never>?
    private var largeOldScanTask: Task<LargeOldScanResult, Never>?
    private var largeOldScanCancellation: LargeOldScanCancellation?
    private var orphanScanTask: Task<OrphanedScanOutcome, Never>?
    private var slimmerScanTask: Task<[SlimmableApplication], Never>?
    private var devEnvScanTask: Task<[DevEnvironmentGroup], Never>?
    private var workspaceScanTask: Task<[OrphanedIDEWorkspace], Never>?
    private var pipScanTask: Task<Result<[PipPackageInfo], Error>, Never>?
    private var pipSizeTask: Task<Void, Never>?
    private var appUpdateCheckTask: Task<AppUpdateSummary, Never>?
    private var launchServicesScanTask: Task<[LaunchServiceItem], Never>?
    private var homebrewLoadTask: Task<HomebrewStatusSnapshot, Never>?
    private var homebrewCleanupPreviewTask: Task<HomebrewCleanupPreview, Never>?
    private var homebrewCatalogTask: Task<[HomebrewCatalogPackage], Error>?

    var isBusy: Bool { isScanning || isRemoving || isUpdatingSelf }
    var isUpdatingSelf: Bool { selfUpdateState.isActive }
    var isJunkBusy: Bool { isScanningJunk || isCleaningJunk }
    var isLargeOldBusy: Bool { isScanningLargeOldFiles || isRemovingLargeOldFiles }
    var isOrphanBusy: Bool { isScanningOrphans || isRemovingOrphans }
    var isSlimmerBusy: Bool { isScanningSlimmer || isSlimmingApps }
    var isDevEnvBusy: Bool { isScanningDevEnvironments || isCleaningDevEnvironments || isUninstallingPipPackages }
    var isLaunchServicesBusy: Bool {
        isScanningLaunchServices || isRemovingLaunchServices || !busyLaunchServiceIDs.isEmpty
    }
    var isHomebrewBusy: Bool {
        isLoadingHomebrew
            || isPreviewingHomebrewCleanup
            || homebrewActiveOperation != nil
            || (homebrewCLISession?.isFinished == false)
    }

    var activeInProgressMessage: String? {
        if isRemoving {
            return "Uninstalling applications is in progress. Please wait until it finishes before switching sections."
        }
        if isSlimmingApps {
            return "App Slimmer is modifying application binaries. Please wait until it finishes before switching sections."
        }
        if isCleaningJunk {
            return "Cleaning System Junk is in progress. Please wait until it finishes before switching sections."
        }
        if isRemovingOrphans {
            return "Moving orphaned files to Trash is in progress. Please wait until it finishes before switching sections."
        }
        if isRemovingLargeOldFiles {
            return "Moving large files to Trash is in progress. Please wait until it finishes before switching sections."
        }
        if isCleaningDevEnvironments || isUninstallingPipPackages {
            return "Development environment cleanup is in progress. Please wait until it finishes before switching sections."
        }
        if isRemovingLaunchServices {
            return "Moving launch services to Trash is in progress. Please wait until it finishes before switching sections."
        }
        if homebrewActiveOperation != nil || (homebrewCLISession?.isFinished == false) {
            return "A Homebrew command is currently running. Please wait until it finishes before switching sections."
        }
        return nil
    }

    func selectSection(_ section: SidebarSection) {
        guard section != selectedSection else { return }
        if let message = activeInProgressMessage {
            navigationBlockedMessage = message
            return
        }
        cancelLoadingTasks(for: selectedSection)
        selectedSection = section
    }

    private func cancelLoadingTasks(for section: SidebarSection) {
        switch section {
        case .applications:
            appScanTask?.cancel()
            appScanTask = nil
            isScanning = false
        case .appUpdates:
            appUpdateCheckTask?.cancel()
            appUpdateCheckTask = nil
            isCheckingAppUpdates = false
        case .systemJunk:
            junkScanTask?.cancel()
            junkScanTask = nil
            isScanningJunk = false
        case .largeOldFiles:
            largeOldScanCancellation?.cancel()
            largeOldScanCancellation = nil
            largeOldScanTask?.cancel()
            largeOldScanTask = nil
            isScanningLargeOldFiles = false
        case .orphanedFiles:
            orphanScanTask?.cancel()
            orphanScanTask = nil
            isScanningOrphans = false
        case .appSlimmer:
            slimmerScanTask?.cancel()
            slimmerScanTask = nil
            isScanningSlimmer = false
        case .devEnvironments:
            devEnvScanTask?.cancel()
            devEnvScanTask = nil
            isScanningDevEnvironments = false
            workspaceScanTask?.cancel()
            workspaceScanTask = nil
            isScanningWorkspaces = false
            pipScanTask?.cancel()
            pipScanTask = nil
            isScanningPipPackages = false
            pipSizeTask?.cancel()
            pipSizeTask = nil
        case .launchServices:
            launchServicesScanTask?.cancel()
            launchServicesScanTask = nil
            isScanningLaunchServices = false
        case .homebrew:
            homebrewLoadTask?.cancel()
            homebrewLoadTask = nil
            homebrewCleanupPreviewTask?.cancel()
            homebrewCleanupPreviewTask = nil
            homebrewCatalogTask?.cancel()
            homebrewCatalogTask = nil
            isLoadingHomebrew = false
            isPreviewingHomebrewCleanup = false
            isLoadingHomebrewCatalog = false
        }
    }
    var homebrewOutdatedByID: [String: HomebrewOutdatedPackage] {
        Dictionary(
            uniqueKeysWithValues: (homebrewStatus?.outdated ?? []).map { ($0.id, $0) }
        )
    }
    var focusedApp: InstalledApplication? { apps.first { $0.id == focusedAppID } }
    var estimatedSize: Int64 { apps.reduce(0) { $0 + $1.totalSize } }
    var availableAppUpdateCount: Int { appUpdateSummary?.updatesAvailable.count ?? 0 }

    var orphanedTotalSize: Int64 {
        orphanedFiles.reduce(0) { $0 + $1.size }
    }

    var largeOldTotalSize: Int64 {
        largeOldFiles.reduce(0) { $0 + $1.size }
    }

    var largeOldCount: Int {
        largeOldFiles.count
    }

    var largeOldSelectedCount: Int {
        largeOldFiles.filter(\.isSelected).count
    }

    var largeOldSelectedSize: Int64 {
        largeOldFiles.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    var orphanedSelectedCount: Int {
        orphanedFiles.filter(\.isSelected).count
    }

    var orphanedSelectedSize: Int64 {
        orphanedFiles.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    var orphanedRemovalPlan: OrphanedRemovalPlan {
        OrphanedRemovalPlan(items: orphanedFiles.filter(\.isSelected))
    }

    var slimmerTotalSavings: Int64 {
        slimmableApps.reduce(0) { $0 + $1.estimatedSavings }
    }

    var selectedSlimmableApps: [SlimmableApplication] {
        slimmableApps.filter(\.isSelected)
    }

    var appSlimPlan: AppSlimPlan {
        AppSlimPlan(apps: selectedSlimmableApps)
    }

    var devEnvTotalSize: Int64 {
        devEnvironmentGroups.reduce(0) { $0 + $1.totalSize }
    }

    var devEnvTotalPathCount: Int {
        devEnvironmentGroups.reduce(0) { $0 + $1.items.count }
    }

    var devEnvSelectedCount: Int {
        devEnvironmentGroups.reduce(0) { $0 + $1.selectedCount }
    }

    var devEnvSelectedSize: Int64 {
        devEnvironmentGroups.reduce(0) { $0 + $1.selectedSize }
    }

    func devEnvRemovalPlan(mode: DevEnvironmentRemovalMode = .moveFolderToTrash) -> DevEnvironmentRemovalPlan {
        let items = devEnvironmentGroups.flatMap { $0.items.filter(\.isSelected) }
        return DevEnvironmentRemovalPlan(items: items, mode: mode)
    }

    var selectedPipPackages: [PipPackageInfo] {
        pipPackages.filter(\.isSelected)
    }

    var orphanedLaunchServiceCount: Int {
        launchServices.filter(\.isOrphaned).count
    }

    var selectedLaunchServices: [LaunchServiceItem] {
        launchServices.filter(\.isSelected)
    }

    var launchServiceRemovalPlan: LaunchServiceRemovalPlan {
        LaunchServiceRemovalPlan(items: selectedLaunchServices.filter(\.canRemoveToTrash))
    }

    var focusedJunkCategory: JunkCategory {
        junkCategories.first { $0.id == focusedJunkCategoryID } ?? JunkCategory(id: focusedJunkCategoryID, items: [])
    }

    var junkTotalFound: Int64 {
        junkCategories.reduce(0) { $0 + $1.totalSize }
    }

    var junkSelectedTotal: Int64 {
        junkCategories.reduce(0) { $0 + $1.selectedSize }
    }

    var junkSelectedCount: Int {
        junkCategories.reduce(0) { $0 + $1.selectedCount }
    }

    var junkCleanPlan: JunkCleanPlan {
        let selectedItems = junkCategories.flatMap { $0.items.filter(\.isSelected) }
        let trashCount = junkCategories.first { $0.id == .trash }?.selectedCount ?? 0
        return JunkCleanPlan(items: selectedItems, trashItemCount: trashCount)
    }

    var selection: RemovalPlan {
        RemovalPlan(items: apps.compactMap { selections[$0.id]?.removalItem(for: $0) })
    }

    func coverage(for app: InstalledApplication) -> ApplicationSelection.Coverage {
        selections[app.id]?.coverage ?? .none
    }

    func toggle(_ app: InstalledApplication) {
        selections[app.id, default: ApplicationSelection()].toggleApplication(app)
        focusedAppID = app.id
    }

    func isSelected(_ file: RelatedFile, for app: InstalledApplication) -> Bool {
        selections[app.id]?.contains(file) == true
    }

    func select(_ file: RelatedFile, for app: InstalledApplication, selected: Bool) {
        selections[app.id, default: ApplicationSelection()].set(file, selected: selected)
    }

    func refresh() async {
        guard !isBusy else { return }
        isScanning = true
        let completed = await loadInventory()
        if completed {
            hasScanned = true
        }
        isScanning = false
    }

    // MARK: - App Updates

    func checkAppUpdates(forceRescanApps: Bool = false) async {
        guard !isCheckingAppUpdates else { return }
        if !hasScanned || forceRescanApps {
            await refresh()
        }
        guard hasScanned, !isBusy else { return }

        isCheckingAppUpdates = true
        let currentApps = self.apps
        let service = self.appUpdateService
        let task = Task.detached(priority: .userInitiated) {
            await service.checkUpdates(for: currentApps)
        }
        appUpdateCheckTask = task

        let summary = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, appUpdateCheckTask != nil else {
            return
        }
        appUpdateCheckTask = nil
        appUpdateSummary = summary
        hasCheckedAppUpdates = true
        isCheckingAppUpdates = false
    }

    func openUpdateURL(_ url: URL) {
        guard url.isSafeExternalUpdateURL else { return }
        NSWorkspace.shared.open(url)
    }

    func requestGitHubLink(for result: AppUpdateResult) {
        appGitHubLinkTarget = AppGitHubLinkTarget(
            appURL: result.appURL,
            appName: result.appName,
            bundleID: result.bundleID,
            currentRepo: result.githubRepo,
            isManualLink: result.isManualGitHubRepo
        )
    }

    func saveGitHubLink(_ repo: GitHubRepo?, for target: AppGitHubLinkTarget) async {
        AppUpdateService.saveCustomGitHubRepo(repo, forBundleID: target.bundleID)
        if appGitHubLinkTarget?.id == target.id {
            appGitHubLinkTarget = nil
        }

        let existingApp = apps.first(where: { $0.url == target.appURL })
        let targetURL = target.appURL
        let service = self.appUpdateService
        let updatedResult = await Task.detached(priority: .userInitiated) { () -> AppUpdateResult? in
            let resolvedApp: InstalledApplication?
            if let existingApp {
                resolvedApp = existingApp
            } else if let bundle = ApplicationInventory.current.appBundle(at: targetURL) {
                resolvedApp = InstalledApplication(
                    url: bundle.url,
                    name: bundle.name,
                    bundleID: bundle.bundleID,
                    version: bundle.version,
                    size: 0,
                    identity: bundle.identity,
                    relatedFiles: [],
                    sharesSupportFiles: false,
                    isRunning: false
                )
            } else {
                resolvedApp = nil
            }
            guard let resolvedApp else { return nil }
            return await service.checkUpdate(for: resolvedApp)
        }.value
        guard let updatedResult else { return }

        var updatedResults = appUpdateSummary?.results ?? []
        if let index = updatedResults.firstIndex(where: { $0.appURL == targetURL }) {
            updatedResults[index] = updatedResult
        } else {
            updatedResults.append(updatedResult)
        }
        appUpdateSummary = AppUpdateSummary(checkedAt: Date(), results: updatedResults)
        hasCheckedAppUpdates = true
    }

    func requestHomebrewUpdate(for result: AppUpdateResult) {
        guard !isHomebrewBusy,
              activeInProgressMessage == nil,
              result.canUpdateViaHomebrew,
              let token = result.caskToken else {
            return
        }
        let running = ApplicationInventory.current.appBundle(at: result.appURL)
            .map { RunningApplications.contains($0) } ?? false
        appHomebrewUpdateConfirmation = AppHomebrewUpdatePlan(
            result: result,
            caskToken: token,
            isAdoption: !result.installedViaHomebrew,
            isRunning: running
        )
    }

    func confirmHomebrewUpdate(_ plan: AppHomebrewUpdatePlan) async {
        guard appHomebrewUpdateConfirmation?.id == plan.id,
              !isHomebrewBusy,
              activeInProgressMessage == nil else {
            return
        }
        appHomebrewUpdateConfirmation = nil
        appUpdateActionError = nil

        if let bundle = ApplicationInventory.current.appBundle(at: plan.result.appURL),
           RunningApplications.contains(bundle) {
            await RunningApplications.quit(bundle)
            if RunningApplications.contains(bundle) {
                appUpdateActionError = "\(plan.result.appName) is still running. Quit it first before updating."
                return
            }
        }

        selectedSection = .homebrew
        let title = plan.isAdoption
            ? "Adopting & Updating \(plan.result.appName)"
            : "Upgrading \(plan.result.appName)"
        await performHomebrewOperation(title: title, command: plan.command) { service, onOutput in
            if plan.isAdoption {
                return service.installCaskForce(name: plan.caskToken, onOutput: onOutput)
            }
            return service.upgradeCatalogPackage(name: plan.caskToken, kind: .cask, onOutput: onOutput)
        }
        if homebrewLastResult?.isSuccess == true {
            hasCheckedAppUpdates = false
            if !isBusy {
                hasScanned = false
            }
        }
    }

    func confirmProfileRemoval(_ profile: ChromeProfile, from app: InstalledApplication) {
        guard !isBusy, !app.isRunning, profile.canSelect else { return }
        confirmation = RemovalPlan(items: [.init(app: app, relatedFiles: profile.files, scope: .profile(profile))])
    }

    func requestRemoval() {
        guard !isBusy, !isEmptyingTrash, !isCleaningJunk, !isRemovingLargeOldFiles, !isSlimmingApps, report == nil, confirmation == nil else { return }
        let plan = selection
        guard !plan.items.isEmpty else { return }
        confirmation = plan
    }

    func confirmRemoval(_ plan: RemovalPlan) async {
        guard confirmation?.id == plan.id else { return }
        await remove(plan)
    }

    func refreshFullDiskAccessStatus() {
        fullDiskAccessStatus = fullDiskAccessService.status()
        FullDiskAccessService.recordPermissionStatus(fullDiskAccessStatus)
    }

    func openFullDiskAccessSettings() {
        if NSWorkspace.shared.open(FullDiskAccessService.settingsURL) {
            return
        }
        if NSWorkspace.shared.open(FullDiskAccessService.legacySettingsURL) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    func scanSystemJunk() async {
        guard !isJunkBusy, !isEmptyingTrash else { return }
        refreshFullDiskAccessStatus()
        junkCleanConfirmation = nil
        isScanningJunk = true

        let runningIdentifiers = currentRunningIdentifiers()
        let junkService = self.junkService
        let task = Task.detached(priority: .userInitiated) {
            junkService.scan(runningIdentifiers: runningIdentifiers)
        }
        junkScanTask = task
        let scanned = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, junkScanTask != nil else {
            return
        }
        junkScanTask = nil
        junkCategories = scanned
        junkStage = .results
        isScanningJunk = false
    }

    func toggleJunkCategory(_ categoryID: JunkCategoryID) {
        guard !isJunkBusy,
              let index = junkCategories.firstIndex(where: { $0.id == categoryID }) else {
            return
        }
        let selectAll = junkCategories[index].selectionState == .none
        for itemIndex in junkCategories[index].items.indices {
            junkCategories[index].items[itemIndex].isSelected =
                selectAll && !junkCategories[index].items[itemIndex].isInUse
        }
    }

    func setJunkItemSelected(_ itemURL: URL, in categoryID: JunkCategoryID, selected: Bool) {
        guard !isJunkBusy,
              let categoryIndex = junkCategories.firstIndex(where: { $0.id == categoryID }),
              let itemIndex = junkCategories[categoryIndex].items.firstIndex(where: { $0.url == itemURL }) else {
            return
        }
        junkCategories[categoryIndex].items[itemIndex].isSelected = selected
    }

    func setJunkItemsSelected(_ itemURLs: Set<URL>, in categoryID: JunkCategoryID, selected: Bool) {
        guard !isJunkBusy,
              !itemURLs.isEmpty,
              let categoryIndex = junkCategories.firstIndex(where: { $0.id == categoryID }) else {
            return
        }
        for itemIndex in junkCategories[categoryIndex].items.indices {
            let item = junkCategories[categoryIndex].items[itemIndex]
            guard itemURLs.contains(item.url) else { continue }
            junkCategories[categoryIndex].items[itemIndex].isSelected = selected && !item.isInUse
        }
    }

    func requestCleanSystemJunk() {
        guard !isJunkBusy, !isEmptyingTrash, !isRemoving, !isRemovingOrphans, !isRemovingLargeOldFiles, !isSlimmingApps else { return }
        let plan = junkCleanPlan
        guard !plan.items.isEmpty else { return }
        junkCleanConfirmation = plan
    }

    func confirmCleanSystemJunk(_ plan: JunkCleanPlan) async {
        guard junkCleanConfirmation?.id == plan.id,
              !isJunkBusy, !isEmptyingTrash, !isRemoving, !isRemovingOrphans, !isRemovingLargeOldFiles, !isSlimmingApps else {
            return
        }
        junkCleanConfirmation = nil
        isCleaningJunk = true

        let junkService = self.junkService
        let report = await Task.detached(priority: .userInitiated) {
            junkService.clean(plan)
        }.value

        for categoryIndex in junkCategories.indices {
            junkCategories[categoryIndex].items.removeAll { !$0.url.lstatExists }
        }

        await refreshStorage(forceTrashScan: true)
        junkStage = .done(report)
        isCleaningJunk = false
        if report.cleanedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissJunkDone() {
        junkStage = .results
    }

    func scanOrphanedFiles() async {
        guard !isOrphanBusy else { return }
        refreshFullDiskAccessStatus()
        orphanedRemovalConfirmation = nil
        isScanningOrphans = true

        let runningIdentifiers = currentRunningIdentifiers()
        let orphanedService = self.orphanedService
        let task = Task.detached(priority: .userInitiated) {
            orphanedService.scan(runningIdentifiers: runningIdentifiers)
        }
        orphanScanTask = task
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, orphanScanTask != nil else {
            return
        }
        orphanScanTask = nil
        switch outcome {
        case .completed(let scanned):
            orphanedFiles = scanned
            orphanedStage = .results
        case .failed(let message):
            orphanedFiles = []
            orphanedStage = .error(message)
        }
        isScanningOrphans = false
    }

    func setOrphanSelected(_ itemURL: URL, selected: Bool) {
        guard !isOrphanBusy,
              let index = orphanedFiles.firstIndex(where: { $0.url == itemURL }) else {
            return
        }
        orphanedFiles[index].isSelected = selected
    }

    func setOrphansSelected(_ itemURLs: Set<URL>, selected: Bool) {
        guard !isOrphanBusy, !itemURLs.isEmpty else { return }
        for index in orphanedFiles.indices where itemURLs.contains(orphanedFiles[index].url) {
            orphanedFiles[index].isSelected = selected
        }
    }

    func deselectOrphans(confidence: OrphanedConfidence) {
        guard !isOrphanBusy else { return }
        for index in orphanedFiles.indices where orphanedFiles[index].confidence == confidence {
            orphanedFiles[index].isSelected = false
        }
    }

    func requestRemoveOrphanedFiles() {
        guard !isOrphanBusy, !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingLargeOldFiles, !isSlimmingApps else { return }
        let plan = orphanedRemovalPlan
        guard !plan.items.isEmpty else { return }
        orphanedRemovalConfirmation = plan
    }

    func confirmRemoveOrphanedFiles(_ plan: OrphanedRemovalPlan) async {
        guard orphanedRemovalConfirmation?.id == plan.id,
              !isOrphanBusy, !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingLargeOldFiles, !isSlimmingApps else {
            return
        }
        orphanedRemovalConfirmation = nil
        isRemovingOrphans = true

        let runningIdentifiers = currentRunningIdentifiers()
        let orphanedService = self.orphanedService
        let report = await Task.detached(priority: .userInitiated) {
            orphanedService.remove(plan, runningIdentifiers: runningIdentifiers)
        }.value

        orphanedFiles.removeAll { !$0.url.lstatExists }
        await refreshStorage(forceTrashScan: true)
        orphanedStage = .done(report)
        isRemovingOrphans = false
        if report.movedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissOrphanedDone() {
        orphanedStage = .results
    }

    // MARK: - Large & Old Files

    func scanLargeOldFiles() async {
        guard !isLargeOldBusy else { return }
        refreshFullDiskAccessStatus()
        largeOldRemovalConfirmation = nil
        largeOldScanCheckedCount = 0
        largeOldScanWasPartial = false
        isScanningLargeOldFiles = true

        let minBytes = largeOldMinThreshold.minBytes
        let service = self.largeOldFilesService
        let cancellation = LargeOldScanCancellation()
        largeOldScanCancellation = cancellation

        let onProgress: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor [weak self] in
                guard let self, self.isScanningLargeOldFiles else { return }
                self.largeOldScanCheckedCount = count
            }
        }

        let task = Task.detached(priority: .userInitiated) {
            service.scan(
                minBytes: minBytes,
                isCancelled: { cancellation.isCancelled || Task.isCancelled },
                onProgress: onProgress
            )
        }
        largeOldScanTask = task

        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            cancellation.cancel()
            task.cancel()
        }

        guard !Task.isCancelled, !task.isCancelled, largeOldScanTask != nil else {
            return
        }
        largeOldScanTask = nil
        largeOldScanCancellation = nil
        largeOldFiles = result.files
        largeOldScanCheckedCount = result.checkedCount
        largeOldScanWasPartial = result.wasCancelled
        if let selectedKind = largeOldSelectedKind,
           !result.files.contains(where: { $0.kind == selectedKind }) {
            largeOldSelectedKind = nil
        }
        largeOldFilesStage = .results
        isScanningLargeOldFiles = false
    }

    func stopLargeOldFilesScan() {
        guard isScanningLargeOldFiles else { return }
        largeOldScanCancellation?.cancel()
    }

    func toggleLargeOldOnlyOld() {
        guard !isLargeOldBusy else { return }
        largeOldOnlyOld.toggle()
        if largeOldOnlyOld, let selectedKind = largeOldSelectedKind {
            let ageFiles = filterLargeOldFilesByAge(largeOldFiles, oldOnly: true)
            if !ageFiles.contains(where: { $0.kind == selectedKind }) {
                largeOldSelectedKind = nil
            }
        }
    }

    func resetLargeOldFilesToIntro() {
        guard !isLargeOldBusy else { return }
        largeOldRemovalConfirmation = nil
        largeOldFiles = []
        largeOldSelectedKind = nil
        largeOldOnlyOld = false
        largeOldScanWasPartial = false
        largeOldScanCheckedCount = 0
        largeOldFilesStage = .intro
    }

    func setLargeOldFileSelected(_ url: URL, selected: Bool) {
        guard !isLargeOldBusy,
              let index = largeOldFiles.firstIndex(where: { $0.url == url }) else {
            return
        }
        largeOldFiles[index].isSelected = selected
    }

    func clearLargeOldFileSelection() {
        guard !isLargeOldBusy else { return }
        for index in largeOldFiles.indices {
            largeOldFiles[index].isSelected = false
        }
    }

    func requestRemoveLargeOldFiles(visibleURLs: Set<URL>) {
        guard !isLargeOldBusy, !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isSlimmingApps else {
            return
        }
        let selected = largeOldFiles.filter(\.isSelected)
        guard !selected.isEmpty else { return }
        let hiddenCount = selected.filter { !visibleURLs.contains($0.url) }.count
        largeOldRemovalConfirmation = LargeOldRemovalPlan(items: selected, hiddenSelectedCount: hiddenCount)
    }

    func confirmRemoveLargeOldFiles(_ plan: LargeOldRemovalPlan) async {
        guard largeOldRemovalConfirmation?.id == plan.id,
              !isLargeOldBusy, !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isSlimmingApps else {
            return
        }
        largeOldRemovalConfirmation = nil
        isRemovingLargeOldFiles = true

        let service = self.largeOldFilesService
        let report = await Task.detached(priority: .userInitiated) {
            service.remove(plan)
        }.value

        largeOldFiles.removeAll { !$0.url.lstatExists }
        if let selectedKind = largeOldSelectedKind,
           !largeOldFiles.contains(where: { $0.kind == selectedKind }) {
            largeOldSelectedKind = nil
        }
        await refreshStorage(forceTrashScan: true)
        largeOldFilesStage = .done(report)
        isRemovingLargeOldFiles = false
        if report.movedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissLargeOldFilesDone() {
        largeOldFilesStage = .results
    }

    // MARK: - Launch Services

    func scanLaunchServices() async {
        guard !isScanningLaunchServices, !isRemovingLaunchServices else { return }
        refreshFullDiskAccessStatus()
        launchServiceRemovalConfirmation = nil
        isScanningLaunchServices = true

        let selectedIDs = Set(launchServices.filter(\.isSelected).map(\.id))
        let service = self.launchServicesService
        let task = Task.detached(priority: .userInitiated) {
            service.scan()
        }
        launchServicesScanTask = task
        let scanned = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, launchServicesScanTask != nil else {
            return
        }
        launchServicesScanTask = nil
        launchServices = scanned.map { item in
            var copy = item
            if copy.canRemoveToTrash && selectedIDs.contains(copy.id) {
                copy.isSelected = true
            }
            return copy
        }
        launchServicesStage = .results
        hasScannedLaunchServices = true
        isScanningLaunchServices = false
    }

    func toggleLaunchServiceSelection(_ id: String) {
        guard !isRemovingLaunchServices,
              let index = launchServices.firstIndex(where: { $0.id == id }),
              launchServices[index].canRemoveToTrash else {
            return
        }
        launchServices[index].isSelected.toggle()
    }

    func selectAllOrphanedLaunchServices() {
        guard !isRemovingLaunchServices else { return }
        for index in launchServices.indices where launchServices[index].isOrphaned && launchServices[index].canRemoveToTrash {
            launchServices[index].isSelected = true
        }
    }

    func clearLaunchServiceSelection() {
        guard !isRemovingLaunchServices else { return }
        for index in launchServices.indices {
            launchServices[index].isSelected = false
        }
    }

    func performLaunchServiceAction(_ action: LaunchServiceAction, on item: LaunchServiceItem) async {
        guard !isRemovingLaunchServices,
              !busyLaunchServiceIDs.contains(item.id),
              item.canControlLifecycle else {
            return
        }
        busyLaunchServiceIDs.insert(item.id)

        let service = self.launchServicesService
        let result = await Task.detached(priority: .userInitiated) {
            service.perform(action, on: item)
        }.value

        busyLaunchServiceIDs.remove(item.id)
        launchServiceActionFeedback = result
        await scanLaunchServices()
    }

    func clearLaunchServiceFeedback() {
        launchServiceActionFeedback = nil
    }

    func requestRemoveSelectedLaunchServices() {
        guard !isRemovingLaunchServices, !isScanningLaunchServices,
              activeInProgressMessage == nil, !isEmptyingTrash else {
            return
        }
        let plan = launchServiceRemovalPlan
        guard !plan.items.isEmpty else { return }
        launchServiceRemovalConfirmation = plan
    }

    func confirmRemoveLaunchServices(_ plan: LaunchServiceRemovalPlan) async {
        guard launchServiceRemovalConfirmation?.id == plan.id,
              !isRemovingLaunchServices, activeInProgressMessage == nil, !isEmptyingTrash else {
            return
        }
        launchServiceRemovalConfirmation = nil
        isRemovingLaunchServices = true
        launchServiceActionFeedback = nil

        let service = self.launchServicesService
        let report = await Task.detached(priority: .userInitiated) {
            service.remove(plan)
        }.value

        let rescanned = await Task.detached(priority: .userInitiated) {
            service.scan()
        }.value
        launchServices = rescanned
        hasScannedLaunchServices = true
        await refreshStorage(forceTrashScan: true)
        launchServicesStage = .done(report)
        isRemovingLaunchServices = false
        if report.removedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissLaunchServicesDone() {
        launchServicesStage = .results
    }

    // MARK: - App Slimmer

    func scanSlimmableApps() async {
        guard !isSlimmerBusy else { return }
        appSlimConfirmation = nil
        isScanningSlimmer = true

        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap { $0.bundleIdentifier?.lowercased() }
        )
        let slimmerService = self.slimmerService
        let task = Task.detached(priority: .userInitiated) {
            slimmerService.scan(runningBundleIDs: runningBundleIDs)
        }
        slimmerScanTask = task
        let scanned = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, slimmerScanTask != nil else {
            return
        }
        slimmerScanTask = nil
        slimmableApps = scanned
        slimmerStage = .results
        hasScannedSlimmer = true
        isScanningSlimmer = false
    }

    func setSlimmableAppSelected(_ appURL: URL, selected: Bool) {
        guard !isSlimmerBusy,
              let index = slimmableApps.firstIndex(where: { $0.url == appURL }) else {
            return
        }
        slimmableApps[index].isSelected = selected
    }

    func requestSlimApps() {
        guard !isSlimmerBusy, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isEmptyingTrash else { return }
        let plan = appSlimPlan
        guard !plan.apps.isEmpty else { return }
        appSlimConfirmation = plan
    }

    func confirmSlimApps(_ plan: AppSlimPlan) async {
        guard appSlimConfirmation?.id == plan.id,
              !isSlimmerBusy, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isEmptyingTrash else {
            return
        }
        appSlimConfirmation = nil
        isSlimmingApps = true

        let slimmerService = self.slimmerService
        let report = await Task.detached(priority: .userInitiated) {
            await slimmerService.slim(plan)
        }.value

        slimmableApps.removeAll { report.slimmedAppURLs.contains($0.url) }
        for index in slimmableApps.indices {
            slimmableApps[index].isSelected = false
        }
        if report.slimmedApps > 0 {
            hasScanned = false
        }
        await refreshStorage(forceTrashScan: false)
        slimmerStage = .done(report)
        isSlimmingApps = false
        if report.slimmedApps > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissSlimmerDone() {
        slimmerStage = .results
    }

    // MARK: - Dev Environments

    func scanDevEnvironments() async {
        guard !isDevEnvBusy else { return }
        devEnvironmentRemovalConfirmation = nil
        isScanningDevEnvironments = true

        let service = self.devEnvService
        let task = Task.detached(priority: .userInitiated) {
            service.scan()
        }
        devEnvScanTask = task
        let scanned = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, devEnvScanTask != nil else {
            return
        }
        devEnvScanTask = nil
        devEnvironmentGroups = scanned
        devEnvironmentStage = .results
        hasScannedDevEnvironments = true
        isScanningDevEnvironments = false
    }

    func toggleDevEnvItem(_ itemURL: URL) {
        guard !isDevEnvBusy else { return }
        for groupIndex in devEnvironmentGroups.indices {
            if let itemIndex = devEnvironmentGroups[groupIndex].items.firstIndex(where: { $0.url == itemURL }) {
                devEnvironmentGroups[groupIndex].items[itemIndex].isSelected.toggle()
                return
            }
        }
    }

    func toggleDevEnvGroup(_ environmentID: DevEnvironmentID) {
        guard !isDevEnvBusy,
              let groupIndex = devEnvironmentGroups.firstIndex(where: { $0.id == environmentID }) else {
            return
        }
        let shouldSelect = devEnvironmentGroups[groupIndex].selectionState != .all
        for itemIndex in devEnvironmentGroups[groupIndex].items.indices {
            devEnvironmentGroups[groupIndex].items[itemIndex].isSelected = shouldSelect
        }
    }

    func setAllDevEnvSelection(in environmentID: DevEnvironmentID?, selected: Bool) {
        guard !isDevEnvBusy else { return }
        for groupIndex in devEnvironmentGroups.indices {
            if let environmentID, devEnvironmentGroups[groupIndex].id != environmentID {
                continue
            }
            for itemIndex in devEnvironmentGroups[groupIndex].items.indices {
                devEnvironmentGroups[groupIndex].items[itemIndex].isSelected = selected
            }
        }
    }

    func requestRemoveDevEnvironments(mode: DevEnvironmentRemovalMode = .moveFolderToTrash) {
        guard !isDevEnvBusy, activeInProgressMessage == nil, !isEmptyingTrash else { return }
        let plan = devEnvRemovalPlan(mode: mode)
        guard !plan.items.isEmpty else { return }
        devEnvironmentRemovalConfirmation = plan
    }

    func confirmRemoveDevEnvironments(_ plan: DevEnvironmentRemovalPlan) async {
        guard devEnvironmentRemovalConfirmation?.id == plan.id,
              !isDevEnvBusy, activeInProgressMessage == nil, !isEmptyingTrash else {
            return
        }
        devEnvironmentRemovalConfirmation = nil
        isCleaningDevEnvironments = true

        let service = self.devEnvService
        let report = await Task.detached(priority: .userInitiated) {
            service.remove(plan)
        }.value

        let rescanned = await Task.detached(priority: .userInitiated) {
            service.scan()
        }.value

        devEnvironmentGroups = rescanned
        await refreshStorage(forceTrashScan: true)
        devEnvironmentStage = .done(report)
        isCleaningDevEnvironments = false
        if report.movedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func dismissDevEnvDone() {
        devEnvironmentStage = .results
    }

    func scanOrphanedWorkspaces(for environmentID: DevEnvironmentID) async {
        guard environmentID.supportsWorkspaceCleaner, !isScanningWorkspaces, !isCleaningDevEnvironments else { return }
        isScanningWorkspaces = true

        let service = self.devEnvService
        let task = Task.detached(priority: .userInitiated) {
            service.scanOrphanedWorkspaces(for: environmentID)
        }
        workspaceScanTask = task
        let found = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, workspaceScanTask != nil else {
            return
        }
        workspaceScanTask = nil
        orphanedWorkspaces[environmentID] = found
        scannedWorkspaceIDEs.insert(environmentID)
        isScanningWorkspaces = false
    }

    func requestRemoveWorkspaces(ide: DevEnvironmentID, workspaces: [OrphanedIDEWorkspace]) {
        guard !isDevEnvBusy, activeInProgressMessage == nil, !isEmptyingTrash, !workspaces.isEmpty else { return }
        workspaceRemovalConfirmation = OrphanedWorkspaceRemovalPlan(ideTitle: ide.title, workspaces: workspaces)
    }

    func confirmRemoveWorkspaces(_ plan: OrphanedWorkspaceRemovalPlan) async {
        guard workspaceRemovalConfirmation?.id == plan.id,
              !isDevEnvBusy, activeInProgressMessage == nil, !isEmptyingTrash else {
            return
        }
        workspaceRemovalConfirmation = nil
        isCleaningDevEnvironments = true

        let service = self.devEnvService
        let report = await Task.detached(priority: .userInitiated) {
            service.removeOrphanedWorkspaces(plan)
        }.value

        let affectedIDEs = Set(plan.workspaces.map(\.environmentID))
        for ide in affectedIDEs {
            orphanedWorkspaces[ide]?.removeAll { !$0.url.lstatExists }
        }
        let rescanned = await Task.detached(priority: .userInitiated) {
            service.scan()
        }.value
        devEnvironmentGroups = rescanned
        await refreshStorage(forceTrashScan: true)
        if report.failedCount > 0 {
            devEnvironmentStage = .done(report)
        }
        isCleaningDevEnvironments = false
        if report.movedCount > 0 {
            soundService.playEmptyTrash()
        }
    }

    func initializePipPythonIfNeeded() {
        guard pipPythonPath.isEmpty else { return }
        pipPythonPath = devEnvService.detectPythonPath()
    }

    func setPipPythonPath(_ path: String) {
        pipSizeTask?.cancel()
        pipSizeTask = nil
        pipScanTask?.cancel()
        pipScanTask = nil
        isScanningPipPackages = false
        pipPythonPath = path
        pipPackages = []
        hasScannedPipPackages = false
        pipErrorMessage = nil
    }

    func scanPipPackages(measureSizes: Bool = false) async {
        initializePipPythonIfNeeded()
        guard !isScanningPipPackages, !isUninstallingPipPackages else { return }
        pipSizeTask?.cancel()
        pipSizeTask = nil
        isScanningPipPackages = true
        pipErrorMessage = nil

        let pythonPath = pipPythonPath
        let service = self.devEnvService
        let task = Task.detached(priority: .userInitiated) {
            service.listPipPackages(pythonPath: pythonPath)
        }
        pipScanTask = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, pipScanTask != nil else {
            return
        }
        pipScanTask = nil
        switch result {
        case .success(let packages):
            pipPackages = packages
            hasScannedPipPackages = true
        case .failure(let error):
            pipPackages = []
            hasScannedPipPackages = true
            pipErrorMessage = error.localizedDescription
        }
        isScanningPipPackages = false

        if measureSizes, !pipPackages.isEmpty {
            await loadPipPackageSizes()
        }
    }

    func loadPipPackageSizes() async {
        guard !pipPackages.isEmpty else { return }
        pipSizeTask?.cancel()
        let pythonPath = pipPythonPath
        let service = self.devEnvService
        let targets = pipPackages.filter { $0.sizeBytes == nil }.map(\.name)
        guard !targets.isEmpty else { return }

        let task = Task { [weak self] in
            for name in targets {
                if Task.isCancelled { return }
                let bytes = await Task.detached(priority: .utility) {
                    service.measurePipPackageSize(pythonPath: pythonPath, packageName: name)
                }.value
                if Task.isCancelled { return }
                await MainActor.run {
                    guard let self,
                          let index = self.pipPackages.firstIndex(where: { $0.name == name }) else {
                        return
                    }
                    self.pipPackages[index].sizeBytes = bytes
                }
            }
        }
        pipSizeTask = task
        await task.value
    }

    func togglePipPackage(_ packageID: String) {
        guard !isUninstallingPipPackages,
              let index = pipPackages.firstIndex(where: { $0.id == packageID }) else {
            return
        }
        pipPackages[index].isSelected.toggle()
    }

    func requestUninstallPipPackages(_ packages: [PipPackageInfo]) {
        guard !isDevEnvBusy, activeInProgressMessage == nil, !packages.isEmpty else { return }
        initializePipPythonIfNeeded()
        pipUninstallConfirmation = PipUninstallPlan(pythonPath: pipPythonPath, packages: packages)
    }

    func confirmUninstallPipPackages(_ plan: PipUninstallPlan) async {
        guard pipUninstallConfirmation?.id == plan.id,
              !isDevEnvBusy, activeInProgressMessage == nil else {
            return
        }
        pipUninstallConfirmation = nil
        isUninstallingPipPackages = true
        pipErrorMessage = nil

        let service = self.devEnvService
        let result = await Task.detached(priority: .userInitiated) {
            service.uninstallPipPackages(plan)
        }.value

        if result.succeeded {
            let removedIDs = Set(plan.packages.map(\.id))
            pipPackages.removeAll { removedIDs.contains($0.id) }
            let rescanned = await Task.detached(priority: .userInitiated) {
                service.scan()
            }.value
            devEnvironmentGroups = rescanned
            await refreshStorage(forceTrashScan: false)
            isUninstallingPipPackages = false
            soundService.playEmptyTrash()
        } else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            pipErrorMessage = detail.isEmpty ? result.stdout : detail
            isUninstallingPipPackages = false
        }
    }

    // MARK: - Homebrew

    func refreshHomebrew() async {
        guard !isHomebrewBusy else { return }
        isLoadingHomebrew = true
        let homebrewService = self.homebrewService
        let pruneAll = self.homebrewCleanupPruneAll
        let task = Task.detached(priority: .userInitiated) {
            await Self.loadHomebrewSnapshot(service: homebrewService, pruneAll: pruneAll)
        }
        homebrewLoadTask = task
        let snapshot = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, homebrewLoadTask != nil else {
            return
        }
        homebrewLoadTask = nil
        homebrewStatus = snapshot
        hasLoadedHomebrew = true
        syncHomebrewCatalogInstalledState(with: snapshot)
        isLoadingHomebrew = false
    }

    func loadHomebrewCatalog(force: Bool = false) async {
        guard !isLoadingHomebrewCatalog else { return }
        if !force, !homebrewCatalog.isEmpty { return }
        isLoadingHomebrewCatalog = true
        homebrewCatalogError = nil

        let homebrewService = self.homebrewService
        let installedFormulae = homebrewStatus?.installedFormulae ?? []
        let installedCasks = homebrewStatus?.installedCasks ?? []

        let task = Task.detached(priority: .userInitiated) {
            try await homebrewService.fetchCatalog(
                installedFormulae: installedFormulae,
                installedCasks: installedCasks
            )
        }
        homebrewCatalogTask = task

        do {
            let loaded = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard !Task.isCancelled, !task.isCancelled, homebrewCatalogTask != nil else {
                return
            }
            homebrewCatalogTask = nil
            homebrewCatalog = loaded
        } catch {
            guard !Task.isCancelled, !task.isCancelled, homebrewCatalogTask != nil else {
                return
            }
            homebrewCatalogTask = nil
            homebrewCatalogError = "Could not load Homebrew catalog (\(error.localizedDescription))."
        }
        isLoadingHomebrewCatalog = false
    }

    func runHomebrewUpdate() async {
        await performHomebrewOperation(title: "Updating Homebrew", command: "brew update") { service, onOutput in
            service.updateBrew(onOutput: onOutput)
        }
    }

    func runHomebrewUpgradeAll() async {
        await performHomebrewOperation(title: "Upgrading Outdated Packages", command: "brew upgrade") { service, onOutput in
            service.upgradeAll(onOutput: onOutput)
        }
    }

    func runHomebrewUpgrade(_ package: HomebrewOutdatedPackage) async {
        let cmd = package.kind == .cask ? "brew upgrade --cask \(package.name)" : "brew upgrade \(package.name)"
        await performHomebrewOperation(title: "Upgrading \(package.name)", command: cmd) { service, onOutput in
            service.upgradePackage(package, onOutput: onOutput)
        }
    }

    func runHomebrewDoctor() async {
        guard !isHomebrewBusy else { return }
        let sessionID = UUID()
        homebrewActiveOperation = "Running brew doctor…"
        homebrewCLISession = HomebrewCLISession(
            id: sessionID,
            title: "Running Homebrew Doctor",
            command: "brew doctor",
            output: "",
            isRunning: true,
            exitCode: nil,
            isRefreshingStatus: false
        )

        let homebrewService = self.homebrewService
        let onOutput: HomebrewService.OutputHandler = { [weak self] chunk in
            Task { @MainActor [weak self] in
                self?.appendHomebrewCLIOutput(chunk, sessionID: sessionID)
            }
        }

        let (report, result) = await Task.detached(priority: .userInitiated) {
            homebrewService.runDoctor(onOutput: onOutput)
        }.value

        homebrewDoctorReport = report
        homebrewLastResult = result
        if var session = homebrewCLISession, session.id == sessionID {
            if session.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !result.combinedOutput.isEmpty {
                session.output = result.combinedOutput
            }
            session.exitCode = result.exitCode
            session.isRunning = false
            session.isRefreshingStatus = false
            homebrewCLISession = session
        }
        homebrewActiveOperation = nil
    }

    func refreshHomebrewCleanupPreview() async {
        guard !isHomebrewBusy, let current = homebrewStatus, current.environment != nil else { return }
        isPreviewingHomebrewCleanup = true
        let homebrewService = self.homebrewService
        let pruneAll = self.homebrewCleanupPruneAll
        let task = Task.detached(priority: .userInitiated) {
            homebrewService.previewCleanup(pruneAll: pruneAll)
        }
        homebrewCleanupPreviewTask = task
        let preview = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled, homebrewCleanupPreviewTask != nil else {
            return
        }
        homebrewCleanupPreviewTask = nil
        homebrewStatus = HomebrewStatusSnapshot(
            environment: current.environment,
            installedFormulae: current.installedFormulae,
            installedCasks: current.installedCasks,
            outdated: current.outdated,
            taps: current.taps,
            cleanupPreview: preview
        )
        isPreviewingHomebrewCleanup = false
    }

    func requestHomebrewCleanup() {
        guard !isHomebrewBusy else { return }
        homebrewCleanupConfirmation = HomebrewCleanupConfirmation(
            pruneAll: homebrewCleanupPruneAll,
            preview: homebrewStatus?.cleanupPreview
        )
    }

    func confirmHomebrewCleanup(_ confirmation: HomebrewCleanupConfirmation) async {
        guard homebrewCleanupConfirmation?.id == confirmation.id, !isHomebrewBusy else { return }
        homebrewCleanupConfirmation = nil
        let cmd = confirmation.pruneAll ? "brew cleanup --prune=all" : "brew cleanup"
        await performHomebrewOperation(title: "Running Homebrew Cleanup", command: cmd, refreshDisk: true, playSoundOnSuccess: true) { service, onOutput in
            service.runCleanup(pruneAll: confirmation.pruneAll, onOutput: onOutput)
        }
    }

    func installHomebrewPackage(_ package: HomebrewCatalogPackage) async {
        let cmd = package.kind == .cask ? "brew install --cask \(package.name)" : "brew install \(package.name)"
        await performHomebrewOperation(title: "Installing \(package.displayName)", command: cmd) { service, onOutput in
            service.installPackage(name: package.name, kind: package.kind, onOutput: onOutput)
        }
    }

    func upgradeHomebrewCatalogPackage(_ package: HomebrewCatalogPackage) async {
        let cmd = package.kind == .cask ? "brew upgrade --cask \(package.name)" : "brew upgrade \(package.name)"
        await performHomebrewOperation(title: "Upgrading \(package.displayName)", command: cmd) { service, onOutput in
            service.upgradeCatalogPackage(name: package.name, kind: package.kind, onOutput: onOutput)
        }
    }

    func requestUninstallHomebrewPackage(_ package: HomebrewCatalogPackage) {
        guard !isHomebrewBusy, package.isInstalled else { return }
        homebrewUninstallConfirmation = package
    }

    func confirmUninstallHomebrewPackage(_ package: HomebrewCatalogPackage) async {
        guard homebrewUninstallConfirmation?.id == package.id, !isHomebrewBusy else { return }
        homebrewUninstallConfirmation = nil
        let cmd = package.kind == .cask ? "brew uninstall --cask \(package.name)" : "brew uninstall \(package.name)"
        await performHomebrewOperation(title: "Uninstalling \(package.displayName)", command: cmd, refreshDisk: true, playSoundOnSuccess: true) { service, onOutput in
            service.uninstallPackage(name: package.name, kind: package.kind, onOutput: onOutput)
        }
    }

    func addHomebrewTap(_ rawName: String) async -> String? {
        guard let tapName = validateHomebrewTapName(rawName) else {
            return "Enter a valid tap name as user/repo (e.g. homebrew/cask-fonts)."
        }
        guard !isHomebrewBusy else { return "Another Homebrew operation is currently running." }

        await performHomebrewOperation(title: "Adding Tap \(tapName)", command: "brew tap \(tapName)") { service, onOutput in
            service.addTap(tapName, onOutput: onOutput)
        }
        if let result = homebrewLastResult, !result.isSuccess {
            return result.combinedOutput.isEmpty ? "Failed to add tap \(tapName)." : result.combinedOutput
        }
        return nil
    }

    func requestUntapHomebrewTap(_ tap: HomebrewTap) {
        guard !isHomebrewBusy else { return }
        homebrewUntapConfirmation = tap
    }

    func confirmUntapHomebrewTap(_ tap: HomebrewTap) async {
        guard homebrewUntapConfirmation?.id == tap.id, !isHomebrewBusy else { return }
        homebrewUntapConfirmation = nil
        await performHomebrewOperation(title: "Removing Tap \(tap.name)", command: "brew untap \(tap.name)", refreshDisk: true) { service, onOutput in
            service.removeTap(tap.name, onOutput: onOutput)
        }
    }

    func dismissHomebrewCLISession() {
        guard homebrewCLISession?.isFinished == true else { return }
        homebrewCLISession = nil
    }

    func clearHomebrewLastResult() {
        homebrewLastResult = nil
    }

    private func appendHomebrewCLIOutput(_ chunk: String, sessionID: UUID) {
        guard !chunk.isEmpty, var session = homebrewCLISession, session.id == sessionID else { return }
        session.output.append(chunk)
        homebrewCLISession = session
    }

    private func performHomebrewOperation(
        title: String,
        command: String,
        refreshDisk: Bool = false,
        playSoundOnSuccess: Bool = false,
        operation: @escaping @Sendable (HomebrewService, @escaping HomebrewService.OutputHandler) -> HomebrewCommandResult
    ) async {
        guard !isHomebrewBusy else { return }
        let sessionID = UUID()
        homebrewActiveOperation = title
        homebrewCLISession = HomebrewCLISession(
            id: sessionID,
            title: title,
            command: command,
            output: "",
            isRunning: true,
            exitCode: nil,
            isRefreshingStatus: false
        )

        let homebrewService = self.homebrewService
        let pruneAll = self.homebrewCleanupPruneAll
        let onOutput: HomebrewService.OutputHandler = { [weak self] chunk in
            Task { @MainActor [weak self] in
                self?.appendHomebrewCLIOutput(chunk, sessionID: sessionID)
            }
        }

        let result = await Task.detached(priority: .userInitiated) {
            operation(homebrewService, onOutput)
        }.value

        if var session = homebrewCLISession, session.id == sessionID {
            if session.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !result.combinedOutput.isEmpty {
                session.output = result.combinedOutput
            }
            session.exitCode = result.exitCode
            session.isRunning = false
            session.isRefreshingStatus = true
            homebrewCLISession = session
        }

        let snapshot = await Task.detached(priority: .userInitiated) {
            await Self.loadHomebrewSnapshot(service: homebrewService, pruneAll: pruneAll)
        }.value

        homebrewLastResult = result
        homebrewStatus = snapshot
        hasLoadedHomebrew = true
        syncHomebrewCatalogInstalledState(with: snapshot)
        if refreshDisk {
            await refreshStorage(forceTrashScan: false)
        }
        if var session = homebrewCLISession, session.id == sessionID {
            session.isRefreshingStatus = false
            homebrewCLISession = session
        }
        homebrewActiveOperation = nil
        if playSoundOnSuccess && result.isSuccess {
            soundService.playEmptyTrash()
        }
    }

    private nonisolated static func loadHomebrewSnapshot(
        service: HomebrewService,
        pruneAll: Bool
    ) async -> HomebrewStatusSnapshot {
        let loaded = service.loadStatus(shouldCancel: { Task.isCancelled })
        guard let env = loaded.environment, !Task.isCancelled else {
            return loaded
        }

        async let latestVersion = service.fetchLatestVersion()
        let preview = (pruneAll && !Task.isCancelled) ? service.previewCleanup(pruneAll: true) : loaded.cleanupPreview
        let updatedEnv = HomebrewEnvironment(
            executablePath: env.executablePath,
            version: env.version,
            prefix: env.prefix,
            latestVersion: await latestVersion
        )
        return HomebrewStatusSnapshot(
            environment: updatedEnv,
            installedFormulae: loaded.installedFormulae,
            installedCasks: loaded.installedCasks,
            outdated: loaded.outdated,
            taps: loaded.taps,
            cleanupPreview: preview
        )
    }

    private func syncHomebrewCatalogInstalledState(with snapshot: HomebrewStatusSnapshot) {
        guard !homebrewCatalog.isEmpty else { return }
        for index in homebrewCatalog.indices {
            let pkg = homebrewCatalog[index]
            switch pkg.kind {
            case .formula:
                homebrewCatalog[index].isInstalled = snapshot.installedFormulae.contains(pkg.name)
            case .cask:
                homebrewCatalog[index].isInstalled = snapshot.installedCasks.contains(pkg.name)
            }
        }
    }

    private static let genericRuntimeExecutables: Set<String> = [
        "electron", "python", "python3", "node", "java", "ruby", "bash", "zsh", "sh", "perl", "php"
    ]

    private func currentRunningIdentifiers() -> Set<String> {
        Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .flatMap { app -> [String] in
                    let bundleName = app.bundleURL?.deletingPathExtension().lastPathComponent
                    let rawExecutable = app.executableURL?.lastPathComponent
                    let executableName = rawExecutable.flatMap { name in
                        Self.genericRuntimeExecutables.contains(name.lowercased()) ? nil : name
                    }
                    return [app.bundleIdentifier, app.localizedName, bundleName, executableName]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                        .filter { !$0.isEmpty }
                }
        )
    }

    func monitorStorage() async {
        while !Task.isCancelled {
            await refreshStorage(forceTrashScan: lastTrashSignature == nil)
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    func refreshStorage(forceTrashScan: Bool = false) async {
        let storageService = self.storageService
        let snapshot = await Task.detached(priority: .utility) {
            (storageService.diskSpace(), storageService.trashSignature())
        }.value

        diskSpace = snapshot.0
        let signature = snapshot.1

        if (forceTrashScan || signature != lastTrashSignature), !isMeasuringTrash, !isEmptyingTrash {
            lastTrashSignature = signature
            isMeasuringTrash = true
            let measuredStatus = await Task.detached(priority: .utility) {
                storageService.trashStatus()
            }.value
            trashStatus = measuredStatus
            isMeasuringTrash = false

            if !measuredStatus.hasItems {
                confirmResetTask?.cancel()
                confirmResetTask = nil
                isConfirmingEmptyTrash = false
            }
        }
    }

    func handleEmptyTrashTap() {
        guard !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isRemovingLargeOldFiles, !isSlimmingApps, !isCleaningDevEnvironments, trashStatus.hasItems else { return }

        if isConfirmingEmptyTrash {
            confirmResetTask?.cancel()
            confirmResetTask = nil
            isConfirmingEmptyTrash = false
            Task { await emptyTrash() }
        } else {
            isConfirmingEmptyTrash = true
            confirmResetTask?.cancel()
            confirmResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.isConfirmingEmptyTrash = false
                self?.confirmResetTask = nil
            }
        }
    }

    private func emptyTrash() async {
        guard !isEmptyingTrash, !isRemoving, !isCleaningJunk, !isRemovingOrphans, !isRemovingLargeOldFiles, !isSlimmingApps, !isCleaningDevEnvironments, !isRemovingLaunchServices else { return }
        isEmptyingTrash = true
        emptyNoteResetTask?.cancel()
        emptyNoteResetTask = nil
        trashEmptyNote = nil

        let storageService = self.storageService
        let result = await Task.detached(priority: .userInitiated) {
            storageService.emptyTrash()
        }.value

        isEmptyingTrash = false
        if result.removedCount > 0 {
            soundService.playEmptyTrash()
        }

        await refreshStorage(forceTrashScan: true)

        if result.failedCount > 0 {
            let noun = result.failedCount == 1 ? "1 item" : "\(result.failedCount) items"
            let pronoun = result.failedCount == 1 ? "It" : "They"
            trashEmptyNote = "\(noun) couldn't be deleted. \(pronoun) may be in use; try again after quitting apps."
            emptyNoteResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                self?.trashEmptyNote = nil
                self?.emptyNoteResetTask = nil
            }
        }
    }

    private func remove(_ plan: RemovalPlan) async {
        guard !isBusy, !isEmptyingTrash, !isCleaningJunk, !isRemovingOrphans, !isRemovingLargeOldFiles, !isSlimmingApps, report == nil, !plan.items.isEmpty else { return }
        confirmation = nil
        isRemoving = true
        let uninstaller = ApplicationUninstaller(inventory: inventory)
        let result = await Task.detached(priority: .userInitiated) {
            await uninstaller.remove(plan)
        }.value
        await loadInventory()
        await refreshStorage(forceTrashScan: true)
        isRemoving = false
        report = result
        if result.movedApps > 0 || result.movedRelatedFiles > 0 {
            soundService.playEmptyTrash()
        }
    }

    @discardableResult
    private func loadInventory() async -> Bool {
        let inventory = self.inventory
        let running = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap { $0.bundleIdentifier?.lowercased() }
        )
        let task = Task.detached(priority: .userInitiated) {
            inventory.scan(runningBundleIDs: running)
        }
        appScanTask = task
        let scanned = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, !task.isCancelled else {
            appScanTask = nil
            return false
        }
        appScanTask = nil
        apps = scanned
        selections.removeAll()
        if focusedApp == nil {
            focusedAppID = nil
        }
        return true
    }

    // MARK: - In-App Self-Update

    var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    var availableSelfUpdate: SelfUpdateRelease? {
        switch selfUpdateState {
        case .available(let release),
             .downloading(let release, _),
             .verifying(let release),
             .installing(let release):
            return release
        case .failed(_, let release):
            return release
        case .idle, .checking, .upToDate:
            return nil
        }
    }

    func checkForSelfUpdate(userInitiated: Bool) async {
        if !userInitiated {
            #if MACZESTKIT_DEV
            return
            #else
            guard !hasCheckedSelfUpdateOnLaunch else { return }
            hasCheckedSelfUpdateOnLaunch = true
            #endif
        } else {
            showsSelfUpdateSheet = true
        }

        guard !selfUpdateState.isActive else { return }
        selfUpdateState = .checking

        let service = selfUpdateService
        let version = currentAppVersion
        let result = await Task.detached(priority: .utility) {
            await service.checkForUpdates(currentVersion: version)
        }.value

        switch result {
        case .updateAvailable(let release):
            selfUpdateState = .available(release)
        case .upToDate(let currentVer, let latestVer):
            selfUpdateState = userInitiated ? .upToDate(currentVersion: currentVer, latestVersion: latestVer) : .idle
        case .failed(let message):
            selfUpdateState = userInitiated ? .failed(message: message, release: nil) : .idle
        }
    }

    func installSelfUpdate(_ release: SelfUpdateRelease) async {
        guard !selfUpdateState.isActive else { return }
        #if MACZESTKIT_DEV
        selfUpdateState = .failed(message: SelfUpdateError.cannotUpdateDevBuild.localizedDescription, release: release)
        #else
        selfUpdateState = .downloading(release, progress: nil)
        let service = selfUpdateService
        let onProgress: @Sendable (Double?) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self, case .downloading(let active, _) = self.selfUpdateState, active == release else { return }
                self.selfUpdateState = .downloading(release, progress: progress)
            }
        }
        let onVerifying: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, case .downloading(let active, _) = self.selfUpdateState, active == release else { return }
                self.selfUpdateState = .verifying(release)
            }
        }
        do {
            let stagedURL = try await Task.detached(priority: .userInitiated) {
                try await service.downloadAndStageUpdate(
                    release,
                    onProgress: onProgress,
                    onVerifying: onVerifying
                )
            }.value

            selfUpdateState = .installing(release)
            try service.scheduleInstall(
                stagedApp: stagedURL,
                targetApp: Bundle.main.bundleURL,
                currentPID: ProcessInfo.processInfo.processIdentifier
            )
            terminateForSelfUpdate()
        } catch {
            selfUpdateState = .failed(message: error.localizedDescription, release: release)
        }
        #endif
    }

    private func terminateForSelfUpdate() {
        showsSelfUpdateSheet = false
        for window in NSApp.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
                sheet.orderOut(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Darwin.exit(0)
        }
    }
}
