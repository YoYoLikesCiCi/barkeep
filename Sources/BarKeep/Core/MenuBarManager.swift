import Foundation
import AppKit
import Combine

@MainActor
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var isFloatingBarOpen: Bool = false

    private var toggleItem: NSStatusItem!
    private var pendingSingleClickWork: DispatchWorkItem?
    private var lastLeftClickUptime: TimeInterval = 0
    private var lastScrollTime: Date = .distantPast
    private var lastHoverShowTime: Date = .distantPast

    private var localScrollMonitor: Any?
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
        // Seed initial right-side preferred position once so on notched 13"/14" MacBooks
        // our status item starts near Control Center / Wi-Fi rather than hidden behind the notch.
        // Once placed, macOS MenuBarAgent manages ⌘+Drag reordering natively with zero overlap!
        UserDefaults.standard.register(defaults: [
            "NSStatusItem Preferred Position BarKeep_MainToggle": 165.0
        ])
        seedInitialRightSidePositionIfUnset()

        // 1. Create real native NSStatusItem managed by macOS MenuBarAgent (never overlaps any icon!)
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggleItem.autosaveName = "BarKeep_MainToggle"

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "单击：弹出浮动状态栏 · 双击：打开配置页 · 按住 ⌘ 拖动：原生调整排序 · 右键：菜单"
        }

        updateToggleVisuals()

        // 2. Activate native visibility assertion after our NSStatusItem is registered with MenuBarAgent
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
        let mouse = NSEvent.mouseLocation
        return ScreenBarGeometry.geometry(containing: mouse).screen
    }

    var primaryPillAnchorPoint: NSPoint? {
        if let win = toggleItem?.button?.window, win.frame.width > 0, win.frame.minX > 10 {
            let geom = ScreenBarGeometry.geometry(containing: win.frame.origin)
            return NSPoint(x: win.frame.midX, y: geom.floatingBarTopAnchorY)
        }
        return nil
    }

    func repositionAllPills() {
        // Real NSStatusItem is automatically reflowed by macOS MenuBarAgent without overlapping!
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

    // MARK: - Native Status Item Click, Double-Click & Right-Click

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let clickPoint: NSPoint = {
            if let win = sender.window, win.frame.width > 0, win.frame.minX > 4 {
                let geom = ScreenBarGeometry.geometry(containing: win.frame.origin)
                return NSPoint(x: win.frame.midX, y: geom.floatingBarTopAnchorY)
            }
            return NSEvent.mouseLocation
        }()

        guard let event = NSApp.currentEvent else {
            onRequestToggleFloatingBar?(clickPoint)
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
            self?.onRequestToggleFloatingBar?(clickPoint)
        }
        pendingSingleClickWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
    }

    // MARK: - Context Menu

    func presentContextMenu() {
        let menu = NSMenu()

        let barTitle = isFloatingBarOpen ? "收起下方浮动面板" : "弹出下方多行浮动面板"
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

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 BarKeep", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func menuToggleFloatingBar() {
        onRequestToggleFloatingBar?(primaryPillAnchorPoint ?? NSEvent.mouseLocation)
    }

    @objc private func menuCustomizeFloatingBar() {
        FloatingBarController.shared.showWithCustomizer(at: primaryPillAnchorPoint ?? NSEvent.mouseLocation)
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

    @objc private func menuQuit() {
        MenuBarLayoutStore.shared.invalidateAssertionOnTerminate()
        NSApp.terminate(nil)
    }

    // MARK: - Observers & Gestures

    private func setupObservers() {
        AppSettings.shared.$iconPreset
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleVisuals()
            }
            .store(in: &cancellables)
    }

    private func setupEventMonitors() {
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self = self,
                  AppSettings.shared.scrollToToggle,
                  let toggleWin = self.toggleItem?.button?.window,
                  event.window === toggleWin else {
                return event
            }
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            if abs(delta) > 2.5, Date().timeIntervalSince(self.lastScrollTime) > 0.35 {
                self.lastScrollTime = Date()
                self.onRequestToggleFloatingBar?(self.primaryPillAnchorPoint ?? NSEvent.mouseLocation)
            }
            return event
        }

        globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self,
                      AppSettings.shared.expandOnHover,
                      !self.isFloatingBarOpen,
                      Date().timeIntervalSince(self.lastHoverShowTime) > 0.85,
                      let win = self.toggleItem?.button?.window,
                      win.frame.width > 0,
                      win.frame.minX > 10 else { return }

                let mouse = NSEvent.mouseLocation
                let geom = ScreenBarGeometry.geometry(containing: mouse)
                let hoverZone = NSRect(
                    x: win.frame.minX - 10,
                    y: geom.menuBarMinY - 4,
                    width: win.frame.width + 20,
                    height: geom.menuBarHeight + 8
                )
                if hoverZone.contains(mouse) {
                    self.lastHoverShowTime = Date()
                    self.onRequestShowFloatingBar?(mouse)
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
