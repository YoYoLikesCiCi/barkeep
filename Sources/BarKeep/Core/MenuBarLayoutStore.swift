import Foundation
import AppKit
import ObjectiveC

struct TrackedRegistryEntry {
    let canonicalID: String
    let allIdentifiers: Set<String>
    let isAllowed: Bool
}

@MainActor
final class MenuBarLayoutStore {
    static let shared = MenuBarLayoutStore()

    private let menuBarAgentDomain = "com.apple.MenuBarAgent" as CFString
    private let positionsKey = "TrailingItemPreferredPositions" as CFString

    private var groupPlistPath: String {
        ("~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist" as NSString).expandingTildeInPath
    }

    /// Active live MBAssessmentModeAssertion (retained strongly while hiding is active)
    private var activeAssertion: AnyObject?
    private var frameworksLoaded: Bool = false
    private var cachedTrackedEntries: [TrackedRegistryEntry] = []

    /// Registry ID temporarily revealed in the native menu bar so a menu-only popover app can anchor its menu
    private(set) var temporarilyRevealedID: String?
    private var tempRehideTimer: Timer?

    private let alwaysAllowedSystemBundles: [String] = [
        "io.github.yoyolikescici.barkeep",
        "BarKeep",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.MenuBarAgent",
        "com.apple.TextInputMenuAgent",
        "com.apple.Passwords",
        "com.apple.Passwords.MenuBarExtra",
        "com.apple.Spotlight",
        "com.apple.Siri",
        "com.apple.weather.menu",
        "com.apple.SSMenuAgent",
        "com.apple.screencaptureui",
        "com.apple.accessoryaccess.uiagent",
        "com.apple.ScriptMonitor"
    ]

    private init() {
        loadMenuBarClientFrameworkIfNeeded()
        observeWorkspaceAppLaunches()
    }

    private func loadMenuBarClientFrameworkIfNeeded() {
        guard !frameworksLoaded else { return }
        _ = dlopen("/System/Library/PrivateFrameworks/MenuBarClient.framework/MenuBarClient", RTLD_NOW)
        _ = dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_NOW)
        frameworksLoaded = true
    }

    private func observeWorkspaceAppLaunches() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.invalidateEntriesCache()
                self?.applyLiveVisibilityAssertion()
            }
        }
    }

    func invalidateEntriesCache() {
        cachedTrackedEntries.removeAll()
    }

    // MARK: - Reading MenuBarAgent Positions (Right-to-Left Order)

    func readPreferredPositions() -> [String: Double] {
        CFPreferencesAppSynchronize(menuBarAgentDomain)
        if let raw = CFPreferencesCopyAppValue(positionsKey, menuBarAgentDomain) as? [String: Any] {
            var result: [String: Double] = [:]
            for (k, v) in raw {
                if let num = v as? NSNumber {
                    result[k] = num.doubleValue
                }
            }
            if !result.isEmpty { return result }
        }

        let plistPath = ("~/Library/Preferences/com.apple.MenuBarAgent.plist" as NSString).expandingTildeInPath
        if let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any],
           let raw = dict["TrailingItemPreferredPositions"] as? [String: Any] {
            var result: [String: Double] = [:]
            for (k, v) in raw {
                if let num = v as? NSNumber {
                    result[k] = num.doubleValue
                }
            }
            return result
        }
        return [:]
    }

    // MARK: - Reading ControlCenter Tracked Entries (Read-Only after v4 Migration)

    private func exportGroupPlistData() -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["export", groupPlistPath, "-"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus == 0, !data.isEmpty {
                return data
            }
        } catch {}
        return try? Data(contentsOf: URL(fileURLWithPath: groupPlistPath))
    }

    func readTrackedEntries(forceRefresh: Bool = false) -> [TrackedRegistryEntry] {
        if !forceRefresh, !cachedTrackedEntries.isEmpty {
            return cachedTrackedEntries
        }
        guard let data = exportGroupPlistData(),
              let topDict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let blob = topDict["trackedApplications"] as? Data,
              let decoded = try? PropertyListSerialization.propertyList(from: blob, options: [], format: nil) as? [Any] else {
            return cachedTrackedEntries
        }

        var entries: [TrackedRegistryEntry] = []
        var idx = 0
        while idx + 1 < decoded.count {
            let keyObj = decoded[idx]
            let valObj = decoded[idx + 1]
            idx += 2

            guard let keyDict = keyObj as? NSDictionary,
                  let valDict = valObj as? NSDictionary else { continue }

            let isAllowed = (valDict["isAllowed"] as? Bool) ?? true
            let (canonical, allIDs) = Self.extractIdentifiers(keyDict: keyDict, valDict: valDict)
            guard let canonical = canonical else { continue }
            entries.append(TrackedRegistryEntry(canonicalID: canonical, allIdentifiers: allIDs, isAllowed: isAllowed))
        }
        cachedTrackedEntries = entries
        return entries
    }

    // MARK: - Startup Initialization & One-Time Clean Migration from v3 Plist Mode -> v4 Zero-Flicker Live Assertion

    func initializeNativeVisibilityOnLaunch() {
        let settings = AppSettings.shared
        let entries = readTrackedEntries()

        if !settings.hasInitializedNativeHideV3, !entries.isEmpty {
            let preDisabled = entries.filter { !$0.isAllowed }.map { $0.canonicalID }
            settings.userPreDisabledIDs = Set(preDisabled)

            let posMap = readPreferredPositions()
            var ownerMinPos: [String: Double] = [:]
            for (k, pos) in posMap where k.hasPrefix("status:") {
                let rest = String(k.dropFirst("status:".count))
                if let r = rest.range(of: "::") {
                    let owner = String(rest[..<r.lowerBound])
                    ownerMinPos[owner] = min(ownerMinPos[owner] ?? 99999, pos)
                }
            }

            let protectedPrefixes = ["io.github.yoyolikescici.barkeep", "BarKeep", "com.apple."]
            var toHide = Set<String>()
            for entry in entries where entry.isAllowed {
                if protectedPrefixes.contains(where: { entry.canonicalID.hasPrefix($0) }) { continue }
                let pos = entry.allIdentifiers.compactMap { ownerMinPos[$0] }.min() ?? 9999.0
                if pos > 310.0 {
                    toHide.insert(entry.canonicalID)
                }
            }
            settings.managedHiddenIDs = toHide
            settings.hasInitializedNativeHideV3 = true
            settings.hasMigratedToLiveAssertionV4 = true
        } else if !settings.hasMigratedToLiveAssertionV4 {
            restoreV3ControlCenterPlistOnce()
            invalidateEntriesCache()
            _ = readTrackedEntries(forceRefresh: true)
            settings.hasMigratedToLiveAssertionV4 = true
        }

        // Apply zero-flicker live in-memory assertion!
        applyLiveVisibilityAssertion()
    }

    // MARK: - Zero-Flicker Live Visibility Updates via MBAssessmentModeAssertion

    func setItemHiddenInFloatingBar(_ canonicalID: String, hidden: Bool, completion: (() -> Void)? = nil) {
        let settings = AppSettings.shared
        guard canonicalID != "io.github.yoyolikescici.barkeep" else { return }

        if hidden {
            settings.managedHiddenIDs.insert(canonicalID)
            if temporarilyRevealedID == canonicalID {
                temporarilyRevealedID = nil
            }
        } else {
            settings.managedHiddenIDs.remove(canonicalID)
        }

        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    func hideAllExceptRightmost(keepCount: Int, items: [MenuBarItemInfo], completion: (() -> Void)? = nil) {
        let sorted = items.sorted { $0.preferredPosition < $1.preferredPosition }
        var newHidden = Set<String>()
        for (idx, item) in sorted.enumerated() {
            if idx >= keepCount && item.id != "io.github.yoyolikescici.barkeep" {
                newHidden.insert(item.id)
            }
        }
        AppSettings.shared.managedHiddenIDs = newHidden
        temporarilyRevealedID = nil
        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    func restoreAllManagedItemsToNativeBar(completion: (() -> Void)? = nil) {
        AppSettings.shared.managedHiddenIDs.removeAll()
        temporarilyRevealedID = nil
        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    // MARK: - Instant Zero-Flicker Peek for Pure Menu-Bar-Only Popover Apps

    func temporarilyRevealItemInNativeBar(_ canonicalID: String, duration: TimeInterval = 14.0, ready: @escaping () -> Void) {
        tempRehideTimer?.invalidate()
        temporarilyRevealedID = canonicalID
        applyLiveVisibilityAssertion()

        // Only needs ~60ms for MenuBarAgent to reveal the single item live (no daemon restart!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            ready()
        }

        tempRehideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.temporarilyRevealedID == canonicalID else { return }
                self.rehideTemporarilyRevealedItemIfNeeded()
            }
        }
    }

    func rehideTemporarilyRevealedItemIfNeeded() {
        guard temporarilyRevealedID != nil else { return }
        tempRehideTimer?.invalidate()
        tempRehideTimer = nil
        temporarilyRevealedID = nil
        applyLiveVisibilityAssertion()
    }

    func invalidateAssertionOnTerminate() {
        invalidateObject(activeAssertion)
        activeAssertion = nil
    }

    // MARK: - Core MBAssessmentModeConfiguration + MBAssessmentModeAssertion Bridge

    func applyLiveVisibilityAssertion() {
        loadMenuBarClientFrameworkIfNeeded()
        let settings = AppSettings.shared
        let hiddenIDs = settings.managedHiddenIDs

        // If nothing is hidden by BarKeep, simply drop the assertion so everything shows unrestricted!
        if hiddenIDs.isEmpty {
            invalidateObject(activeAssertion)
            activeAssertion = nil
            return
        }

        guard let cfgCls: AnyClass = NSClassFromString("MBAssessmentModeConfiguration"),
              let assCls: AnyClass = NSClassFromString("MBAssessmentModeAssertion") else {
            return
        }

        let allowedBundles = computeAllowedBundleIdentifiers(hiddenCanonicalIDs: hiddenIDs)
        let allowedSystemItems = (0..<255).map { NSNumber(value: $0) } as NSArray

        let cfgSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        guard let cfgMethod = class_getInstanceMethod(cfgCls, cfgSel) else { return }
        typealias CfgInitFn = @convention(c) (AnyObject, Selector, NSArray, NSArray) -> AnyObject
        let cfgImp = method_getImplementation(cfgMethod)
        let configObj = unsafeBitCast(cfgImp, to: CfgInitFn.self)(
            cfgCls.alloc() as AnyObject,
            cfgSel,
            allowedSystemItems,
            allowedBundles as NSArray
        )

        let initSel = NSSelectorFromString("init")
        guard let initMethod = class_getInstanceMethod(assCls, initSel) else { return }
        typealias AssInitFn = @convention(c) (AnyObject, Selector) -> AnyObject
        let initImp = method_getImplementation(initMethod)
        let newAssertion = unsafeBitCast(initImp, to: AssInitFn.self)(assCls.alloc() as AnyObject, initSel)

        let actSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        guard let actMethod = class_getInstanceMethod(assCls, actSel) else { return }
        typealias CompletionBlock = @convention(block) (NSError?) -> Void
        typealias ActFn = @convention(c) (AnyObject, Selector, AnyObject, @escaping CompletionBlock) -> Void
        let actImp = method_getImplementation(actMethod)

        let previousAssertion = self.activeAssertion
        self.activeAssertion = newAssertion

        // Invalidate previous and immediately activate updated configuration on the same runloop turn
        // so MenuBarAgent coalesces them in a single seamless frame without any menu bar blanking!
        invalidateObject(previousAssertion)

        let completion: CompletionBlock = { _ in }
        unsafeBitCast(actImp, to: ActFn.self)(newAssertion, actSel, configObj, completion)
    }

    private func invalidateObject(_ assertionObj: AnyObject?) {
        guard let obj = assertionObj else { return }
        let invSel = NSSelectorFromString("invalidate")
        guard let cls = object_getClass(obj),
              let invMethod = class_getInstanceMethod(cls, invSel) else { return }
        typealias InvFn = @convention(c) (AnyObject, Selector) -> Void
        let invImp = method_getImplementation(invMethod)
        unsafeBitCast(invImp, to: InvFn.self)(obj, invSel)
    }

    private func computeAllowedBundleIdentifiers(hiddenCanonicalIDs: Set<String>) -> [String] {
        var allowed = Set<String>(alwaysAllowedSystemBundles)
        if let ownBundle = Bundle.main.bundleIdentifier {
            allowed.insert(ownBundle)
        }

        let entries = readTrackedEntries()
        var explicitlyHiddenIdentifiers = Set<String>()

        for entry in entries {
            let isEntryHidden = hiddenCanonicalIDs.contains(entry.canonicalID) && (entry.canonicalID != temporarilyRevealedID)
            if isEntryHidden {
                explicitlyHiddenIdentifiers.formUnion(entry.allIdentifiers)
                explicitlyHiddenIdentifiers.insert(entry.canonicalID)
            } else if entry.isAllowed || entry.canonicalID == temporarilyRevealedID {
                for id in entry.allIdentifiers where !id.hasPrefix("file://") && !id.hasPrefix("/") {
                    allowed.insert(id)
                }
            }
        }

        // Also inspect all running processes so helper processes of allowed apps (or newly launched apps) are included,
        // while helper processes of hidden apps (like Karabiner or Gemini helpers) are excluded!
        for app in NSWorkspace.shared.runningApplications {
            let bid = app.bundleIdentifier ?? ""
            let exeName = app.executableURL?.lastPathComponent ?? ""
            let exePath = app.executableURL?.path ?? ""

            var outerBID = ""
            if var url = app.bundleURL ?? app.executableURL {
                while url.path.count > 4 {
                    if url.pathExtension == "app" {
                        outerBID = Bundle(url: url)?.bundleIdentifier ?? ""
                        break
                    }
                    url = url.deletingLastPathComponent()
                }
            }

            let candidates = [bid, outerBID, exeName, exePath].filter { !$0.isEmpty }
            var belongsToHidden = candidates.contains { explicitlyHiddenIdentifiers.contains($0) }
            if !belongsToHidden, explicitlyHiddenIdentifiers.contains(where: { $0.hasPrefix("org.pqrs.Karabiner") }), bid.hasPrefix("org.pqrs.Karabiner") {
                belongsToHidden = true
            }

            if !belongsToHidden {
                if !bid.isEmpty { allowed.insert(bid) }
                if !outerBID.isEmpty { allowed.insert(outerBID) }
                if !exeName.isEmpty { allowed.insert(exeName) }
            }
        }

        return Array(allowed)
    }

    // MARK: - One-Time Cleanup of v3 ControlCenter Plist Edits

    private func restoreV3ControlCenterPlistOnce() {
        guard let data = exportGroupPlistData(),
              let topMutable = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [.mutableContainersAndLeaves],
                  format: nil
              ) as? NSMutableDictionary,
              let blob = topMutable["trackedApplications"] as? Data,
              let innerMutable = try? PropertyListSerialization.propertyList(
                  from: blob,
                  options: [.mutableContainersAndLeaves],
                  format: nil
              ) as? NSMutableArray else { return }

        let preDisabled = AppSettings.shared.userPreDisabledIDs
        var modified = false
        var idx = 0
        while idx + 1 < innerMutable.count {
            if let keyDict = innerMutable[idx] as? NSDictionary,
               let valDict = innerMutable[idx + 1] as? NSMutableDictionary,
               let cid = Self.extractIdentifiers(keyDict: keyDict, valDict: valDict).canonical {
                let shouldBeAllowedInSystem = !preDisabled.contains(cid)
                let cur = (valDict["isAllowed"] as? Bool) ?? true
                if cur != shouldBeAllowedInSystem {
                    valDict["isAllowed"] = shouldBeAllowedInSystem
                    modified = true
                }
            }
            idx += 2
        }

        guard modified,
              let newInner = try? PropertyListSerialization.data(fromPropertyList: innerMutable, format: .binary, options: 0) else { return }
        topMutable["trackedApplications"] = newInner
        guard let newTop = try? PropertyListSerialization.data(fromPropertyList: topMutable, format: .binary, options: 0) else { return }

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("barkeep_migrate_v4.plist")
        if (try? newTop.write(to: tempURL, options: .atomic)) != nil {
            defer { try? FileManager.default.removeItem(at: tempURL) }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            proc.arguments = ["import", groupPlistPath, tempURL.path]
            try? proc.run()
            proc.waitUntilExit()

            // One final reload of MenuBarAgent so ControlCenter registry returns to normal once and for all
            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            killProc.arguments = ["-9", "MenuBarAgent"]
            try? killProc.run()
            killProc.waitUntilExit()
            Thread.sleep(forTimeInterval: 0.45)
        }
    }

    // MARK: - Identifier Extraction

    static func extractIdentifiers(keyDict: NSDictionary, valDict: NSDictionary) -> (canonical: String?, all: Set<String>) {
        var canonical: String?
        var all = Set<String>()

        if let bDict = keyDict["bundle"] as? NSDictionary,
           let b = bDict["_0"] as? String {
            canonical = b
            all.insert(b)
        } else if let aDict = keyDict["adhocBinary"] as? NSDictionary,
                  let inner = aDict["_0"] as? NSDictionary,
                  let rel = inner["relative"] as? String {
            canonical = rel
            all.insert(rel)
            if let url = URL(string: rel) {
                all.insert(url.lastPathComponent)
                all.insert(url.path)
            }
        }

        if let locs = valDict["menuItemLocations"] as? [NSDictionary] {
            for loc in locs {
                if let bDict = loc["bundle"] as? NSDictionary,
                   let b = bDict["_0"] as? String {
                    all.insert(b)
                } else if let aDict = loc["adhocBinary"] as? NSDictionary,
                          let inner = aDict["_0"] as? NSDictionary,
                          let rel = inner["relative"] as? String {
                    all.insert(rel)
                    if let url = URL(string: rel) {
                        all.insert(url.lastPathComponent)
                        all.insert(url.path)
                    }
                }
            }
        }

        return (canonical, all)
    }
}
