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
        "com.apple.ScriptMonitor"
    ]

    /// Bundle IDs handled via SystemMenuBarCatalog so they aren't duplicated in third-party scan
    private var catalogHandledBundles: Set<String> {
        var set = Set<String>()
        for spec in SystemMenuBarCatalog.allSpecs {
            set.formUnion(spec.associatedBundles)
            set.insert(spec.id)
        }
        return set
    }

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

    // MARK: - Comprehensive Discovery (Both macOS System Icons & Third-Party App Icons!)

    func scanRunningMenuApps() {
        refreshPermissions()
        let settings = AppSettings.shared
        let store = MenuBarLayoutStore.shared

        let entries = store.readTrackedEntries()
        let posMap = store.readPreferredPositions()
        let ccDefaults = store.readControlCenterDefaults()

        var ownerPos: [String: Double] = [:]
        for (k, pos) in posMap where k.hasPrefix("status:") {
            let rest = String(k.dropFirst("status:".count))
            if let r = rest.range(of: "::") {
                let owner = String(rest[..<r.lowerBound])
                ownerPos[owner] = min(ownerPos[owner] ?? 99999, pos)
            }
        }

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

        let controlCenterPID = runningByKey["com.apple.controlcenter"]?.processIdentifier ?? 0
        var discovered: [MenuBarItemInfo] = []
        var seenIDs = Set<String>()

        // 1. Discover active macOS Built-in System Icons
        for spec in SystemMenuBarCatalog.allSpecs {
            guard !settings.hiddenFromDrawerIDs.contains(spec.id) else { continue }

            let isActiveOnMac: Bool
            if spec.id == "system:2" || spec.id == "system:8" {
                isActiveOnMac = true // Clock & Control Center are always active
            } else if !spec.associatedBundles.isEmpty {
                // Bundle-backed system item (Input Source, Passwords, Weather, TimeMachine, ScreenSharing)
                isActiveOnMac = spec.associatedBundles.contains { runningByKey[$0] != nil } || settings.managedHiddenIDs.contains(spec.id)
            } else {
                // ControlCenter module (Wi-Fi, Bluetooth, Sound, Battery, ScreenMirroring, Displays, Keyboard)
                let inCCVisible: Bool = {
                    guard let vk = spec.visibleCCKey, let num = ccDefaults[vk] as? NSNumber else { return false }
                    return num.boolValue
                }()
                let inAgentPositions: Bool = {
                    guard let mk = spec.moduleKeyInAgent else { return false }
                    return posMap[mk] != nil
                }()
                isActiveOnMac = inCCVisible || inAgentPositions || settings.managedHiddenIDs.contains(spec.id)
            }

            guard isActiveOnMac else { continue }
            seenIDs.insert(spec.id)

            let pos = (spec.moduleKeyInAgent.flatMap { posMap[$0] }) ?? spec.defaultPosition
            let isHidden = settings.managedHiddenIDs.contains(spec.id)
            let isPinned = settings.pinnedBundleIDs.contains(spec.id)

            let (iconImg, isTemplate) = Self.makeSystemItemIcon(spec: spec)
            let targetPID = spec.associatedBundles.compactMap { runningByKey[$0]?.processIdentifier }.first ?? controlCenterPID

            discovered.append(
                MenuBarItemInfo(
                    id: spec.id,
                    pid: targetPID,
                    bundleIdentifier: spec.associatedBundles.first ?? "com.apple.controlcenter",
                    name: spec.name,
                    badgeLabel: "系统",
                    icon: iconImg,
                    isTemplateIcon: isTemplate,
                    isSystemItem: true,
                    settingsURLString: spec.settingsURL,
                    launchAppPath: spec.launchAppPath,
                    preferredPosition: pos,
                    isHiddenInFloatingBar: isHidden,
                    isPinned: isPinned
                )
            )
        }

        // 2. Discover Third-Party Menu Bar Apps
        let handledSystemBundles = catalogHandledBundles
        for entry in entries {
            let cid = entry.canonicalID
            guard !seenIDs.contains(cid),
                  !ignoredRegistryIDs.contains(cid),
                  !handledSystemBundles.contains(cid),
                  !settings.hiddenFromDrawerIDs.contains(cid) else { continue }

            if settings.userPreDisabledIDs.contains(cid) && !settings.managedHiddenIDs.contains(cid) && !settings.pinnedBundleIDs.contains(cid) {
                continue
            }

            var matchedApp: NSRunningApplication?
            for candidate in entry.allIdentifiers {
                if let found = runningByKey[candidate] {
                    matchedApp = found
                    break
                }
            }
            if matchedApp == nil, cid.hasPrefix("org.pqrs.Karabiner") {
                matchedApp = allRunning.first { ($0.bundleIdentifier ?? "").hasPrefix("org.pqrs.Karabiner") }
            }

            guard let app = matchedApp else { continue }
            seenIDs.insert(cid)

            let (displayName, appIcon) = Self.resolveDisplayMetadata(for: app, fallbackID: cid)
            let bestPos = entry.allIdentifiers.compactMap { ownerPos[$0] }.min() ?? 9000.0
            let isPinned = settings.pinnedBundleIDs.contains(cid)
            let isHidden = settings.managedHiddenIDs.contains(cid) || (!entry.isAllowed && store.temporarilyRevealedID != cid)

            discovered.append(
                MenuBarItemInfo(
                    id: cid,
                    pid: app.processIdentifier,
                    bundleIdentifier: app.bundleIdentifier ?? cid,
                    name: displayName,
                    badgeLabel: nil,
                    icon: appIcon,
                    isTemplateIcon: false,
                    isSystemItem: false,
                    settingsURLString: nil,
                    launchAppPath: nil,
                    preferredPosition: bestPos,
                    isHiddenInFloatingBar: isHidden,
                    isPinned: isPinned
                )
            )
        }

        let customOrderIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: settings.customFloatingOrderIDs.enumerated().map { ($1, $0) }
        )

        discovered.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            let lhsRank = customOrderIndex[lhs.id]
            let rhsRank = customOrderIndex[rhs.id]
            if let l = lhsRank, let r = rhsRank, l != r { return l < r }
            if lhsRank != nil && rhsRank == nil { return true }
            if lhsRank == nil && rhsRank != nil { return false }
            if abs(lhs.preferredPosition - rhs.preferredPosition) > 0.5 {
                return lhs.preferredPosition < rhs.preferredPosition
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        self.allItems = discovered
        self.hiddenItems = discovered.filter { $0.isHiddenInFloatingBar }
        self.shownItems = discovered.filter { !$0.isHiddenInFloatingBar }
    }

    // MARK: - Single-Click Trigger (Works for Both System Icons & Third-Party Apps!)

    func triggerItem(_ item: MenuBarItemInfo) {
        refreshPermissions()

        if item.isSystemItem {
            triggerSystemItem(item)
            return
        }

        if !item.isHiddenInFloatingBar || MenuBarLayoutStore.shared.temporarilyRevealedID == item.id {
            if pressAXMenuBarExtraIfAvailable(pid: item.pid) {
                return
            }
            Self.openOrActivateOwningApp(pid: item.pid)
            return
        }

        Self.openOrActivateOwningApp(pid: item.pid)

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

    private func triggerSystemItem(_ item: MenuBarItemInfo) {
        // Temporarily reveal the system icon in the top bar for 14s so its native macOS ControlCenter panel can pop open!
        let performRevealClick = { [weak self] in
            guard let self = self else { return }
            if item.pid > 0, self.pressSystemAXExtraMatching(item: item) {
                return
            }
            if let appPath = item.launchAppPath, FileManager.default.fileExists(atPath: appPath) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                return
            }
            if let urlStr = item.settingsURLString, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }
        }

        if item.isHiddenInFloatingBar {
            MenuBarLayoutStore.shared.temporarilyRevealItemInNativeBar(item.id, duration: 14.0) {
                performRevealClick()
            }
        } else {
            performRevealClick()
        }
    }

    private func pressSystemAXExtraMatching(item: MenuBarItemInfo) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let axApp = AXUIElementCreateApplication(item.pid)
        var extrasRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
              let extrasBar = extrasRef else { return false }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extrasBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement],
              !children.isEmpty else { return false }

        // Match by AXIdentifier / AXDescription / AXTitle for multi-item hosts like ControlCenter
        let matchKeywords: [String] = {
            switch item.id {
            case "system:6": return ["wifi", "wi-fi", "无线局域网"]
            case "system:1": return ["bluetooth", "蓝牙"]
            case "system:5": return ["sound", "volume", "声音", "音量"]
            case "system:0": return ["battery", "电池"]
            case "system:7": return ["mirror", "镜像"]
            case "system:3": return ["display", "显示器"]
            case "system:4": return ["keyboard", "键盘"]
            case "system:8": return ["bento", "control center", "控制中心"]
            case "system:2": return ["clock", "时钟", ":"]
            default: return []
            }
        }()

        if !matchKeywords.isEmpty {
            let matchingChildren = children.filter { child in
                let desc = (Self.axString(child, kAXDescriptionAttribute as CFString) ?? "")
                    + " " + (Self.axString(child, kAXTitleAttribute as CFString) ?? "")
                    + " " + (Self.axString(child, kAXIdentifierAttribute as CFString) ?? "")
                let lower = desc.lowercased()
                return matchKeywords.contains(where: { lower.contains($0) })
            }
            if let best = Self.closestAXElementToMouse(matchingChildren),
               AXUIElementPerformAction(best, kAXPressAction as CFString) == .success {
                return true
            }
        } else if let best = Self.closestAXElementToMouse(children) {
            // Dedicated process like TextInputMenuAgent, PasswordsMenuBarExtra, WeatherMenu
            if AXUIElementPerformAction(best, kAXPressAction as CFString) == .success {
                return true
            }
        }
        return false
    }

    // MARK: - Double-Click Open Settings (System Settings Pane for System Icons, App Preferences for Apps!)

    func openAppSettings(_ item: MenuBarItemInfo) {
        if let settingsURLString = item.settingsURLString,
           let url = URL(string: settingsURLString) {
            NSWorkspace.shared.open(url)
            return
        }

        refreshPermissions()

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
            if self.pressAppSettingsMenuItemViaAX(pid: item.pid) {
                return
            }
            Self.postCommandCommaShortcut()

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
              !children.isEmpty else { return false }

        // If multiple display extras exist, prefer the one closest to the user's active screen cursor in Quartz space
        let targetChild = Self.closestAXElementToMouse(children) ?? children[0]

        if AXUIElementPerformAction(targetChild, kAXPressAction as CFString) == .success {
            return true
        }
        if let frame = Self.axFrame(of: targetChild), frame.width > 2 {
            Self.postClickAtQuartzPoint(CGPoint(x: frame.midX, y: frame.midY))
            return true
        }
        return false
    }

    private static func currentMouseQuartzPoint() -> CGPoint {
        let mouse = NSEvent.mouseLocation
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 1080
        return CGPoint(x: mouse.x, y: primaryMaxY - mouse.y)
    }

    private static func closestAXElementToMouse(_ elements: [AXUIElement]) -> AXUIElement? {
        guard elements.count > 1 else { return elements.first }
        let qMouse = currentMouseQuartzPoint()
        var best: AXUIElement?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for el in elements {
            if let f = axFrame(of: el) {
                let d = hypot(f.midX - qMouse.x, f.midY - qMouse.y)
                if d < bestDist {
                    bestDist = d
                    best = el
                }
            }
        }
        return best ?? elements.first
    }

    private static func makeSystemItemIcon(spec: SystemStatusItemSpec) -> (NSImage, Bool) {
        if let appPath = spec.appBundleIconPath, FileManager.default.fileExists(atPath: appPath) {
            return (NSWorkspace.shared.icon(forFile: appPath), false)
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if let sym = NSImage(systemSymbolName: spec.sfSymbol, accessibilityDescription: spec.name)?.withSymbolConfiguration(cfg) {
            sym.isTemplate = true
            return (sym, true)
        }
        return (NSImage(systemSymbolName: "gearshape", accessibilityDescription: spec.name) ?? NSImage(), true)
    }

    private static func axString(_ el: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func processHasVisibleStandardWindow(pid: pid_t, bundlePrefix: String) -> Bool {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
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
