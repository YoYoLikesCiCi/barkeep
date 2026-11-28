import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

@MainActor
final class StatusItemScanner: ObservableObject {
    static let shared = StatusItemScanner()

    @Published var allItems: [MenuBarItemInfo] = []
    @Published var hiddenItems: [MenuBarItemInfo] = []
    @Published var shownItems: [MenuBarItemInfo] = []
    @Published var hasAccessibility: Bool = false

    private let ignoredRegistryIDs: Set<String> = [
        "io.github.yoyolikescici.barkeep",
        "BarKeep",
        "com.apple.ScriptMonitor",
        "com.apple.SSMenuAgent",
        "com.apple.Passwords"
    ]

    private init() {
        refreshPermissions()
    }

    func refreshPermissions() {
        hasAccessibility = AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Exact Registry-Backed Discovery

    func scanRunningMenuApps() {
        refreshPermissions()
        let settings = AppSettings.shared
        let store = MenuBarLayoutStore.shared

        let entries = store.readTrackedEntries()
        let posMap = store.readPreferredPositions()

        // Precompute min preferred position per owner
        var ownerPos: [String: Double] = [:]
        for (k, pos) in posMap where k.hasPrefix("status:") {
            let rest = String(k.dropFirst("status:".count))
            if let r = rest.range(of: "::") {
                let owner = String(rest[..<r.lowerBound])
                ownerPos[owner] = min(ownerPos[owner] ?? 99999, pos)
            }
        }

        // Index all currently running processes by bundleID, outerAppBundleID, exeName, and exePath
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var runningByKey: [String: NSRunningApplication] = [:]
        let allRunning = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != ownPID }

        for app in allRunning {
            if let bid = app.bundleIdentifier, !bid.isEmpty {
                runningByKey[bid] = app
            }
            if let exeURL = app.executableURL {
                runningByKey[exeURL.lastPathComponent] = app
                runningByKey[exeURL.path] = app
            }
            if let outerURL = Self.enclosingAppBundleURL(for: app),
               let outerBundle = Bundle(url: outerURL),
               let outerBID = outerBundle.bundleIdentifier {
                if runningByKey[outerBID] == nil || app.activationPolicy == .regular {
                    runningByKey[outerBID] = app
                }
            }
        }

        var discovered: [MenuBarItemInfo] = []
        var seenCanonical = Set<String>()

        for entry in entries {
            let cid = entry.canonicalID
            guard !seenCanonical.contains(cid),
                  !ignoredRegistryIDs.contains(cid),
                  !settings.hiddenFromDrawerIDs.contains(cid) else { continue }

            // Skip apps that the user manually disabled in System Settings before BarKeep
            if settings.userPreDisabledIDs.contains(cid) && !settings.managedHiddenIDs.contains(cid) && !settings.pinnedBundleIDs.contains(cid) {
                continue
            }

            // Match to a currently running process
            var matchedApp: NSRunningApplication?
            for candidate in entry.allIdentifiers {
                if let found = runningByKey[candidate] {
                    matchedApp = found
                    break
                }
            }
            // Special prefix match for multi-daemon suites like Karabiner
            if matchedApp == nil, cid.hasPrefix("org.pqrs.Karabiner") {
                matchedApp = allRunning.first { ($0.bundleIdentifier ?? "").hasPrefix("org.pqrs.Karabiner") }
            }

            guard let app = matchedApp else { continue }
            seenCanonical.insert(cid)

            let (displayName, appIcon) = Self.resolveDisplayMetadata(for: app, fallbackID: cid)
            let bestPos = entry.allIdentifiers.compactMap { ownerPos[$0] }.min() ?? 9000.0
            let isPinned = settings.pinnedBundleIDs.contains(cid)

            // True iff BarKeep is hiding it (or ControlCenter currently disallows it)
            let isHidden = settings.managedHiddenIDs.contains(cid) || (!entry.isAllowed && store.temporarilyRevealedID != cid)

            discovered.append(
                MenuBarItemInfo(
                    id: cid,
                    pid: app.processIdentifier,
                    bundleIdentifier: app.bundleIdentifier ?? cid,
                    name: displayName,
                    badgeLabel: nil,
                    icon: appIcon,
                    preferredPosition: bestPos,
                    isHiddenInFloatingBar: isHidden,
                    isPinned: isPinned
                )
            )
        }

        discovered.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            if abs(lhs.preferredPosition - rhs.preferredPosition) > 0.5 {
                return lhs.preferredPosition < rhs.preferredPosition
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        self.allItems = discovered
        self.hiddenItems = discovered.filter { $0.isHiddenInFloatingBar }
        self.shownItems = discovered.filter { !$0.isHiddenInFloatingBar }
    }

    // MARK: - Triggering an Item Clicked in the Floating Status Bar

    func triggerItem(_ item: MenuBarItemInfo) {
        refreshPermissions()

        // 1. If item is currently allowed in native bar, try AXExtrasMenuBar press directly first
        if !item.isHiddenInFloatingBar || MenuBarLayoutStore.shared.temporarilyRevealedID == item.id {
            if pressAXMenuBarExtraIfAvailable(pid: item.pid) {
                return
            }
            Self.openOrActivateOwningApp(pid: item.pid)
            return
        }

        // 2. Item is natively hidden (isAllowed=false).
        // First try activating/opening its app window (works instantly for ~80% of apps: Claude, PicGo, QQ, Moom, Ollama, etc.)
        Self.openOrActivateOwningApp(pid: item.pid)

        // 3. Check 0.24s later if a visible window opened for this app (or its outer bundle).
        // If NO window opened, it is a pure menu-bar-popover-only utility (like Tailscale, Stats, MarketBar, CodexBar):
        // temporarily reveal ONLY this single icon in the native top bar and pop its menu!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self = self else { return }
            if !Self.processHasVisibleStandardWindow(pid: item.pid, bundlePrefix: item.bundleIdentifier) {
                MenuBarLayoutStore.shared.temporarilyRevealItemInNativeBar(item.id, duration: 15.0) { [weak self] in
                    guard let self = self else { return }
                    if !self.pressAXMenuBarExtraIfAvailable(pid: item.pid) {
                        Self.openOrActivateOwningApp(pid: item.pid)
                    }
                }
            }
        }
    }

    // MARK: - Open Target App's Preferences / Settings Window (Double-Click in Floating Bar)

    func openAppSettings(_ item: MenuBarItemInfo) {
        refreshPermissions()

        // Special case: Karabiner-Elements dedicated settings app
        if item.id.hasPrefix("org.pqrs.Karabiner") || item.bundleIdentifier.hasPrefix("org.pqrs.Karabiner") {
            let karabinerURL = URL(fileURLWithPath: "/Applications/Karabiner-Elements.app")
            if FileManager.default.fileExists(atPath: karabinerURL.path) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: karabinerURL, configuration: cfg, completionHandler: nil)
                return
            }
        }

        Self.openOrActivateOwningApp(pid: item.pid)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self = self else { return }
            // 1. Try invoking "Settings… / Preferences… / 设置… / 偏好设置…" directly in the app's menu bar via AX
            if self.pressAppSettingsMenuItemViaAX(pid: item.pid) {
                return
            }
            // 2. Try posting standard macOS ⌘, (Command + Comma) shortcut to the activated app
            Self.postCommandCommaShortcut()

            // 3. If still no window (e.g. pure menu-bar-only app whose settings live inside its status bar menu), reveal its status item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                if !Self.processHasVisibleStandardWindow(pid: item.pid, bundlePrefix: item.bundleIdentifier) {
                    MenuBarLayoutStore.shared.temporarilyRevealItemInNativeBar(item.id, duration: 15.0) { [weak self] in
                        _ = self?.pressAXMenuBarExtraIfAvailable(pid: item.pid)
                    }
                }
            }
        }
    }

    private func pressAppSettingsMenuItemViaAX(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let targetPID: pid_t
        if let front = NSWorkspace.shared.frontmostApplication,
           let origApp = NSRunningApplication(processIdentifier: pid),
           let outerURL = Self.enclosingAppBundleURL(for: origApp),
           front.bundleURL == outerURL {
            targetPID = front.processIdentifier
        } else {
            targetPID = pid
        }

        let axApp = AXUIElementCreateApplication(targetPID)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBar = menuBarRef else { return false }

        var topItemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar as! AXUIElement, kAXChildrenAttribute as CFString, &topItemsRef) == .success,
              let topItems = topItemsRef as? [AXUIElement],
              topItems.count > 1 else { return false }

        // Index 1 is the Application menu (e.g. "Claude", "PicGo", "Stats") where Settings/Preferences lives
        let appMenuBarItem = topItems[1]
        var subMenusRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appMenuBarItem, kAXChildrenAttribute as CFString, &subMenusRef) == .success,
              let subMenus = subMenusRef as? [AXUIElement],
              let appMenu = subMenus.first else { return false }

        var menuItemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appMenu, kAXChildrenAttribute as CFString, &menuItemsRef) == .success,
              let menuItems = menuItemsRef as? [AXUIElement] else { return false }

        let keywords = ["settings", "preferences", "设置", "偏好设置", "配置", "选项"]
        for mi in menuItems {
            var cmdRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(mi, kAXMenuItemCmdCharAttribute as CFString, &cmdRef) == .success,
               let cmd = cmdRef as? String, cmd == "," {
                return AXUIElementPerformAction(mi, kAXPressAction as CFString) == .success
            }
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(mi, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String {
                let lower = title.lowercased()
                if keywords.contains(where: { lower.contains($0) }) {
                    return AXUIElementPerformAction(mi, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }

    private static func postCommandCommaShortcut() {
        // kVK_ANSI_Comma = 0x2B (43)
        guard let src = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0x2B, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 0x2B, keyDown: false) else { return }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func pressAXMenuBarExtraIfAvailable(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let axApp = AXUIElementCreateApplication(pid)
        var extrasRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
              let extrasBar = extrasRef else { return false }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extrasBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement],
              let first = children.first else { return false }

        let err = AXUIElementPerformAction(first, kAXPressAction as CFString)
        if err == .success {
            return true
        }
        if let frame = Self.axFrame(of: first), frame.width > 2, frame.minX > 2 {
            Self.postClickAtQuartzPoint(CGPoint(x: frame.midX, y: frame.midY))
            return true
        }
        return false
    }

    private static func processHasVisibleStandardWindow(pid: pid_t, bundlePrefix: String) -> Bool {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        // Also match sibling processes of the same outer app (e.g. ChatGPTHelper -> ChatGPT Classic)
        var candidatePIDs: Set<pid_t> = [pid]
        if let app = NSRunningApplication(processIdentifier: pid),
           let outerURL = enclosingAppBundleURL(for: app),
           let outerBundleID = Bundle(url: outerURL)?.bundleIdentifier {
            for r in NSWorkspace.shared.runningApplications where r.bundleIdentifier == outerBundleID {
                candidatePIDs.insert(r.processIdentifier)
            }
        }

        for dict in infoList {
            guard let ownerPID = dict[kCGWindowOwnerPID as String] as? pid_t,
                  candidatePIDs.contains(ownerPID) else { continue }
            let layer = dict[kCGWindowLayer as String] as? Int ?? 0
            let alpha = dict[kCGWindowAlpha as String] as? Double ?? 1.0
            guard (layer == 0 || layer == 3 || layer == 8), alpha > 0.05 else { continue }
            if let bounds = dict[kCGWindowBounds as String] as? [String: Any],
               let w = bounds["Width"] as? Double,
               let h = bounds["Height"] as? Double,
               w > 80 && h > 60 {
                return true
            }
        }
        return false
    }

    private static func openOrActivateOwningApp(pid: pid_t) {
        guard let runningApp = NSRunningApplication(processIdentifier: pid) else { return }
        if let outerAppURL = enclosingAppBundleURL(for: runningApp) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: outerAppURL, configuration: config, completionHandler: nil)
        } else {
            runningApp.activate()
        }
    }

    private static func resolveDisplayMetadata(for app: NSRunningApplication, fallbackID: String) -> (String, NSImage) {
        if let outerURL = enclosingAppBundleURL(for: app) {
            let bundle = Bundle(url: outerURL)
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? outerURL.deletingPathExtension().lastPathComponent
            let icon = NSWorkspace.shared.icon(forFile: outerURL.path)
            return (name, icon)
        }
        let name = app.localizedName ?? fallbackID
        let icon = app.icon ?? NSImage(systemSymbolName: "app.fill", accessibilityDescription: name) ?? NSImage()
        return (name, icon)
    }

    private static func enclosingAppBundleURL(for app: NSRunningApplication) -> URL? {
        if let bURL = app.bundleURL, bURL.pathExtension == "app" {
            var parent = bURL.deletingLastPathComponent()
            while parent.path.count > 4 {
                if parent.pathExtension == "app" {
                    return parent
                }
                parent = parent.deletingLastPathComponent()
            }
            return bURL
        }
        if var execURL = app.executableURL {
            while execURL.path.count > 4 {
                if execURL.pathExtension == "app" {
                    return execURL
                }
                execURL = execURL.deletingLastPathComponent()
            }
        }
        return app.bundleURL
    }

    static func postClickAtQuartzPoint(_ point: CGPoint) {
        let prevMouse = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let prevQuartz = CGPoint(x: prevMouse.x, y: primaryHeight - prevMouse.y)

        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }
        CGWarpMouseCursorPosition(point)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            CGWarpMouseCursorPosition(prevQuartz)
        }
    }

    nonisolated static func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        guard size.width > 0 && size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
}
