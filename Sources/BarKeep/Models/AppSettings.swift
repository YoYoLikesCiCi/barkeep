import Foundation
import AppKit
import ServiceManagement
import Combine

enum ToggleIconPreset: String, CaseIterable, Identifiable {
    case ellipsis = "ellipsis"
    case grid = "square.grid.2x2"
    case chevronDown = "chevron.compact.down"
    case menubar = "menubar.dock.rectangle"
    case sliders = "slider.horizontal.3"
    case sparkles = "sparkles"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ellipsis: return "经典三点 (•••)"
        case .grid: return "网格面板 (⊞)"
        case .chevronDown: return "下拉指示 (⌄)"
        case .menubar: return "菜单栏浮窗框"
        case .sliders: return "控制滑块"
        case .sparkles: return "星光图标"
        }
    }

    var activeSymbol: String {
        switch self {
        case .ellipsis: return "ellipsis.circle.fill"
        case .grid: return "square.grid.2x2.fill"
        case .chevronDown: return "chevron.compact.up"
        case .menubar: return "menubar.dock.rectangle.badge.record"
        case .sliders: return "slider.horizontal.below.rectangle"
        case .sparkles: return "sparkles"
        }
    }
}

enum FloatingLayoutStyle: String, CaseIterable, Identifiable {
    case compactGrid = "compactGrid"
    case labeledGrid = "labeledGrid"
    case singleRow = "singleRow"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compactGrid: return "多行紧凑网格"
        case .labeledGrid: return "多行图文卡片"
        case .singleRow: return "单行横向长条"
        }
    }

    var shortLabel: String {
        switch self {
        case .compactGrid: return "多行网格"
        case .labeledGrid: return "图文卡片"
        case .singleRow: return "单行长条"
        }
    }

    var iconName: String {
        switch self {
        case .compactGrid: return "square.grid.3x2.fill"
        case .labeledGrid: return "rectangle.grid.2x2.fill"
        case .singleRow: return "rectangle.split.3x1"
        }
    }
}

enum FloatingAnchorAlignment: String, CaseIterable, Identifiable {
    case centerBelowTrigger = "centerBelowTrigger"
    case trailingBelowTrigger = "trailingBelowTrigger"
    case leadingBelowTrigger = "leadingBelowTrigger"
    case nearMouseCursor = "nearMouseCursor"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .centerBelowTrigger: return "弹出图标正下方 · 居中对齐"
        case .trailingBelowTrigger: return "弹出图标正下方 · 右侧对齐（向左展开）"
        case .leadingBelowTrigger: return "弹出图标正下方 · 左侧对齐（向右展开）"
        case .nearMouseCursor: return "跟随鼠标当前位置就近弹出"
        }
    }

    var shortLabel: String {
        switch self {
        case .centerBelowTrigger: return "居中"
        case .trailingBelowTrigger: return "右对齐"
        case .leadingBelowTrigger: return "左对齐"
        case .nearMouseCursor: return "随鼠标"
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

    @Published var floatingLayoutStyle: FloatingLayoutStyle {
        didSet { defaults.set(floatingLayoutStyle.rawValue, forKey: "floatingLayoutStyle_v8") }
    }

    @Published var floatingAnchorAlignment: FloatingAnchorAlignment {
        didSet { defaults.set(floatingAnchorAlignment.rawValue, forKey: "floatingAnchorAlignment_v8") }
    }

    @Published var floatingGridColumns: Int {
        didSet { defaults.set(floatingGridColumns, forKey: "floatingGridColumns_v8") }
    }

    @Published var floatingMaxVisibleRows: Int {
        didSet { defaults.set(floatingMaxVisibleRows, forKey: "floatingMaxVisibleRows_v8") }
    }

    @Published var floatingCellSpacing: Double {
        didSet { defaults.set(floatingCellSpacing, forKey: "floatingCellSpacing_v8") }
    }

    @Published var floatingCornerRadius: Double {
        didSet { defaults.set(floatingCornerRadius, forKey: "floatingCornerRadius_v8") }
    }

    @Published var floatingGroupSystemItems: Bool {
        didSet { defaults.set(floatingGroupSystemItems, forKey: "floatingGroupSystemItems_v8") }
    }

    @Published var floatingShowBottomToolbar: Bool {
        didSet { defaults.set(floatingShowBottomToolbar, forKey: "floatingShowBottomToolbar_v8") }
    }

    @Published var customFloatingOrderIDs: [String] {
        didSet { defaults.set(customFloatingOrderIDs, forKey: "customFloatingOrderIDs_v8") }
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
            self.floatingBarIconSize = 22.0
        }

        let styleRaw = defaults.string(forKey: "floatingLayoutStyle_v8") ?? FloatingLayoutStyle.compactGrid.rawValue
        self.floatingLayoutStyle = FloatingLayoutStyle(rawValue: styleRaw) ?? .compactGrid

        let alignRaw = defaults.string(forKey: "floatingAnchorAlignment_v8") ?? FloatingAnchorAlignment.centerBelowTrigger.rawValue
        self.floatingAnchorAlignment = FloatingAnchorAlignment(rawValue: alignRaw) ?? .centerBelowTrigger

        if defaults.object(forKey: "floatingGridColumns_v8") != nil {
            self.floatingGridColumns = max(3, min(12, defaults.integer(forKey: "floatingGridColumns_v8")))
        } else {
            self.floatingGridColumns = 6
        }

        if defaults.object(forKey: "floatingMaxVisibleRows_v8") != nil {
            self.floatingMaxVisibleRows = max(2, min(10, defaults.integer(forKey: "floatingMaxVisibleRows_v8")))
        } else {
            self.floatingMaxVisibleRows = 4
        }

        if defaults.object(forKey: "floatingCellSpacing_v8") != nil {
            self.floatingCellSpacing = defaults.double(forKey: "floatingCellSpacing_v8")
        } else {
            self.floatingCellSpacing = 6.0
        }

        if defaults.object(forKey: "floatingCornerRadius_v8") != nil {
            self.floatingCornerRadius = defaults.double(forKey: "floatingCornerRadius_v8")
        } else {
            self.floatingCornerRadius = 12.0
        }

        self.floatingGroupSystemItems = defaults.bool(forKey: "floatingGroupSystemItems_v8")

        if defaults.object(forKey: "floatingShowBottomToolbar_v8") != nil {
            self.floatingShowBottomToolbar = defaults.bool(forKey: "floatingShowBottomToolbar_v8")
        } else {
            self.floatingShowBottomToolbar = true
        }

        self.customFloatingOrderIDs = defaults.stringArray(forKey: "customFloatingOrderIDs_v8") ?? []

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

    func moveFloatingItem(id: String, direction: Int, currentOrderedIDs: [String]) {
        var order = currentOrderedIDs
        guard let idx = order.firstIndex(of: id) else { return }
        let targetIdx = max(0, min(order.count - 1, idx + direction))
        guard targetIdx != idx else { return }
        order.remove(at: idx)
        order.insert(id, at: targetIdx)
        customFloatingOrderIDs = order
    }

    func moveFloatingItemToFront(id: String, currentOrderedIDs: [String]) {
        var order = currentOrderedIDs.filter { $0 != id }
        order.insert(id, at: 0)
        customFloatingOrderIDs = order
    }

    func resetFloatingLayoutDefaults() {
        floatingLayoutStyle = .compactGrid
        floatingAnchorAlignment = .centerBelowTrigger
        floatingGridColumns = 6
        floatingMaxVisibleRows = 4
        floatingBarIconSize = 22.0
        floatingCellSpacing = 6.0
        floatingBarGapFromTop = 5.0
        floatingCornerRadius = 12.0
        floatingGroupSystemItems = false
        floatingShowBottomToolbar = true
    }
}
