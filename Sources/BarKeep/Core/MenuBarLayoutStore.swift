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

    private var groupContainerPath: String {
        ("~/Library/Group Containers/group.com.apple.controlcenter" as NSString).expandingTildeInPath
    }

    private var groupDomainPath: CFString {
        (groupContainerPath + "/Library/Preferences/group.com.apple.controlcenter") as CFString
    }

    private var groupPlistPath: String {
        groupContainerPath + "/Library/Preferences/group.com.apple.controlcenter.plist"
    }

    private var cachedTrackedEntries: [TrackedRegistryEntry] = []
    private var groupDefaultsInstance: UserDefaults?

    /// ID temporarily revealed in the native menu bar so a hidden app or system icon can pop its menu
    private(set) var temporarilyRevealedID: String?
    private var tempRehideTimer: Timer?
    private var screenResyncWorkItem: DispatchWorkItem?

    /// Protected IDs that must never be disabled in trackedApplications
    private let neverDisableIDs: Set<String> = [
        "io.github.yoyolikescici.barkeep",
        "BarKeep",
        "com.apple.controlcenter",
        "com.apple.MenuBarAgent",
        "com.apple.ScriptMonitor"
    ]

    private init() {
        observeWorkspaceAndDisplayEvents()
    }

    /// Obtains a container-scoped UserDefaults connected directly to cfprefsd for group.com.apple.controlcenter,
    /// firing cross-process KVO in MenuBarAgent across ALL connected displays in < 1ms without restarting MenuBarAgent!
    private func groupContainerDefaults() -> UserDefaults? {
        if let existing = groupDefaultsInstance {
            return existing
        }
        let sel = NSSelectorFromString("_initWithSuiteName:container:")
        let cls: AnyClass = UserDefaults.self
        guard let method = class_getInstanceMethod(cls, sel) else { return nil }
        typealias InitFn = @convention(c) (AnyObject, Selector, NSString, NSURL) -> UserDefaults
        let containerURL = URL(fileURLWithPath: groupContainerPath)
        let ud = unsafeBitCast(method_getImplementation(method), to: InitFn.self)(
            cls.alloc() as AnyObject,
            sel,
            "group.com.apple.controlcenter" as NSString,
            containerURL as NSURL
        )
        groupDefaultsInstance = ud
        return ud
    }

    private func observeWorkspaceAndDisplayEvents() {
        let wsNC = NSWorkspace.shared.notificationCenter

        wsNC.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Give MenuBarAgent 0.25s to register any newly launched app in trackedApplications before syncing
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self?.invalidateEntriesCache()
                    self?.applyLiveVisibilityAssertion()
                    StatusItemScanner.shared.scanRunningMenuApps()
                }
            }
        }

        wsNC.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleMultiDisplayAssertionRefresh()
            }
        }

        wsNC.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyLiveVisibilityAssertion()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleMultiDisplayAssertionRefresh()
            }
        }
    }

    func scheduleMultiDisplayAssertionRefresh() {
        screenResyncWorkItem?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.invalidateEntriesCache()
            self?.applyLiveVisibilityAssertion()
        }
        let followUp = DispatchWorkItem { [weak self] in
            self?.invalidateEntriesCache()
            self?.applyLiveVisibilityAssertion()
            StatusItemScanner.shared.scanRunningMenuApps()
        }
        screenResyncWorkItem = followUp
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70, execute: followUp)
    }

    func invalidateEntriesCache() {
        cachedTrackedEntries.removeAll()
    }

    // MARK: - Reading MenuBarAgent Positions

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

    func readControlCenterDefaults() -> [String: Any] {
        CFPreferencesAppSynchronize("com.apple.controlcenter" as CFString)
        let path = ("~/Library/Preferences/com.apple.controlcenter.plist" as NSString).expandingTildeInPath
        return (NSDictionary(contentsOfFile: path) as? [String: Any]) ?? [:]
    }

    // MARK: - Reading ControlCenter Tracked Entries

    private func readTrackedApplicationsBlob() -> Data? {
        if let ud = groupContainerDefaults(), let data = ud.data(forKey: "trackedApplications"), !data.isEmpty {
            return data
        }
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
            if proc.terminationStatus == 0,
               !data.isEmpty,
               let topDict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
               let blob = topDict["trackedApplications"] as? Data {
                return blob
            }
        } catch {}
        if let fileData = try? Data(contentsOf: URL(fileURLWithPath: groupPlistPath)),
           let topDict = try? PropertyListSerialization.propertyList(from: fileData, options: [], format: nil) as? [String: Any],
           let blob = topDict["trackedApplications"] as? Data {
            return blob
        }
        return nil
    }

    func readTrackedEntries(forceRefresh: Bool = false) -> [TrackedRegistryEntry] {
        if !forceRefresh, !cachedTrackedEntries.isEmpty {
            return cachedTrackedEntries
        }
        guard let blob = readTrackedApplicationsBlob(),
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

    // MARK: - Startup Initialization

    func initializeNativeVisibilityOnLaunch() {
        let settings = AppSettings.shared
        let entries = readTrackedEntries(forceRefresh: true)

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
            let defaultKeepMaxPos: Double = ScreenBarGeometry.anyScreenHasNotch ? 215.0 : 310.0
            var toHide = Set<String>()
            for entry in entries where entry.isAllowed {
                if protectedPrefixes.contains(where: { entry.canonicalID.hasPrefix($0) }) { continue }
                let pos = entry.allIdentifiers.compactMap { ownerMinPos[$0] }.min() ?? 9999.0
                if pos > defaultKeepMaxPos {
                    toHide.insert(entry.canonicalID)
                }
            }
            settings.managedHiddenIDs = toHide
            settings.hasInitializedNativeHideV3 = true
            settings.hasMigratedToLiveAssertionV4 = true
        } else if !settings.hasMigratedToLiveAssertionV4 {
            settings.hasMigratedToLiveAssertionV4 = true
        }

        applyLiveVisibilityAssertion()
    }

    // MARK: - Zero-Flicker All-Display Live Visibility Updates (Both Apps & System Icons!)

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
            settings.userPreDisabledIDs.remove(canonicalID)
        }

        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    func hideAllExceptRightmost(keepCount: Int, items: [MenuBarItemInfo], completion: (() -> Void)? = nil) {
        let settings = AppSettings.shared
        var newHidden = settings.managedHiddenIDs.filter { id in
            id.hasPrefix("system:") || SystemMenuBarCatalog.spec(for: id) != nil
        }
        let thirdPartySorted = items.filter { !$0.isSystemItem }.sorted { $0.preferredPosition < $1.preferredPosition }
        for (idx, item) in thirdPartySorted.enumerated() {
            if idx >= keepCount && item.id != "io.github.yoyolikescici.barkeep" {
                newHidden.insert(item.id)
            }
        }
        settings.managedHiddenIDs = newHidden
        temporarilyRevealedID = nil
        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    func restoreAllManagedItemsToNativeBar(completion: (() -> Void)? = nil) {
        AppSettings.shared.managedHiddenIDs.removeAll()
        temporarilyRevealedID = nil
        applyLiveVisibilityAssertion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            MenuBarManager.shared.repositionAllPills()
            completion?()
        }
    }

    // MARK: - Instant Zero-Flicker Peek for Hidden App or System Icon

    func temporarilyRevealItemInNativeBar(_ canonicalID: String, duration: TimeInterval = 14.0, ready: @escaping () -> Void) {
        tempRehideTimer?.invalidate()
        temporarilyRevealedID = canonicalID
        applyLiveVisibilityAssertion()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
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

    /// Restores all BarKeep-managed items back to visible across all displays when quitting BarKeep
    func invalidateAssertionOnTerminate() {
        tempRehideTimer?.invalidate()
        tempRehideTimer = nil
        temporarilyRevealedID = nil
        syncLivePreferences(activeHiddenIDs: [])
    }

    // MARK: - Entitlement-Free Live cfprefsd KVO Sync (100% Identical on Built-in & External Displays, Zero Daemon Restart!)

    func applyLiveVisibilityAssertion() {
        let settings = AppSettings.shared
        var effectiveHidden = settings.managedHiddenIDs
        if let revealed = temporarilyRevealedID {
            effectiveHidden.remove(revealed)
        }
        syncLivePreferences(activeHiddenIDs: effectiveHidden)
    }

    private func syncLivePreferences(activeHiddenIDs: Set<String>) {
        let settings = AppSettings.shared
        guard let groupUD = groupContainerDefaults() else { return }

        // Expand bundle-backed system specs if hidden
        var hiddenBundlesAndIDs = activeHiddenIDs
        for spec in SystemMenuBarCatalog.allSpecs where !spec.associatedBundles.isEmpty {
            if activeHiddenIDs.contains(spec.id) {
                hiddenBundlesAndIDs.formUnion(spec.associatedBundles)
            }
        }
        let hideKarabiner = hiddenBundlesAndIDs.contains { $0.hasPrefix("org.pqrs.Karabiner") }

        // 1. Sync trackedApplications in group.com.apple.controlcenter via live UserDefaults KVO
        if let blob = readTrackedApplicationsBlob(),
           var decoded = try? PropertyListSerialization.propertyList(from: blob, options: [], format: nil) as? [Any] {
            var didMutateTracked = false
            var idx = 0
            while idx + 1 < decoded.count {
                if let keyDict = decoded[idx] as? NSDictionary,
                   let valDict = decoded[idx + 1] as? NSDictionary {
                    let currentAllowed = (valDict["isAllowed"] as? Bool) ?? true
                    let (canonicalOpt, allIDs) = Self.extractIdentifiers(keyDict: keyDict, valDict: valDict)
                    if let canonical = canonicalOpt {
                        let desiredAllowed: Bool
                        if neverDisableIDs.contains(canonical) || !neverDisableIDs.isDisjoint(with: allIDs) {
                            desiredAllowed = true
                        } else if canonical == temporarilyRevealedID || (temporarilyRevealedID != nil && allIDs.contains(temporarilyRevealedID!)) {
                            desiredAllowed = true
                        } else if hiddenBundlesAndIDs.contains(canonical)
                                    || !hiddenBundlesAndIDs.isDisjoint(with: allIDs)
                                    || (hideKarabiner && canonical.hasPrefix("org.pqrs.Karabiner")) {
                            desiredAllowed = false
                        } else if settings.userPreDisabledIDs.contains(canonical) {
                            desiredAllowed = false
                        } else {
                            desiredAllowed = true
                        }

                        if currentAllowed != desiredAllowed {
                            let mutableVal = NSMutableDictionary(dictionary: valDict)
                            mutableVal["isAllowed"] = desiredAllowed
                            decoded[idx + 1] = mutableVal
                            didMutateTracked = true
                        }
                    }
                }
                idx += 2
            }

            if didMutateTracked,
               let updatedBlob = try? PropertyListSerialization.data(fromPropertyList: decoded, format: .binary, options: 0) {
                groupUD.set(updatedBlob, forKey: "trackedApplications")
                groupUD.synchronize()
                CFPreferencesSetValue(
                    "trackedApplications" as CFString,
                    updatedBlob as CFData,
                    groupDomainPath,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                )
                CFPreferencesSynchronize(groupDomainPath, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                cachedTrackedEntries.removeAll()
            }
        }

        // 2. Sync System Status Items (Weather, TimeMachine, Control Center modules, Input Source)
        let ccUD = UserDefaults(suiteName: "com.apple.controlcenter")
        var didMutateCC = false
        var didMutateGroupFlags = false

        for spec in SystemMenuBarCatalog.allSpecs {
            let shouldHideSpec = activeHiddenIDs.contains(spec.id)
            let backupKey = "SystemItemOriginalVisible_\(spec.id)"

            if let groupKey = spec.groupShowKey {
                let currentVal = (groupUD.object(forKey: groupKey) as? Bool) ?? true
                if shouldHideSpec {
                    if UserDefaults.standard.object(forKey: backupKey) == nil {
                        UserDefaults.standard.set(currentVal, forKey: backupKey)
                    }
                    if currentVal != false {
                        groupUD.set(false, forKey: groupKey)
                        CFPreferencesSetValue(groupKey as CFString, kCFBooleanFalse, groupDomainPath, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                        didMutateGroupFlags = true
                    }
                } else if let savedOrig = UserDefaults.standard.object(forKey: backupKey) as? Bool {
                    if currentVal != savedOrig {
                        groupUD.set(savedOrig, forKey: groupKey)
                        CFPreferencesSetValue(groupKey as CFString, savedOrig ? kCFBooleanTrue : kCFBooleanFalse, groupDomainPath, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                        didMutateGroupFlags = true
                    }
                    if !settings.managedHiddenIDs.contains(spec.id) {
                        UserDefaults.standard.removeObject(forKey: backupKey)
                    }
                }
            }

            if let ccKey = spec.visibleCCKey, let ccUD = ccUD {
                let currentVal = (ccUD.object(forKey: ccKey) as? Bool) ?? true
                if shouldHideSpec {
                    if UserDefaults.standard.object(forKey: backupKey) == nil {
                        UserDefaults.standard.set(currentVal, forKey: backupKey)
                    }
                    if currentVal != false {
                        ccUD.set(false, forKey: ccKey)
                        CFPreferencesSetAppValue(ccKey as CFString, kCFBooleanFalse, "com.apple.controlcenter" as CFString)
                        didMutateCC = true
                    }
                } else if let savedOrig = UserDefaults.standard.object(forKey: backupKey) as? Bool {
                    if currentVal != savedOrig {
                        ccUD.set(savedOrig, forKey: ccKey)
                        CFPreferencesSetAppValue(ccKey as CFString, savedOrig ? kCFBooleanTrue : kCFBooleanFalse, "com.apple.controlcenter" as CFString)
                        didMutateCC = true
                    }
                    if !settings.managedHiddenIDs.contains(spec.id) {
                        UserDefaults.standard.removeObject(forKey: backupKey)
                    }
                }
            }
        }

        // Input Source (com.apple.TextInputMenu -> visible)
        let inputSpecID = "com.apple.TextInputMenuAgent"
        let inputBackupKey = "SystemItemOriginalVisible_\(inputSpecID)"
        let hideInput = activeHiddenIDs.contains(inputSpecID)
        if let tiUD = UserDefaults(suiteName: "com.apple.TextInputMenu") {
            let curVisible = (tiUD.object(forKey: "visible") as? Bool) ?? true
            if hideInput {
                if UserDefaults.standard.object(forKey: inputBackupKey) == nil {
                    UserDefaults.standard.set(curVisible, forKey: inputBackupKey)
                }
                if curVisible != false {
                    tiUD.set(false, forKey: "visible")
                    tiUD.synchronize()
                    DistributedNotificationCenter.default().postNotificationName(
                        NSNotification.Name("AppleSelectedInputSourcesChangedNotification"),
                        object: nil,
                        deliverImmediately: true
                    )
                }
            } else if let savedOrig = UserDefaults.standard.object(forKey: inputBackupKey) as? Bool {
                if curVisible != savedOrig {
                    tiUD.set(savedOrig, forKey: "visible")
                    tiUD.synchronize()
                    DistributedNotificationCenter.default().postNotificationName(
                        NSNotification.Name("AppleSelectedInputSourcesChangedNotification"),
                        object: nil,
                        deliverImmediately: true
                    )
                }
                if !settings.managedHiddenIDs.contains(inputSpecID) {
                    UserDefaults.standard.removeObject(forKey: inputBackupKey)
                }
            }
        }

        if didMutateGroupFlags {
            groupUD.synchronize()
            CFPreferencesSynchronize(groupDomainPath, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        if didMutateCC {
            ccUD?.synchronize()
            CFPreferencesAppSynchronize("com.apple.controlcenter" as CFString)
        }
    }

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
