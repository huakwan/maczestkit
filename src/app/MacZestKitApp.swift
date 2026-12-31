import AppKit
import SwiftUI

#if !MACZESTKIT_RELOAD_LIBRARY
private typealias LocalState<Value> = SwiftUI.State<Value>
private let menuBarIconPreference = "showsMenuBarIcon"

private final class MacZestKitAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var statusItemVisibility: NSKeyValueObservation?
    private var openWindow: (() -> Void)?
    var hasCheckedFullDiskAccessThisLaunch = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard statusItem?.isVisible == true else { return true }
        sender.setActivationPolicy(.accessory)
        return false
    }

    func updateStatusItem(isVisible: Bool, icon: NSImage?, openWindow: @escaping () -> Void) {
        guard isVisible else {
            if let statusItem {
                statusItemVisibility = nil
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            self.openWindow = nil
            restoreDockIcon()
            return
        }

        self.openWindow = openWindow
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            return
        }
        button.image = icon
        button.title = icon == nil ? "Z" : ""
        button.toolTip = "MacZestKit"
        button.setAccessibilityLabel("MacZestKit")
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.behavior = .removalAllowed
        statusItem = item
        statusItemVisibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            Task { @MainActor [weak self] in
                guard self?.statusItem?.isVisible == false else { return }
                UserDefaults.standard.set(false, forKey: menuBarIconPreference)
                self?.restoreDockIcon()
            }
        }
    }

    @discardableResult
    func restoreDockIcon() -> Bool {
        NSApp.activationPolicy() == .accessory && NSApp.setActivationPolicy(.regular)
    }

    @objc private func handleStatusClick(_ button: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp ||
            (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open MacZestKit", action: #selector(openMainWindow), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit MacZestKit", action: #selector(quit), keyEquivalent: "").target = self
            let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            button.highlight(true)
            defer { button.highlight(false) }
            menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: bottom), in: button)
        } else {
            openMainWindow()
        }
    }

    @objc private func openMainWindow() {
        restoreDockIcon()
        openWindow?()

        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            NSApp.activate()
            return
        }

        // A status-item click can leave another app active. Ask macOS to foreground this instance.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        Task { @MainActor in
            do {
                _ = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
            } catch {
                NSApp.activate()
            }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

@main
struct MacZestKitApp: App {
    private static let mainWindowID = "main"
    private static let initialWindowFrameSize = CGSize(width: 1150, height: 736)
    private static let menuBarIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MacZestKitMenuBar", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(MacZestKitAppDelegate.self) private var appDelegate
    @AppStorage(menuBarIconPreference) private var showsMenuBarIcon = true
    @LocalState private var showsFullDiskAccess = false
    @LocalState private var offersFullDiskAccessReset = false
    @LocalState private var fullDiskAccessResetError: String?
    @LocalState private var isResettingFullDiskAccess = false
    @LocalState private var minimumContentSize = CGSize.zero
    private let isAdHocSigned = FullDiskAccessService.isCurrentProcessAdHocSigned()

    #if MACZESTKIT_DEV
    @StateObject private var hotReload = HotReloadController()
    #else
    @StateObject private var state = AppState()
    #endif

    var body: some Scene {
        Window("MacZestKit", id: Self.mainWindowID) {
            content
                .frame(minWidth: minimumContentSize.width, minHeight: minimumContentSize.height)
                .background {
                    InitialWindowSize(size: Self.initialWindowFrameSize) { minimumContentSize = $0 }
                }
                .preferredColorScheme(.dark)
                .onAppear {
                    if appDelegate.restoreDockIcon() {
                        NSApp.activate()
                    }
                    if !appDelegate.hasCheckedFullDiskAccessThisLaunch {
                        appDelegate.hasCheckedFullDiskAccessThisLaunch = true
                        let status = FullDiskAccessService.current.status()
                        FullDiskAccessService.recordPermissionStatus(status)
                        if status == .denied {
                            offersFullDiskAccessReset = FullDiskAccessService.shouldOfferPermissionReset(
                                isAdHocSigned: isAdHocSigned,
                                previouslyGranted: FullDiskAccessService.hasPreviouslyGrantedPermission()
                            )
                            showsFullDiskAccess = true
                        }
                    }
                }
                .alert("Full Disk Access Required", isPresented: $showsFullDiskAccess) {
                    if offersFullDiskAccessReset {
                        Button("Reset Permission & Open Settings") {
                            resetFullDiskAccessAndOpenSettings()
                        }
                        Button("Open Settings Only") {
                            openFullDiskAccess()
                        }
                    } else {
                        Button("Open Full Disk Access") {
                            openFullDiskAccess()
                        }
                    }
                    Button("Not Now", role: .cancel) {}
                } message: {
                    Text(FullDiskAccessService.startupWarningMessage(offersReset: offersFullDiskAccessReset))
                }
                .alert(
                    "Could Not Reset Permission",
                    isPresented: Binding(
                        get: { fullDiskAccessResetError != nil },
                        set: { if !$0 { fullDiskAccessResetError = nil } }
                    )
                ) {
                    Button("Open Full Disk Access") {
                        openFullDiskAccess()
                    }
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(fullDiskAccessResetError ?? "")
                }
        }
        .defaultSize(Self.initialWindowFrameSize)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Check for Updates…") {
                    NotificationCenter.default.post(name: .macZestKitCheckForUpdates, object: nil)
                }
                Button("Full Disk Access…", action: openFullDiskAccess)
                Button("Reset Full Disk Access…", action: resetFullDiskAccessAndOpenSettings)
                    .disabled(isResettingFullDiskAccess)
                Toggle("Show Menu Bar Icon", isOn: $showsMenuBarIcon)
            }
        }

        .onChange(of: showsMenuBarIcon, initial: true) { [openWindow] _, isVisible in
            appDelegate.updateStatusItem(isVisible: isVisible, icon: Self.menuBarIcon) {
                openWindow(id: Self.mainWindowID)
            }
        }
    }

    private func openFullDiskAccess() {
        if NSWorkspace.shared.open(FullDiskAccessService.settingsURL) { return }
        if NSWorkspace.shared.open(FullDiskAccessService.legacySettingsURL) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    private func resetFullDiskAccessAndOpenSettings() {
        guard !isResettingFullDiskAccess else { return }
        isResettingFullDiskAccess = true
        Task.detached(priority: .userInitiated) {
            let result = FullDiskAccessService.current.resetPermission()
            await MainActor.run {
                isResettingFullDiskAccess = false
                switch result {
                case .succeeded:
                    FullDiskAccessService.clearPreviouslyGrantedPermission()
                    offersFullDiskAccessReset = false
                    openFullDiskAccess()
                case .cancelled:
                    break
                case .failed(let message):
                    fullDiskAccessResetError = message
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        #if MACZESTKIT_DEV
        hotReload.content
            .id(hotReload.generation)
            .overlay(alignment: .bottomTrailing) {
                if let status = hotReload.status {
                    Text(status)
                        .font(.caption)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .help(status)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { hotReload.startWatching() }
        #else
        MainSplitView(state: state)
        #endif
    }
}

private struct InitialWindowSize: NSViewRepresentable {
    let size: CGSize
    let setMinimumContentSize: (CGSize) -> Void

    func makeNSView(context: Context) -> WindowSizingView {
        WindowSizingView(size: size, setMinimumContentSize: setMinimumContentSize)
    }

    func updateNSView(_ nsView: WindowSizingView, context: Context) {}

    final class WindowSizingView: NSView {
        private struct ActiveDrag {
            let startMouse: CGPoint
            let startOrigin: CGPoint
        }

        private let size: CGSize
        private let setMinimumContentSize: (CGSize) -> Void
        private weak var configuredWindow: NSWindow?
        private var activeDrag: ActiveDrag?
        private var eventMonitor: Any?
        private var resignObserver: NSObjectProtocol?
        private var windowObservers: [NSObjectProtocol] = []
        private var needsCentering = true

        init(size: CGSize, setMinimumContentSize: @escaping (CGSize) -> Void) {
            self.size = size
            self.setMinimumContentSize = setMinimumContentSize
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
            }
            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== configuredWindow else { return }
            configuredWindow = window
            needsCentering = true
            installDragMonitorIfNeeded()
            installWindowObservers(for: window)

            // Apply the starting size after SwiftUI sets up the window's frame autosave.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.setFrameAutosaveName("")

                let frame = window.frame
                self.setMinimumContentSize(CGSize(
                    width: self.size.width - (frame.width - self.bounds.width),
                    height: self.size.height - (frame.height - self.bounds.height)
                ))
                window.minSize = self.size
                self.centerWindow(window, size: self.size)
                self.needsCentering = false
            }
        }

        private func installWindowObservers(for window: NSWindow) {
            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            let center = NotificationCenter.default
            windowObservers = [
                center.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.needsCentering = true
                },
                center.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self, weak window] _ in
                    guard let window else { return }
                    self?.centerWindowIfNeeded(window)
                },
                center.addObserver(
                    forName: NSWindow.didBecomeMainNotification,
                    object: window,
                    queue: .main
                ) { [weak self, weak window] _ in
                    guard let window else { return }
                    self?.centerWindowIfNeeded(window)
                }
            ]
        }

        private func centerWindowIfNeeded(_ window: NSWindow) {
            guard needsCentering else { return }
            needsCentering = false
            centerWindow(window)
        }

        private func centerWindow(_ window: NSWindow, size: CGSize? = nil) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let targetSize = size ?? window.frame.size
            let screens = NSScreen.screens
            let fallbackVisibleFrame = (NSScreen.main ?? window.screen)?.visibleFrame
            if let origin = WindowDragGeometry.centeredOrigin(
                windowSize: targetSize,
                mouseLocation: NSEvent.mouseLocation,
                screenFrames: screens.map(\.frame),
                visibleFrames: screens.map(\.visibleFrame),
                fallbackVisibleFrame: fallbackVisibleFrame
            ) {
                window.setFrame(CGRect(origin: origin, size: targetSize), display: true)
            } else {
                if size != nil {
                    var frame = window.frame
                    frame.origin.y += frame.height - targetSize.height
                    frame.size = targetSize
                    window.setFrame(frame, display: true)
                }
                window.center()
            }
        }

        private func installDragMonitorIfNeeded() {
            if eventMonitor == nil {
                eventMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
                ) { [weak self] event in
                    self?.handleMouseEvent(event) ?? event
                }
            }
            if resignObserver == nil {
                resignObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.activeDrag = nil
                }
            }
        }

        private func handleMouseEvent(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .leftMouseDown:
                guard let window,
                      event.window === window,
                      window.attachedSheet == nil,
                      !window.styleMask.contains(.fullScreen),
                      event.clickCount == 1,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
                    return event
                }

                let excludedRects: [CGRect] = [
                    NSWindow.ButtonType.closeButton,
                    .miniaturizeButton,
                    .zoomButton
                ].compactMap { type in
                    guard let button = window.standardWindowButton(type), !button.isHidden else { return nil }
                    return button.convert(button.bounds, to: nil).insetBy(dx: -2, dy: -2)
                }

                guard WindowDragGeometry.shouldStartDrag(
                    locationInWindow: event.locationInWindow,
                    windowSize: window.frame.size,
                    excludedRects: excludedRects
                ) else {
                    return event
                }

                if let hit = window.contentView?.hitTest(event.locationInWindow),
                   hit is NSControl || hit is NSTextView {
                    return event
                }

                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                if !window.isKeyWindow {
                    window.makeKeyAndOrderFront(nil)
                }

                activeDrag = ActiveDrag(
                    startMouse: NSEvent.mouseLocation,
                    startOrigin: window.frame.origin
                )
                return nil

            case .leftMouseDragged:
                guard let drag = activeDrag, let window else { return event }
                let nextOrigin = WindowDragGeometry.draggedOrigin(
                    startOrigin: drag.startOrigin,
                    startMouse: drag.startMouse,
                    currentMouse: NSEvent.mouseLocation
                )
                window.setFrameOrigin(nextOrigin)
                return nil

            case .leftMouseUp:
                guard let drag = activeDrag, let window else { return event }
                activeDrag = nil
                let currentMouse = NSEvent.mouseLocation
                let rawOrigin = WindowDragGeometry.draggedOrigin(
                    startOrigin: drag.startOrigin,
                    startMouse: drag.startMouse,
                    currentMouse: currentMouse
                )
                let finalOrigin = WindowDragGeometry.clampedReleaseOrigin(
                    origin: rawOrigin,
                    windowSize: window.frame.size,
                    mouseLocation: currentMouse,
                    screenFrames: NSScreen.screens.map(\.frame),
                    visibleFrames: NSScreen.screens.map(\.visibleFrame)
                )
                window.setFrameOrigin(finalOrigin)
                return nil

            default:
                return event
            }
        }
    }
}
#endif
