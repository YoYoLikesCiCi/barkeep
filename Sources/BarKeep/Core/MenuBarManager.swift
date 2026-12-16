import Foundation
import AppKit
import Combine
import CoreGraphics

@MainActor
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var isFloatingBarOpen: Bool = false

    private var toggleItem: NSStatusItem!
    private var pendingSingleClickWork: DispatchWorkItem?
    private var lastLeftClickUptime: TimeInterval = 0
    private var lastScrollTime: Date = .distantPast
    private var lastHoverShowTime: Date = .distantPast

    /// Per-display cached horizontal center of the BarKeep status item so secondary/external displays
    /// (where MenuBarAgent hosts a portal replica while NSStatusBarButton.window stays on the primary screen)
    /// always anchor accurately on the active monitor.
    private var knownToggleCenterXByDisplay: [CGDirectDisplayID: CGFloat] = [:]
    private var lastStatusClickAnchor: NSPoint?

    private var localScrollMonitor: Any?
    private var globalScrollMonitor: Any?
    private var globalHoverMonitor: Any?
    private var globalClickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    var onRequestToggleFloatingBar: ((NSPoint?) -> Void)?
    var onRequestShowFloatingBar: ((NSPoint?) -> Void)?
    var onRequestHideFloatingBar: (() -> Void)?
    var onRequestOpenSearch: (() -> Void)?
    var onRequestOpenSettings: ((Int) -> Void)?

    private override init() {
        super.init()
    }

    func setup() {
        UserDefaults.standard.register(defaults: [
            "NSStatusItem Preferred Position BarKeep_MainToggle": 165.0
        ])
        seedInitialRightSidePositionIfUnset()

        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggleItem.autosaveName = "BarKeep_MainToggle"

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "单击：在当前屏幕弹出多行面板 · 双击：打开配置页 · 按住 ⌘ 拖动：调整排序 · 右键：菜单"
        }

        updateToggleVisuals()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MenuBarLayoutStore.shared.initializeNativeVisibilityOnLaunch()
        }

        setupObservers()
        setupEventMonitors()
    }

    func notifyFloatingBarStateChanged(isOpen: Bool) {
        isFloatingBarOpen = isOpen
        updateToggleVisuals()
    }

    var currentMenuBarScreen: NSScreen? {
        ScreenBarGeometry.screen(containing: NSEvent.mouseLocation)
    }

    /// Resolves the floating panel anchor point on the specified screen (or the screen where the user's cursor currently resides),
    /// ensuring external monitors never bounce back to the built-in display!
    func anchorPoint(on targetScreen: NSScreen? = nil) -> NSPoint {
        let geom = targetScreen.map { ScreenBarGeometry(screen: $0) }
            ?? ScreenBarGeometry.geometry(containing: NSEvent.mouseLocation)
        let centerX = estimatedToggleCenterX(for: geom)
        return NSPoint(x: centerX, y: geom.floatingBarTopAnchorY)
    }

    /// Backwards-compatible active-screen anchor property (resolves on current cursor screen rather than primary screen only)
    var primaryPillAnchorPoint: NSPoint? {
        anchorPoint(on: nil)
    }

    func estimatedToggleCenterX(for geom: ScreenBarGeometry) -> CGFloat {
        // 1. If NSStatusBarButton's backing window lives on THIS exact display, use its exact midX
        if let win = toggleItem?.button?.window, win.frame.width > 0 {
            let winCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
            let winGeom = ScreenBarGeometry.geometry(containing: winCenter)
            if winGeom.displayID == geom.displayID {
                knownToggleCenterXByDisplay[geom.displayID] = win.frame.midX
                return win.frame.midX
            }

            // 2. If user already clicked BarKeep on this external display, use the exact recorded X if still within bounds
            if let cachedX = knownToggleCenterXByDisplay[geom.displayID],
               cachedX >= geom.screen.frame.minX + 24,
               cachedX <= geom.screen.frame.maxX - 24 {
                return cachedX
            }

            // 3. Mirror the trailing offset from the right edge of the primary status bar screen!
            // macOS lays out trailing status items right-to-left from screen.frame.maxX identically on every monitor.
            let distFromRight = winGeom.screen.frame.maxX - win.frame.midX
            if distFromRight >= 20 && distFromRight <= winGeom.screen.frame.width - 40 {
                let mirroredX = geom.screen.frame.maxX - distFromRight
                return geom.clampXOutsideNotch(mirroredX, width: 28)
            }
        }

        if let cachedX = knownToggleCenterXByDisplay[geom.displayID],
           cachedX >= geom.screen.frame.minX + 24,
           cachedX <= geom.screen.frame.maxX - 24 {
            return cachedX
        }

        return geom.clampXOutsideNotch(geom.screen.frame.maxX - 180, width: 28)
    }

    private func resolveClickAnchor(from sender: NSStatusBarButton?, clickMouse: NSPoint) -> NSPoint {
        let clickedGeom = ScreenBarGeometry.geometry(containing: clickMouse)
        var resolvedX = clickMouse.x

        // Only snap to sender.window.midX when sender.window actually resides on the SAME display as the click!
        // On external displays, MenuBarAgent forwards clicks from a remote scene replica while sender.window stays on Display 0.
        if let win = sender?.window, win.frame.width > 0 {
            let winCenter = NSPoint(x: win.frame.midX, y: win.frame.midY)
            let winGeom = ScreenBarGeometry.geometry(containing: winCenter)
            if winGeom.displayID == clickedGeom.displayID,
               abs(win.frame.midX - clickMouse.x) <= max(48, win.frame.width * 1.6) {
                resolvedX = win.frame.midX
            }
        }

        knownToggleCenterXByDisplay[clickedGeom.displayID] = resolvedX
        let anchor = NSPoint(x: resolvedX, y: clickedGeom.floatingBarTopAnchorY)
        lastStatusClickAnchor = anchor
        return anchor
    }

    func clearCachedDisplayPositions() {
        knownToggleCenterXByDisplay.removeAll()
    }

    func repositionAllPills() {
        // Real NSStatusItem is automatically reflowed across all displays by macOS MenuBarAgent!
    }

    private func seedInitialRightSidePositionIfUnset() {
        let domain = "com.apple.MenuBarAgent" as CFString
        let key = "TrailingItemPreferredPositions" as CFString
        CFPreferencesAppSynchronize(domain)
        guard var dict = CFPreferencesCopyAppValue(key, domain) as? [String: Any] else { return }
        let statusKey = "status:io.github.yoyolikescici.barkeep::BarKeep_MainToggle"
        if dict[statusKey] == nil {
            dict[statusKey] = 165.0
            dict["status:io.github.yoyolikescici.barkeep::Item-0"] = 165.0
            CFPreferencesSetAppValue(key, dict as NSDictionary, domain)
            _ = CFPreferencesAppSynchronize(domain)
        }
    }

    func updateToggleVisuals() {
        guard let button = toggleItem?.button else { return }
        let preset = AppSettings.shared.iconPreset
        let symbolName = isFloatingBarOpen ? preset.activeSymbol : preset.rawValue
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "BarKeep")?.withSymbolConfiguration(config) {
            img.isTemplate = true
            button.image = img
            button.title = ""
        } else {
            button.image = nil
            button.title = "•••"
        }
    }

    // MARK: - Native Status Item Click, Double-Click & Right-Click (Multi-Display Aware!)

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let rawMouse = NSEvent.mouseLocation
        let clickAnchor = resolveClickAnchor(from: sender, clickMouse: rawMouse)

        guard let event = NSApp.currentEvent else {
            onRequestToggleFloatingBar?(clickAnchor)
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            pendingSingleClickWork?.cancel()
            pendingSingleClickWork = nil
            presentContextMenu()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if event.clickCount >= 2 || (now - lastLeftClickUptime) < 0.30 {
            pendingSingleClickWork?.cancel()
            pendingSingleClickWork = nil
            lastLeftClickUptime = 0
            onRequestHideFloatingBar?()
            onRequestOpenSettings?(0)
            return
        }

        lastLeftClickUptime = now
        pendingSingleClickWork?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.pendingSingleClickWork = nil
            self?.onRequestToggleFloatingBar?(clickAnchor)
        }
        pendingSingleClickWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
    }

    // MARK: - Context Menu

    func presentContextMenu() {
        let menu = NSMenu()

        let barTitle = isFloatingBarOpen ? "收起下方浮动面板" : "在当前屏幕弹出多行浮动面板"
        let toggleBarItem = NSMenuItem(title: barTitle, action: #selector(menuToggleFloatingBar), keyEquivalent: "b")
        toggleBarItem.keyEquivalentModifierMask = [.control, .option]
        toggleBarItem.target = self
        menu.addItem(toggleBarItem)

        let customizeItem = NSMenuItem(title: "实时定制浮动面板布局与行列...", action: #selector(menuCustomizeFloatingBar), keyEquivalent: "")
        customizeItem.target = self
        menu.addItem(customizeItem)

        let curateItem = NSMenuItem(title: "管理顶部常驻 / 浮动面板图标...", action: #selector(menuOpenIconAllocator), keyEquivalent: "")
        curateItem.target = self
        menu.addItem(curateItem)

        let searchItem = NSMenuItem(title: "快速搜索状态栏图标...", action: #selector(menuOpenSearch), keyEquivalent: "f")
        searchItem.keyEquivalentModifierMask = [.control, .option]
        searchItem.target = self
        menu.addItem(searchItem)

        menu.addItem(.separator())

        let restoreAllItem = NSMenuItem(title: "将全部隐藏图标恢复到顶部状态栏", action: #selector(menuRestoreAll), keyEquivalent: "")
        restoreAllItem.target = self
        menu.addItem(restoreAllItem)

        let prefsItem = NSMenuItem(title: "打开配置页面（双击图标亦可）...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let aboutItem = NSMenuItem(title: "关于 BarKeep (v\(AppBuildInfo.version))...", action: #selector(menuOpenAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 BarKeep", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func menuToggleFloatingBar() {
        onRequestToggleFloatingBar?(lastStatusClickAnchor ?? anchorPoint())
    }

    @objc private func menuCustomizeFloatingBar() {
        FloatingBarController.shared.showWithCustomizer(at: lastStatusClickAnchor ?? anchorPoint())
    }

    @objc private func menuOpenIconAllocator() {
        onRequestOpenSettings?(1)
    }

    @objc private func menuOpenSearch() {
        onRequestOpenSearch?()
    }

    @objc private func menuRestoreAll() {
        MenuBarLayoutStore.shared.restoreAllManagedItemsToNativeBar {
            StatusItemScanner.shared.scanRunningMenuApps()
        }
    }

    @objc private func menuOpenSettings() {
        onRequestOpenSettings?(0)
    }

    @objc private func menuOpenAbout() {
        onRequestOpenSettings?(4)
    }

    @objc private func menuQuit() {
        MenuBarLayoutStore.shared.invalidateAssertionOnTerminate()
        NSApp.terminate(nil)
    }

    // MARK: - Observers & Multi-Monitor Gestures

    private func setupObservers() {
        AppSettings.shared.$iconPreset
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleVisuals()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.clearCachedDisplayPositions()
            }
            .store(in: &cancellables)
    }

    private func isMouseOverToggleZone(_ mouse: NSPoint) -> (Bool, NSPoint) {
        let geom = ScreenBarGeometry.geometry(containing: mouse)
        guard geom.isPointInMenuBarZone(mouse) else {
            return (false, mouse)
        }
        let centerX = estimatedToggleCenterX(for: geom)
        let hoverRect = NSRect(
            x: centerX - 18,
            y: geom.menuBarMinY - 4,
            width: 36,
            height: geom.menuBarHeight + 8
        )
        let anchor = NSPoint(x: centerX, y: geom.floatingBarTopAnchorY)
        return (hoverRect.contains(mouse), anchor)
    }

    private func handleScrollEventIfOverToggle(_ event: NSEvent) {
        guard AppSettings.shared.scrollToToggle else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        guard abs(delta) > 2.5, Date().timeIntervalSince(lastScrollTime) > 0.35 else { return }

        let mouse = NSEvent.mouseLocation
        let toggleWin = toggleItem?.button?.window
        let isDirectToggleWindow = (toggleWin != nil && event.window === toggleWin)
        let (inZone, zoneAnchor) = isMouseOverToggleZone(mouse)

        if isDirectToggleWindow || inZone {
            lastScrollTime = Date()
            let geom = ScreenBarGeometry.geometry(containing: mouse)
            let anchor = inZone ? zoneAnchor : NSPoint(x: mouse.x, y: geom.floatingBarTopAnchorY)
            onRequestToggleFloatingBar?(anchor)
        }
    }

    private func setupEventMonitors() {
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            self?.handleScrollEventIfOverToggle(event)
            return event
        }

        // Global scroll monitor ensures two-finger scroll over BarKeep on external monitors (hosted by MenuBarAgent portal) works too!
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            Task { @MainActor in
                self?.handleScrollEventIfOverToggle(event)
            }
        }

        globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self,
                      AppSettings.shared.expandOnHover,
                      !self.isFloatingBarOpen,
                      Date().timeIntervalSince(self.lastHoverShowTime) > 0.85 else { return }

                let mouse = NSEvent.mouseLocation
                let (inZone, anchor) = self.isMouseOverToggleZone(mouse)
                if inZone {
                    self.lastHoverShowTime = Date()
                    self.onRequestShowFloatingBar?(anchor)
                }
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { _ in
            Task { @MainActor in
                guard MenuBarLayoutStore.shared.temporarilyRevealedID != nil else { return }
                let mouse = NSEvent.mouseLocation
                let inTopBar = NSScreen.screens.contains { ScreenBarGeometry(screen: $0).isPointInMenuBarZone(mouse) }
                if !inTopBar {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        MenuBarLayoutStore.shared.rehideTemporarilyRevealedItemIfNeeded()
                    }
                }
            }
        }
    }
}
