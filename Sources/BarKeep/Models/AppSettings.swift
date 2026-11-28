import Foundation
import AppKit
import ServiceManagement
import Combine

enum ToggleIconPreset: String, CaseIterable, Identifiable {
    case ellipsis = "ellipsis"
    case chevronDown = "chevron.compact.down"
    case menubar = "menubar.dock.rectangle"
    case sliders = "slider.horizontal.3"
    case sparkles = "sparkles"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ellipsis: return "经典三点 (•••)"
        case .chevronDown: return "下拉指示 (⌄)"
        case .menubar: return "菜单栏浮窗框"
        case .sliders: return "控制滑块"
        case .sparkles: return "星光图标"
        }
    }

    var activeSymbol: String {
        switch self {
        case .ellipsis: return "ellipsis.circle.fill"
        case .chevronDown: return "chevron.compact.up"
        case .menubar: return "menubar.dock.rectangle.badge.record"
        case .sliders: return "slider.horizontal.below.rectangle"
        case .sparkles: return "sparkles"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    @Published var iconPreset: ToggleIconPreset {
        didSet { defaults.set(iconPreset.rawValue, forKey: "iconPreset_v2") }
    }

    @Published var autoHideDelay: Double {
        didSet { defaults.set(autoHideDelay, forKey: "autoHideDelay_v2") }
    }

    @Published var expandOnHover: Bool {
        didSet { defaults.set(expandOnHover, forKey: "expandOnHover_v2") }
    }

    @Published var scrollToToggle: Bool {
        didSet { defaults.set(scrollToToggle, forKey: "scrollToToggle_v2") }
    }

    @Published var floatingBarGapFromTop: Double {
        didSet { defaults.set(floatingBarGapFromTop, forKey: "floatingBarGapFromTop_v2") }
    }

    @Published var floatingBarIconSize: Double {
        didSet { defaults.set(floatingBarIconSize, forKey: "floatingBarIconSize_v2") }
    }

    /// Independent saved offsets for non-notched vs notched displays so multi-screen setups never conflict
    @Published var pillOffsetStandard: Double {
        didSet { defaults.set(pillOffsetStandard, forKey: "pillOffsetStandard_v7") }
    }

    @Published var pillOffsetNotched: Double {
        didSet { defaults.set(pillOffsetNotched, forKey: "pillOffsetNotched_v7") }
    }

    @Published var useCustomPillStandard: Bool {
        didSet { defaults.set(useCustomPillStandard, forKey: "useCustomPillStandard_v7") }
    }

    @Published var useCustomPillNotched: Bool {
        didSet { defaults.set(useCustomPillNotched, forKey: "useCustomPillNotched_v7") }
    }

    @Published var showAllItemsInFloatingBar: Bool {
        didSet { defaults.set(showAllItemsInFloatingBar, forKey: "showAllItemsInFloatingBar_v3") }
    }

    @Published var managedHiddenIDs: Set<String> {
        didSet { defaults.set(Array(managedHiddenIDs), forKey: "managedHiddenIDs_v3") }
    }

    @Published var userPreDisabledIDs: Set<String> {
        didSet { defaults.set(Array(userPreDisabledIDs), forKey: "userPreDisabledIDs_v3") }
    }

    @Published var pinnedBundleIDs: Set<String> {
        didSet { defaults.set(Array(pinnedBundleIDs), forKey: "pinnedBundleIDs") }
    }

    @Published var hiddenFromDrawerIDs: Set<String> {
        didSet { defaults.set(Array(hiddenFromDrawerIDs), forKey: "hiddenFromDrawerIDs_v3") }
    }

    @Published var hasInitializedNativeHideV3: Bool {
        didSet { defaults.set(hasInitializedNativeHideV3, forKey: "hasInitializedNativeHideV3") }
    }

    @Published var hasMigratedToLiveAssertionV4: Bool {
        didSet { defaults.set(hasMigratedToLiveAssertionV4, forKey: "hasMigratedToLiveAssertionV4") }
    }

    @Published var launchAtLogin: Bool = false

    private init() {
        let iconRaw = defaults.string(forKey: "iconPreset_v2") ?? ToggleIconPreset.ellipsis.rawValue
        self.iconPreset = ToggleIconPreset(rawValue: iconRaw) ?? .ellipsis

        if defaults.object(forKey: "autoHideDelay_v2") != nil {
            self.autoHideDelay = defaults.double(forKey: "autoHideDelay_v2")
        } else {
            self.autoHideDelay = 8.0
        }

        self.expandOnHover = defaults.bool(forKey: "expandOnHover_v2")

        if defaults.object(forKey: "scrollToToggle_v2") != nil {
            self.scrollToToggle = defaults.bool(forKey: "scrollToToggle_v2")
        } else {
            self.scrollToToggle = true
        }

        if defaults.object(forKey: "floatingBarGapFromTop_v2") != nil {
            self.floatingBarGapFromTop = defaults.double(forKey: "floatingBarGapFromTop_v2")
        } else {
            self.floatingBarGapFromTop = 5.0
        }

        if defaults.object(forKey: "floatingBarIconSize_v2") != nil {
            self.floatingBarIconSize = defaults.double(forKey: "floatingBarIconSize_v2")
        } else {
            self.floatingBarIconSize = 20.0
        }

        if defaults.object(forKey: "pillOffsetStandard_v7") != nil {
            self.pillOffsetStandard = defaults.double(forKey: "pillOffsetStandard_v7")
        } else if defaults.object(forKey: "pillOffsetFromRight_v6") != nil {
            self.pillOffsetStandard = defaults.double(forKey: "pillOffsetFromRight_v6")
        } else {
            self.pillOffsetStandard = 920.0
        }

        if defaults.object(forKey: "pillOffsetNotched_v7") != nil {
            self.pillOffsetNotched = defaults.double(forKey: "pillOffsetNotched_v7")
        } else {
            self.pillOffsetNotched = 540.0
        }

        if defaults.object(forKey: "useCustomPillStandard_v7") != nil {
            self.useCustomPillStandard = defaults.bool(forKey: "useCustomPillStandard_v7")
        } else {
            self.useCustomPillStandard = defaults.bool(forKey: "useCustomPillPosition_v6")
        }

        self.useCustomPillNotched = defaults.bool(forKey: "useCustomPillNotched_v7")

        self.showAllItemsInFloatingBar = defaults.bool(forKey: "showAllItemsInFloatingBar_v3")

        let managed = defaults.stringArray(forKey: "managedHiddenIDs_v3") ?? []
        self.managedHiddenIDs = Set(managed)

        let preDisabled = defaults.stringArray(forKey: "userPreDisabledIDs_v3") ?? []
        self.userPreDisabledIDs = Set(preDisabled)

        let pinned = defaults.stringArray(forKey: "pinnedBundleIDs") ?? []
        self.pinnedBundleIDs = Set(pinned)

        let ignored = defaults.stringArray(forKey: "hiddenFromDrawerIDs_v3") ?? []
        self.hiddenFromDrawerIDs = Set(ignored)

        self.hasInitializedNativeHideV3 = defaults.bool(forKey: "hasInitializedNativeHideV3")
        self.hasMigratedToLiveAssertionV4 = defaults.bool(forKey: "hasMigratedToLiveAssertionV4")
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    func togglePinned(_ id: String) {
        if pinnedBundleIDs.contains(id) {
            pinnedBundleIDs.remove(id)
        } else {
            pinnedBundleIDs.insert(id)
        }
    }
}
