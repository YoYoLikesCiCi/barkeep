import Foundation
import AppKit
import SwiftUI
import Combine

private final class MenuBarPillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class MenuBarPillHostView: NSView {
    var onSingleClick: ((NSPoint) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSView) -> Void)?
    var onScrollToggle: ((NSPoint) -> Void)?
    var onDragOffsetChanged: ((CGFloat) -> Void)?

    var symbolName: String = "ellipsis" {
        didSet { needsDisplay = true }
    }
    var isActiveState: Bool = false {
        didSet { needsDisplay = true }
    }

    private var isHovered: Bool = false {
        didSet { needsDisplay = true }
    }
    private var isDragging: Bool = false
    private var mouseDownScreenPoint: NSPoint = .zero
    private var initialOffsetFromRight: CGFloat = 640
    private var pendingSingleClick: DispatchWorkItem?
    private var lastClickUptime: TimeInterval = 0
    private var lastScrollTime: Date = .distantPast
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let pillRect = bounds.insetBy(dx: 2, dy: 3.5)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)

        if isActiveState {
            NSColor.controlAccentColor.withAlphaComponent(0.85).setFill()
            path.fill()
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.18).setFill()
            path.fill()
        } else {
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            path.fill()
        }

        NSColor.labelColor.withAlphaComponent(isActiveState ? 0.35 : 0.20).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if let rawImg = NSImage(systemSymbolName: symbolName, accessibilityDescription: "BarKeep")?.withSymbolConfiguration(cfg) {
            let tint = isActiveState ? NSColor.white : NSColor.labelColor
            let tinted = rawImg.copy() as! NSImage
            tinted.lockFocus()
            tint.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()

            let imgSize = tinted.size
            let drawRect = NSRect(
                x: bounds.midX - imgSize.width * 0.5,
                y: bounds.midY - imgSize.height * 0.5,
                width: imgSize.width,
                height: imgSize.height
            )
            tinted.draw(in: drawRect)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            onRightClick?(self)
            return
        }
        isDragging = false
        mouseDownScreenPoint = NSEvent.mouseLocation
        if let win = self.window, let screen = win.screen {
            initialOffsetFromRight = screen.frame.maxX - win.frame.midX
        } else {
            initialOffsetFromRight = CGFloat(AppSettings.shared.pillOffsetFromRight)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        let deltaX = cur.x - mouseDownScreenPoint.x
        if abs(deltaX) > 4 {
            isDragging = true
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            let newOffset = initialOffsetFromRight - deltaX
            onDragOffsetChanged?(newOffset)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            return
        }

        let clickAnchor: NSPoint
        if let win = self.window {
            clickAnchor = NSPoint(x: win.frame.midX, y: win.frame.minY)
        } else {
            clickAnchor = NSEvent.mouseLocation
        }

        let now = ProcessInfo.processInfo.systemUptime
        if event.clickCount >= 2 || (now - lastClickUptime) < 0.30 {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            lastClickUptime = 0
            onDoubleClick?()
            return
        }

        lastClickUptime = now
        pendingSingleClick?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSingleClick = nil
            self?.onSingleClick?(clickAnchor)
        }
        pendingSingleClick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
    }

    override func rightMouseUp(with event: NSEvent) {
        pendingSingleClick?.cancel()
        pendingSingleClick = nil
        onRightClick?(self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard AppSettings.shared.scrollToToggle else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        if abs(delta) > 2.5, Date().timeIntervalSince(lastScrollTime) > 0.35 {
            lastScrollTime = Date()
            let anchor = self.window.map { NSPoint(x: $0.frame.midX, y: $0.frame.minY) } ?? NSEvent.mouseLocation
            onScrollToggle?(anchor)
        }
    }
}

@MainActor
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var isFloatingBarOpen: Bool = false

    private var pillPanels: [MenuBarPillPanel] = []
    private var pillViews: [MenuBarPillHostView] = []
    private var lastHoverShowTime: Date = .distantPast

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
        MenuBarLayoutStore.shared.initializeNativeVisibilityOnLaunch()
        rebuildMenuBarPillsForAllScreens()
        setupObservers()
        setupEventMonitors()
    }

    func notifyFloatingBarStateChanged(isOpen: Bool) {
        isFloatingBarOpen = isOpen
        updateToggleVisuals()
    }

    var currentMenuBarScreen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return mouseScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    var primaryPillAnchorPoint: NSPoint? {
        let targetScreen = currentMenuBarScreen
        if let panel = pillPanels.first(where: { $0.screen == targetScreen }) ?? pillPanels.first {
            return NSPoint(x: panel.frame.midX, y: panel.frame.minY)
        }
        return nil
    }

    func rebuildMenuBarPillsForAllScreens() {
        for p in pillPanels {
            p.orderOut(nil)
        }
        pillPanels.removeAll()
        pillViews.removeAll()

        for screen in NSScreen.screens {
            let panel = createPillPanel(for: screen)
            pillPanels.append(panel)
            panel.orderFrontRegardless()
        }
        repositionAllPills()
        updateToggleVisuals()
    }

    func repositionAllPills() {
        let screens = NSScreen.screens
        let settings = AppSettings.shared
        let pillWidth: CGFloat = 34

        for (idx, panel) in pillPanels.enumerated() where idx < screens.count {
            let screen = screens[idx]
            let menuBarHeight = max(24, min(40, screen.frame.maxY - screen.visibleFrame.maxY))
            let y = screen.frame.maxY - menuBarHeight

            let targetX: CGFloat
            if settings.useCustomPillPosition {
                let clampedOffset = min(max(CGFloat(settings.pillOffsetFromRight), 60), screen.frame.width - 200)
                targetX = round(screen.frame.maxX - clampedOffset - pillWidth * 0.5)
            } else {
                targetX = computeCollisionFreePillX(for: screen, pillWidth: pillWidth)
                if idx == 0 {
                    // Keep displayed slider value in sync without triggering custom mode
                    let autoOffset = Double(screen.frame.maxX - (targetX + pillWidth * 0.5))
                    if abs(settings.pillOffsetFromRight - autoOffset) > 2 {
                        settings.pillOffsetFromRight = autoOffset
                    }
                }
            }

            panel.setFrame(NSRect(x: targetX, y: y, width: pillWidth, height: menuBarHeight), display: true)
        }
    }

    /// Computes a non-overlapping X coordinate in the empty menu bar gap to the left of all visible status items
    private func computeCollisionFreePillX(for screen: NSScreen, pillWidth: CGFloat) -> CGFloat {
        // 1. If MacBook hardware notch exists, sit cleanly just to the left of the notch (in auxiliaryTopLeftArea)
        if let auxLeft = screen.auxiliaryTopLeftArea, auxLeft.width > 120 {
            return round(auxLeft.maxX - pillWidth - 10)
        }

        // 2. If Accessibility is granted, measure exact pixel minX of all visible status items on this screen!
        if AXIsProcessTrusted(), let exactLeftmostX = queryExactLeftmostStatusIconX(on: screen) {
            let minSafeX = screen.frame.minX + 420
            return max(minSafeX, round(exactLeftmostX - pillWidth - 10))
        }

        // 3. Zero-permission smart gap placement: estimate total width of visible items (including wide text items like Clock/Clash/CodexBar)
        CFPreferencesAppSynchronize("com.apple.MenuBarAgent" as CFString)
        let reportedCount = (CFPreferencesCopyAppValue(
            "MenuBarAnalytics.lastReportedTrailingItemCount" as CFString,
            "com.apple.MenuBarAgent" as CFString
        ) as? NSNumber)?.intValue ?? 18

        // Clock (~145pt) + remaining items (~44pt average accounting for text widgets) + 45pt breathing room
        let estimatedOccupiedRightWidth = CGFloat(150 + max(0, reportedCount - 1) * 44 + 45)
        let candidateX = screen.frame.maxX - estimatedOccupiedRightWidth - pillWidth
        // Keep safely to the right of active app menus (which typically end around x = 360..480)
        let minAppMenuSafeX = screen.frame.minX + min(520, screen.frame.width * 0.34)
        let maxRightSafeX = screen.frame.maxX - 320
        return round(min(max(candidateX, minAppMenuSafeX), maxRightSafeX))
    }

    private func queryExactLeftmostStatusIconX(on screen: NSScreen) -> CGFloat? {
        var minStatusX: CGFloat = .greatestFiniteMagnitude
        let hiddenSet = AppSettings.shared.managedHiddenIDs

        for app in NSWorkspace.shared.runningApplications {
            let bid = app.bundleIdentifier ?? ""
            if hiddenSet.contains(bid) { continue }

            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var extrasRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
                  let extrasBar = extrasRef else { continue }

            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(extrasBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let children = childrenRef as? [AXUIElement] else { continue }

            for child in children {
                if let frame = StatusItemScanner.axFrame(of: child),
                   frame.width > 2,
                   frame.minX >= screen.frame.minX + 280,
                   frame.maxX <= screen.frame.maxX + 4 {
                    minStatusX = min(minStatusX, frame.minX)
                }
            }
        }

        return minStatusX < .greatestFiniteMagnitude ? minStatusX : nil
    }

    private func createPillPanel(for screen: NSScreen) -> MenuBarPillPanel {
        let view = MenuBarPillHostView(frame: NSRect(x: 0, y: 0, width: 34, height: 30))
        view.toolTip = "单击：弹出浮动状态栏 · 双击：打开配置页 · 左右拖动：调整在状态栏的位置 · 右键：菜单"

        view.onSingleClick = { [weak self] anchor in
            self?.onRequestToggleFloatingBar?(anchor)
        }
        view.onDoubleClick = { [weak self] in
            self?.onRequestHideFloatingBar?()
            self?.onRequestOpenSettings?(0)
        }
        view.onRightClick = { [weak self] sourceView in
            self?.presentContextMenu(from: sourceView)
        }
        view.onScrollToggle = { [weak self] anchor in
            self?.onRequestToggleFloatingBar?(anchor)
        }
        view.onDragOffsetChanged = { [weak self] newOffset in
            guard let self = self else { return }
            let screenW = self.currentMenuBarScreen?.frame.width ?? 1920
            let clamped = min(max(Double(newOffset), 60.0), Double(screenW - 200))
            AppSettings.shared.useCustomPillPosition = true
            AppSettings.shared.pillOffsetFromRight = clamped
            self.repositionAllPills()
        }

        let panel = MenuBarPillPanel(
            contentRect: NSRect(x: 0, y: 0, width: 34, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.contentView = view

        pillViews.append(view)
        return panel
    }

    func updateToggleVisuals() {
        let preset = AppSettings.shared.iconPreset
        let symbol = isFloatingBarOpen ? preset.activeSymbol : preset.rawValue
        for v in pillViews {
            v.symbolName = symbol
            v.isActiveState = isFloatingBarOpen
        }
    }

    // MARK: - Context Menu

    func presentContextMenu(from view: NSView) {
        let menu = NSMenu()

        let barTitle = isFloatingBarOpen ? "收起下方浮动状态栏" : "弹出下方浮动状态栏"
        let toggleBarItem = NSMenuItem(title: barTitle, action: #selector(menuToggleFloatingBar), keyEquivalent: "b")
        toggleBarItem.keyEquivalentModifierMask = [.control, .option]
        toggleBarItem.target = self
        menu.addItem(toggleBarItem)

        let curateItem = NSMenuItem(title: "管理顶部常驻 / 浮动栏图标...", action: #selector(menuOpenIconAllocator), keyEquivalent: "")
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

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func menuToggleFloatingBar() {
        onRequestToggleFloatingBar?(NSEvent.mouseLocation)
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

    // MARK: - Observers & Hover

    private func setupObservers() {
        AppSettings.shared.$iconPreset
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleVisuals()
            }
            .store(in: &cancellables)

        AppSettings.shared.$pillOffsetFromRight
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionAllPills()
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuildMenuBarPillsForAllScreens()
            }
        }
    }

    private func setupEventMonitors() {
        globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self,
                      AppSettings.shared.expandOnHover,
                      !self.isFloatingBarOpen,
                      Date().timeIntervalSince(self.lastHoverShowTime) > 0.85 else { return }

                let mouse = NSEvent.mouseLocation
                for panel in self.pillPanels {
                    if panel.frame.insetBy(dx: -14, dy: -6).contains(mouse) {
                        self.lastHoverShowTime = Date()
                        self.onRequestShowFloatingBar?(NSPoint(x: panel.frame.midX, y: panel.frame.minY))
                        break
                    }
                }
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { _ in
            Task { @MainActor in
                guard MenuBarLayoutStore.shared.temporarilyRevealedID != nil else { return }
                let mouse = NSEvent.mouseLocation
                let inTopBar = NSScreen.screens.contains { s in
                    NSMouseInRect(mouse, s.frame, false) && mouse.y >= s.frame.maxY - 40
                }
                if !inTopBar {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        MenuBarLayoutStore.shared.rehideTemporarilyRevealedItemIfNeeded()
                    }
                }
            }
        }
    }
}
