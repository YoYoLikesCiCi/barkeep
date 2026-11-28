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
    var onDragScreenX: ((CGFloat) -> Void)?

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
    private var initialWindowMinX: CGFloat = 0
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

        // Fixed 22pt visual capsule vertically centered inside any menu bar height (24pt, 30pt, or 37pt notched!)
        let pillHeight: CGFloat = min(22, bounds.height - 4)
        let pillRect = NSRect(
            x: 2,
            y: round((bounds.height - pillHeight) * 0.5),
            width: bounds.width - 4,
            height: pillHeight
        )
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6)

        if isActiveState {
            NSColor.controlAccentColor.withAlphaComponent(0.88).setFill()
            path.fill()
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.18).setFill()
            path.fill()
        } else {
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            path.fill()
        }

        NSColor.labelColor.withAlphaComponent(isActiveState ? 0.35 : 0.22).setStroke()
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
                x: round(bounds.midX - imgSize.width * 0.5),
                y: round(bounds.midY - imgSize.height * 0.5),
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
        initialWindowMinX = self.window?.frame.minX ?? mouseDownScreenPoint.x
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        let deltaX = cur.x - mouseDownScreenPoint.x
        if abs(deltaX) > 4 {
            isDragging = true
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            onDragScreenX?(initialWindowMinX + deltaX)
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

private struct ScreenPillEntry {
    let displayID: CGDirectDisplayID
    let panel: MenuBarPillPanel
    let view: MenuBarPillHostView
}

@MainActor
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var isFloatingBarOpen: Bool = false

    private var pillEntries: [ScreenPillEntry] = []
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
        return ScreenBarGeometry.geometry(containing: mouse).screen
    }

    var primaryPillAnchorPoint: NSPoint? {
        let targetID = currentMenuBarScreen.map { ScreenBarGeometry(screen: $0).displayID } ?? 0
        if let entry = pillEntries.first(where: { $0.displayID == targetID }) ?? pillEntries.first {
            return NSPoint(x: entry.panel.frame.midX, y: entry.panel.frame.minY)
        }
        return nil
    }

    func rebuildMenuBarPillsForAllScreens() {
        for entry in pillEntries {
            entry.panel.orderOut(nil)
        }
        pillEntries.removeAll()

        for screen in NSScreen.screens {
            let geom = ScreenBarGeometry(screen: screen)
            let entry = createPillEntry(for: geom)
            pillEntries.append(entry)
            entry.panel.orderFrontRegardless()
        }
        repositionAllPills()
        updateToggleVisuals()
    }

    func repositionAllPills() {
        let settings = AppSettings.shared
        let pillWidth: CGFloat = 34
        let screensByID: [CGDirectDisplayID: NSScreen] = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.map { (ScreenBarGeometry(screen: $0).displayID, $0) }
        )

        for entry in pillEntries {
            guard let screen = screensByID[entry.displayID] else { continue }
            let geom = ScreenBarGeometry(screen: screen)

            let rawX: CGFloat
            if geom.hasNotch {
                if settings.useCustomPillNotched {
                    rawX = screen.frame.maxX - CGFloat(settings.pillOffsetNotched) - pillWidth * 0.5
                } else {
                    rawX = computeCollisionFreePillX(for: geom, pillWidth: pillWidth)
                    let autoOff = Double(screen.frame.maxX - (rawX + pillWidth * 0.5))
                    if abs(settings.pillOffsetNotched - autoOff) > 2 {
                        settings.pillOffsetNotched = autoOff
                    }
                }
            } else {
                if settings.useCustomPillStandard {
                    rawX = screen.frame.maxX - CGFloat(settings.pillOffsetStandard) - pillWidth * 0.5
                } else {
                    rawX = computeCollisionFreePillX(for: geom, pillWidth: pillWidth)
                    let autoOff = Double(screen.frame.maxX - (rawX + pillWidth * 0.5))
                    if abs(settings.pillOffsetStandard - autoOff) > 2 {
                        settings.pillOffsetStandard = autoOff
                    }
                }
            }

            let safeX = geom.clampXOutsideNotch(rawX, width: pillWidth)
            entry.panel.setFrame(
                NSRect(x: safeX, y: geom.menuBarMinY, width: pillWidth, height: geom.menuBarHeight),
                display: true
            )
            entry.view.needsDisplay = true
        }
    }

    /// Unified notch-aware & collision-free pill placement:
    /// Always prefers sitting right next to the status icons on the right side (consistent across notched & non-notched Macs!),
    /// and cleanly steps across the notch if the right side of a notched MacBook is completely full.
    private func computeCollisionFreePillX(for geom: ScreenBarGeometry, pillWidth: CGFloat) -> CGFloat {
        let screen = geom.screen

        // 1. Exact pixel measurement when Accessibility is granted
        if AXIsProcessTrusted(), let exactLeftmostX = queryExactLeftmostStatusIconX(on: geom) {
            let candidateRightSideX = round(exactLeftmostX - pillWidth - 8)
            if let auxRight = geom.auxRight, auxRight.width > 0 {
                // Notched screen: if there is room to the right of the notch, stay right next to the status icons!
                if candidateRightSideX >= auxRight.minX + 4 {
                    return candidateRightSideX
                }
                // Otherwise auxRight is full right up to the notch -> step cleanly to the immediate left of the notch
                if let auxLeft = geom.auxLeft {
                    return round(auxLeft.maxX - pillWidth - 8)
                }
            } else {
                let minSafeX = screen.frame.minX + min(460, screen.frame.width * 0.30)
                return max(minSafeX, candidateRightSideX)
            }
        }

        // 2. Zero-permission smart estimation
        CFPreferencesAppSynchronize("com.apple.MenuBarAgent" as CFString)
        let reportedCount = (CFPreferencesCopyAppValue(
            "MenuBarAnalytics.lastReportedTrailingItemCount" as CFString,
            "com.apple.MenuBarAgent" as CFString
        ) as? NSNumber)?.intValue ?? 14

        if geom.hasNotch, let auxRight = geom.auxRight {
            // Estimate width occupied in auxiliaryTopRightArea
            let estimatedRightWidth = CGFloat(135 + max(0, reportedCount - 1) * 34 + 16)
            let candidateX = screen.frame.maxX - estimatedRightWidth - pillWidth
            if candidateX >= auxRight.minX + 4 {
                return round(candidateX)
            }
            // Right of notch is full -> sit cleanly just to the left of the camera notch (magnetic notch skip)
            if let auxLeft = geom.auxLeft {
                return round(auxLeft.maxX - pillWidth - 8)
            }
        }

        let estimatedOccupiedRightWidth = CGFloat(150 + max(0, reportedCount - 1) * 44 + 40)
        let candidateX = screen.frame.maxX - estimatedOccupiedRightWidth - pillWidth
        let minAppMenuSafeX = screen.frame.minX + min(500, screen.frame.width * 0.33)
        let maxRightSafeX = screen.frame.maxX - 260
        return geom.clampXOutsideNotch(min(max(candidateX, minAppMenuSafeX), maxRightSafeX), width: pillWidth)
    }

    private func queryExactLeftmostStatusIconX(on geom: ScreenBarGeometry) -> CGFloat? {
        let screen = geom.screen
        let minAllowedIconX = geom.auxRight?.minX ?? (screen.frame.minX + 260)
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
                   frame.minX >= minAllowedIconX - 4,
                   frame.maxX <= screen.frame.maxX + 4 {
                    minStatusX = min(minStatusX, frame.minX)
                }
            }
        }

        return minStatusX < .greatestFiniteMagnitude ? minStatusX : nil
    }

    private func createPillEntry(for geom: ScreenBarGeometry) -> ScreenPillEntry {
        let pillWidth: CGFloat = 34
        let view = MenuBarPillHostView(frame: NSRect(x: 0, y: 0, width: pillWidth, height: geom.menuBarHeight))
        view.toolTip = "单击：弹出浮动状态栏 · 双击：打开配置页 · 左右拖动：调整位置（自动跨过刘海） · 右键：菜单"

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

        let displayID = geom.displayID
        view.onDragScreenX = { [weak self] proposedMinX in
            guard let self = self,
                  let liveScreen = NSScreen.screens.first(where: { ScreenBarGeometry(screen: $0).displayID == displayID }) else { return }
            let liveGeom = ScreenBarGeometry(screen: liveScreen)
            let clampedMinX = liveGeom.clampXOutsideNotch(proposedMinX, width: pillWidth)
            let newOffset = Double(liveScreen.frame.maxX - (clampedMinX + pillWidth * 0.5))

            if liveGeom.hasNotch {
                AppSettings.shared.useCustomPillNotched = true
                AppSettings.shared.pillOffsetNotched = newOffset
            } else {
                AppSettings.shared.useCustomPillStandard = true
                AppSettings.shared.pillOffsetStandard = newOffset
            }
            self.repositionAllPills()
        }

        let panel = MenuBarPillPanel(
            contentRect: NSRect(x: 0, y: 0, width: pillWidth, height: geom.menuBarHeight),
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

        return ScreenPillEntry(displayID: displayID, panel: panel, view: view)
    }

    func updateToggleVisuals() {
        let preset = AppSettings.shared.iconPreset
        let symbol = isFloatingBarOpen ? preset.activeSymbol : preset.rawValue
        for entry in pillEntries {
            entry.view.symbolName = symbol
            entry.view.isActiveState = isFloatingBarOpen
        }
    }

    func resetPillToAutoPositionForCurrentScreen() {
        let settings = AppSettings.shared
        settings.useCustomPillNotched = false
        settings.useCustomPillStandard = false
        repositionAllPills()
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

        let autoAlignItem = NSMenuItem(title: "自动避让对齐主图标位置", action: #selector(menuResetPillPosition), keyEquivalent: "")
        autoAlignItem.target = self
        menu.addItem(autoAlignItem)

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
        onRequestToggleFloatingBar?(primaryPillAnchorPoint ?? NSEvent.mouseLocation)
    }

    @objc private func menuOpenIconAllocator() {
        onRequestOpenSettings?(1)
    }

    @objc private func menuOpenSearch() {
        onRequestOpenSearch?()
    }

    @objc private func menuResetPillPosition() {
        resetPillToAutoPositionForCurrentScreen()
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
                for entry in self.pillEntries {
                    if entry.panel.frame.insetBy(dx: -14, dy: -8).contains(mouse) {
                        self.lastHoverShowTime = Date()
                        self.onRequestShowFloatingBar?(NSPoint(x: entry.panel.frame.midX, y: entry.panel.frame.minY))
                        break
                    }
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
