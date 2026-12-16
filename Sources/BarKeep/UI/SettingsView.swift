import SwiftUI
import AppKit

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = SettingsWindowController()

    @Published var selectedTab: Int = 0
    private var window: NSWindow?

    var currentWindowScreen: NSScreen? {
        window?.screen
    }

    func show(tab: Int = 0) {
        selectedTab = tab
        StatusItemScanner.shared.scanRunningMenuApps()
        SpacingController.shared.reloadFromSystem()
        let activeScreen = ScreenBarGeometry.screen(containing: NSEvent.mouseLocation)

        if window == nil {
            let contentView = SettingsRootView()
            let hosting = NSHostingController(rootView: contentView)
            let win = NSWindow(contentViewController: hosting)
            win.title = "BarKeep v\(AppBuildInfo.version) — 多行浮动面板与菜单栏管理设置"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.setContentSize(NSSize(width: 720, height: 610))
            win.isReleasedWhenClosed = false
            win.delegate = self
            self.window = win
        }

        if let win = window, !win.isVisible || win.screen != activeScreen {
            let vf = activeScreen.visibleFrame
            let w = win.frame.width
            let h = win.frame.height
            let originX = round(vf.midX - w * 0.5)
            let originY = round(vf.midY - h * 0.5)
            win.setFrameOrigin(NSPoint(x: originX, y: originY))
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsRootView: View {
    @ObservedObject private var windowController = SettingsWindowController.shared

    var body: some View {
        TabView(selection: $windowController.selectedTab) {
            FloatingBarSettingsTab()
                .tabItem {
                    Label("浮动面板定制", systemImage: "square.grid.3x2.fill")
                }
                .tag(0)

            IconAllocatorTab()
                .tabItem {
                    Label("图标显隐与排序", systemImage: "arrow.up.arrow.down.square")
                }
                .tag(1)

            AppearanceSpacingTab()
                .tabItem {
                    Label("外观与系统间距", systemImage: "paintbrush")
                }
                .tag(2)

            ShortcutsPermissionsTab()
                .tabItem {
                    Label("快捷键与权限", systemImage: "keyboard")
                }
                .tag(3)

            AboutBarKeepTab()
                .tabItem {
                    Label("关于", systemImage: "info.circle")
                }
                .tag(4)
        }
        .padding(16)
        .frame(minWidth: 690, minHeight: 560)
    }
}

// MARK: - Tab 1: Multi-Row Floating Panel Customization & Quick Presets

private struct FloatingBarSettingsTab: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var scanner = StatusItemScanner.shared

    private var columnsBinding: Binding<Double> {
        Binding(
            get: { Double(settings.floatingGridColumns) },
            set: {
                settings.floatingGridColumns = Int($0.rounded())
                FloatingBarController.shared.updatePanelFrame()
            }
        )
    }

    private var maxRowsBinding: Binding<Double> {
        Binding(
            get: { Double(settings.floatingMaxVisibleRows) },
            set: {
                settings.floatingMaxVisibleRows = Int($0.rounded())
                FloatingBarController.shared.updatePanelFrame()
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("多行就近弹出面板 + 原生零闪烁收纳", systemImage: "sparkles")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Button("弹出并开启实时定制栏") {
                                FloatingBarController.shared.showWithCustomizer(
                                    at: MenuBarManager.shared.anchorPoint(on: SettingsWindowController.shared.currentWindowScreen)
                                )
                            }
                            .controlSize(.small)

                            Button("弹出浮动面板预览") {
                                FloatingBarController.shared.show(
                                    at: MenuBarManager.shared.anchorPoint(on: SettingsWindowController.shared.currentWindowScreen)
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        HStack(spacing: 12) {
                            Label("顶部常驻显示：\(scanner.shownItems.count) 个", systemImage: "menubar.rectangle")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.green.opacity(0.15), in: Capsule())

                            Label("已收纳至浮动面板：\(scanner.hiddenItems.count) 个", systemImage: "square.grid.3x2.fill")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }

                        Text("一键批量精简预设（保留顶部最右侧常用图标，其余彻底隐藏并放入下方多行浮动面板）：")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            if ScreenBarGeometry.anyScreenHasNotch {
                                Button("刘海屏专属（仅留最右 3 个）") {
                                    MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 3, items: scanner.allItems) {
                                        scanner.scanRunningMenuApps()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            Button("极简（留最右 4 个）") {
                                MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 4, items: scanner.allItems) {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)

                            Button("适中（留最右 7 个）") {
                                MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 7, items: scanner.allItems) {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)

                            Button("宽松（留最右 11 个）") {
                                MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 11, items: scanner.allItems) {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)

                            Spacer()

                            Button("全部恢复到顶部栏") {
                                MenuBarLayoutStore.shared.restoreAllManagedItemsToNativeBar {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("多行网格布局、就近弹出对齐与外观定制")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button("恢复默认布局参数") {
                                settings.resetFloatingLayoutDefaults()
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            .controlSize(.small)
                        }

                        HStack {
                            Text("面板布局样式：")
                                .frame(width: 170, alignment: .leading)
                            Picker("", selection: $settings.floatingLayoutStyle) {
                                ForEach(FloatingLayoutStyle.allCases) { style in
                                    Label(style.label, systemImage: style.iconName).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack {
                            Text("就近弹出位置与对齐：")
                                .frame(width: 170, alignment: .leading)
                            Picker("", selection: $settings.floatingAnchorAlignment) {
                                ForEach(FloatingAnchorAlignment.allCases) { align in
                                    Text(align.label).tag(align)
                                }
                            }
                        }

                        if settings.floatingLayoutStyle != .singleRow {
                            HStack {
                                Text("每行图标个数（列数）：")
                                    .frame(width: 170, alignment: .leading)
                                Slider(value: columnsBinding, in: 3...12, step: 1)
                                Text("\(settings.floatingGridColumns) 列")
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 60, alignment: .trailing)
                            }

                            HStack {
                                Text("单页最大可见行数：")
                                    .frame(width: 170, alignment: .leading)
                                Slider(value: maxRowsBinding, in: 2...10, step: 1)
                                Text("\(settings.floatingMaxVisibleRows) 行")
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 60, alignment: .trailing)
                            }
                        }

                        HStack {
                            Text("内部图标尺寸：")
                                .frame(width: 170, alignment: .leading)
                            Slider(value: $settings.floatingBarIconSize, in: 16...32, step: 1) { _ in
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            Text("\(Int(settings.floatingBarIconSize)) px")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 60, alignment: .trailing)
                        }

                        HStack {
                            Text("图标行列间距：")
                                .frame(width: 170, alignment: .leading)
                            Slider(value: $settings.floatingCellSpacing, in: 2...16, step: 1) { _ in
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            Text("\(Int(settings.floatingCellSpacing)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 60, alignment: .trailing)
                        }

                        HStack {
                            Text("距离顶部状态栏间隙：")
                                .frame(width: 170, alignment: .leading)
                            Slider(value: $settings.floatingBarGapFromTop, in: 1...18, step: 1) { _ in
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            Text("\(Int(settings.floatingBarGapFromTop)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 60, alignment: .trailing)
                        }

                        HStack {
                            Text("面板圆角弧度：")
                                .frame(width: 170, alignment: .leading)
                            Slider(value: $settings.floatingCornerRadius, in: 6...22, step: 1)
                            Text("\(Int(settings.floatingCornerRadius)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 60, alignment: .trailing)
                        }

                        if settings.floatingLayoutStyle != .singleRow {
                            Divider()
                            HStack(spacing: 18) {
                                Toggle("将第三方应用与 macOS 系统图标分区显示", isOn: $settings.floatingGroupSystemItems)
                                Toggle("显示面板底部状态与快捷按钮栏", isOn: $settings.floatingShowBottomToolbar)
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("交互与自动启动") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("无操作自动收起延迟：")
                                .frame(width: 170, alignment: .leading)
                            Slider(value: $settings.autoHideDelay, in: 0...30, step: 1)
                            Text(settings.autoHideDelay == 0 ? "不自动收起" : "\(Int(settings.autoHideDelay)) 秒")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 75, alignment: .trailing)
                        }

                        Divider()

                        Toggle("鼠标悬停到顶部 BarKeep 主图标上时自动展开浮动面板", isOn: $settings.expandOnHover)
                        Toggle("在主图标上滑动滚轮 / 双指轻扫切换展开与收起", isOn: $settings.scrollToToggle)
                        Toggle("在浮动面板中也同时展示顶部常驻图标", isOn: $settings.showAllItemsInFloatingBar)
                        Toggle("登录 macOS 时自动启动 BarKeep", isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { settings.setLaunchAtLogin($0) }
                        ))
                    }
                    .padding(6)
                }
            }
            .padding(4)
        }
    }
}

// MARK: - Tab 2: Visual Icon Allocator & Custom Ordering

private enum AllocatorFilter: String, CaseIterable, Identifiable {
    case all = "全部图标"
    case appsOnly = "第三方应用"
    case systemOnly = "macOS 系统图标"

    var id: String { rawValue }
}

private struct IconAllocatorTab: View {
    @ObservedObject private var scanner = StatusItemScanner.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var filter: AllocatorFilter = .all

    private var filteredShown: [MenuBarItemInfo] {
        switch filter {
        case .all: return scanner.shownItems
        case .appsOnly: return scanner.shownItems.filter { !$0.isSystemItem }
        case .systemOnly: return scanner.shownItems.filter { $0.isSystemItem }
        }
    }

    private var filteredHidden: [MenuBarItemInfo] {
        switch filter {
        case .all: return scanner.hiddenItems
        case .appsOnly: return scanner.hiddenItems.filter { !$0.isSystemItem }
        case .systemOnly: return scanner.hiddenItems.filter { $0.isSystemItem }
        }
    }

    private var allHiddenOrderedIDs: [String] {
        scanner.hiddenItems.map(\.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("精细管理每个图标的显隐归属与多行面板先后顺序")
                        .font(.system(size: 13, weight: .semibold))
                    Text("右栏越靠上的图标在多行面板中越靠前（第一排最靠近点击弹出位置），支持拖拽排序、上下微调或置顶。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $filter) {
                    ForEach(AllocatorFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }

            HStack {
                Spacer()
                if !settings.customFloatingOrderIDs.isEmpty {
                    Button("重置面板排序") {
                        settings.customFloatingOrderIDs.removeAll()
                        scanner.scanRunningMenuApps()
                    }
                    .controlSize(.small)
                }
                if !settings.hiddenFromDrawerIDs.isEmpty {
                    Button("恢复已忽略项 (\(settings.hiddenFromDrawerIDs.count))") {
                        settings.hiddenFromDrawerIDs.removeAll()
                        scanner.scanRunningMenuApps()
                    }
                    .controlSize(.small)
                }
                Button("刷新") {
                    MenuBarLayoutStore.shared.invalidateEntriesCache()
                    scanner.scanRunningMenuApps()
                }
                .controlSize(.small)
                Button("全部恢复到顶部栏") {
                    MenuBarLayoutStore.shared.restoreAllManagedItemsToNativeBar {
                        scanner.scanRunningMenuApps()
                    }
                }
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                GroupBox("顶部原生状态栏 · 常驻显示 (\(filteredShown.count))") {
                    List(filteredShown) { item in
                        HStack(spacing: 8) {
                            AllocatorItemIconView(item: item)
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            if item.isSystemItem {
                                Text("系统")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.blue.opacity(0.14), in: Capsule())
                            }
                            Spacer()
                            Button {
                                MenuBarLayoutStore.shared.setItemHiddenInFloatingBar(item.id, hidden: true) {
                                    scanner.scanRunningMenuApps()
                                }
                            } label: {
                                Label("收纳进面板", systemImage: "arrow.right.circle")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .listStyle(.plain)
                }

                GroupBox("下方多行浮动面板 · 已收纳 (\(filteredHidden.count))") {
                    List {
                        ForEach(filteredHidden) { item in
                            HStack(spacing: 6) {
                                AllocatorItemIconView(item: item)
                                Text(item.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                if item.isSystemItem {
                                    Text("系统")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.blue)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.14), in: Capsule())
                                }
                                Spacer()

                                Button {
                                    settings.moveFloatingItem(id: item.id, direction: -1, currentOrderedIDs: allHiddenOrderedIDs)
                                    scanner.scanRunningMenuApps()
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("向前排移动一位")

                                Button {
                                    settings.moveFloatingItem(id: item.id, direction: 1, currentOrderedIDs: allHiddenOrderedIDs)
                                    scanner.scanRunningMenuApps()
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("向后排移动一位")

                                Button {
                                    settings.togglePinned(item.id)
                                    scanner.scanRunningMenuApps()
                                } label: {
                                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                        .foregroundStyle(item.isPinned ? .orange : .secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("固定在第一排最前（置顶）")

                                Button {
                                    MenuBarLayoutStore.shared.setItemHiddenInFloatingBar(item.id, hidden: false) {
                                        scanner.scanRunningMenuApps()
                                    }
                                } label: {
                                    Label("回顶部", systemImage: "arrow.left.circle")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .onMove { indices, newOffset in
                            guard filter == .all else { return }
                            var ids = allHiddenOrderedIDs
                            ids.move(fromOffsets: indices, toOffset: newOffset)
                            settings.customFloatingOrderIDs = ids
                            scanner.scanRunningMenuApps()
                        }
                    }
                    .listStyle(.plain)
                }
            }
        }
        .padding(4)
    }
}

private struct AllocatorItemIconView: View {
    let item: MenuBarItemInfo

    var body: some View {
        if item.isTemplateIcon {
            Image(nsImage: item.icon)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 17, height: 17)
                .frame(width: 20, height: 20)
                .foregroundStyle(.primary)
        } else {
            Image(nsImage: item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 20, height: 20)
        }
    }
}

// MARK: - Tab 3: Appearance & Native Spacing

private struct AppearanceSpacingTab: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var spacing = SpacingController.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("顶部状态栏主图标样式") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("主控制图标样式：", selection: $settings.iconPreset) {
                            ForEach(ToggleIconPreset.allCases) { preset in
                                Label(preset.label, systemImage: preset.rawValue).tag(preset)
                            }
                        }

                        Text("提示：BarKeep 使用 macOS 原生状态栏图标排版，由系统自动流式对齐，绝不与其他图标重叠；按住 ⌘ Command 键左右拖动主图标即可自由调整它在状态栏中的位置，点击时多行浮动面板也会自动跟随在新位置正下方弹出。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("系统原生状态栏图标紧凑度优化") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("缩小顶部原生状态栏常驻图标之间的空白间距，让顶部常驻区更精致。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button("紧凑模式 (6 / 6)") {
                                spacing.applySpacing(spacing: 6, padding: 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("舒适模式 (8 / 8)") {
                                spacing.applySpacing(spacing: 8, padding: 8)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("超紧凑模式 (4 / 4)") {
                                spacing.applySpacing(spacing: 4, padding: 4)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()

                            Button("恢复 macOS 默认间距") {
                                spacing.resetToSystemDefault()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if let msg = spacing.statusMessage {
                            Text(msg)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                }
            }
            .padding(4)
        }
    }
}

// MARK: - Tab 4: Shortcuts & Permissions

private struct ShortcutsPermissionsTab: View {
    @ObservedObject private var scanner = StatusItemScanner.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("全局快捷键与手势") {
                    VStack(alignment: .leading, spacing: 10) {
                        shortcutRow(title: "在弹出处正下方展开 / 收起多行浮动面板", keys: "单击顶部主图标（或 ⌃⌥B）")
                        Divider()
                        shortcutRow(title: "在浮动面板内直接展开实时布局定制抽屉", keys: "点击面板右下角滑块图标（或右键菜单）")
                        Divider()
                        shortcutRow(title: "直接打开 BarKeep 配置页面", keys: "双击顶部主图标")
                        Divider()
                        shortcutRow(title: "打开浮动面板内某个应用的配置页面", keys: "双击面板内的对应图标")
                        Divider()
                        shortcutRow(title: "打开菜单栏图标快速搜索面板", keys: "⌃ Control + ⌥ Option + F")
                        Divider()
                        shortcutRow(title: "打开右键快捷管理菜单", keys: "右键点击顶部主图标或面板内图标")
                    }
                    .padding(8)
                }

                GroupBox("可选辅助功能权限（让纯菜单类隐藏工具点击时自动展开下拉菜单）") {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: scanner.hasAccessibility ? "checkmark.shield.fill" : "hand.raised.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(scanner.hasAccessibility ? .green : .orange)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(scanner.hasAccessibility ? "辅助功能权限：已开启" : "辅助功能权限：未开启（推荐开启）")
                                .font(.system(size: 13, weight: .semibold))
                            Text("对于自带窗口的应用（如 Claude、PicGo、QQ、Moom、Ollama 等），免权限点击即可直接打开窗口；对于仅有状态栏菜单的小工具（如 Tailscale、Stats、MarketBar），BarKeep 点击时会瞬时将其唤醒到顶部栏并自动点击展开菜单，用完自动重新隐藏。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button(scanner.hasAccessibility ? "刷新状态" : "前往授权") {
                            if scanner.hasAccessibility {
                                scanner.refreshPermissions()
                            } else {
                                scanner.requestAccessibilityPermission()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(8)
                }
            }
            .padding(4)
        }
    }

    private func shortcutRow(title: String, keys: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
            Spacer()
            Text(keys)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

// MARK: - Tab 5: About BarKeep & Multi-Display Runtime Diagnostics

private struct AboutBarKeepTab: View {
    @ObservedObject private var scanner = StatusItemScanner.shared
    @State private var copiedFeedback: Bool = false
    @State private var resyncedFeedback: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header Hero Card
                GroupBox {
                    HStack(spacing: 16) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text("BarKeep")
                                    .font(.system(size: 20, weight: .bold))
                                Text("v\(AppBuildInfo.version)")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor, in: Capsule())
                                Text("Build \(AppBuildInfo.buildNumber)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            Text("原生轻量、零闪烁、多屏完美同步的现代 macOS 菜单栏多行收纳工具")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 10) {
                                Button {
                                    let text = AppBuildInfo.diagnosticReport(
                                        shownCount: scanner.shownItems.count,
                                        hiddenCount: scanner.hiddenItems.count
                                    )
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(text, forType: .string)
                                    copiedFeedback = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                        copiedFeedback = false
                                    }
                                } label: {
                                    Label(copiedFeedback ? "已复制版本与诊断信息" : "复制版本与诊断信息", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                }
                                .controlSize(.small)

                                Button {
                                    if let url = URL(string: AppBuildInfo.githubURLString) {
                                        NSWorkspace.shared.open(url)
                                    }
                                } label: {
                                    Label("访问 GitHub 开源主页", systemImage: "link")
                                }
                                .controlSize(.small)
                            }
                            .padding(.top, 2)
                        }

                        Spacer()
                    }
                    .padding(8)
                }

                // Running Process & Version Details
                GroupBox("当前运行实例与版本详情") {
                    VStack(alignment: .leading, spacing: 8) {
                        infoRow(label: "软件版本 / 构建号", value: "\(AppBuildInfo.fullVersionLabel) · 发布日期 \(AppBuildInfo.buildDate)")
                        Divider()
                        infoRow(label: "Bundle Identifier", value: AppBuildInfo.bundleIdentifier)
                        Divider()
                        HStack {
                            Text("当前运行程序路径")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: 135, alignment: .leading)
                            Text(AppBuildInfo.runningBundlePath)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("在访达中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: AppBuildInfo.runningBundlePath)])
                            }
                            .controlSize(.mini)
                        }
                        Divider()
                        infoRow(label: "进程 PID / 启动时间", value: "PID \(AppBuildInfo.processID) · 本次启动于 \(AppBuildInfo.launchTimeFormatted)")
                        Divider()
                        infoRow(label: "操作系统与芯片架构", value: AppBuildInfo.osAndArchDescription)
                    }
                    .padding(8)
                }

                // Live Multi-Monitor Diagnostics
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("多显示器连接状态与跨屏同步诊断 (\(AppBuildInfo.connectedScreens.count) 台显示器)", systemImage: "display.2")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button(resyncedFeedback ? "✓ 已同步所有屏幕" : "立即强制同步所有屏幕显隐") {
                                MenuBarLayoutStore.shared.invalidateEntriesCache()
                                MenuBarLayoutStore.shared.applyLiveVisibilityAssertion()
                                scanner.scanRunningMenuApps()
                                resyncedFeedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    resyncedFeedback = false
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        ForEach(AppBuildInfo.connectedScreens) { scr in
                            HStack(spacing: 8) {
                                Image(systemName: scr.hasNotch ? "laptopcomputer" : "display")
                                    .foregroundStyle(Color.accentColor)
                                Text("屏幕 \(scr.index)：\(scr.name)")
                                    .font(.system(size: 12, weight: .medium))
                                Text(scr.hasNotch ? "刘海屏" : "无刘海屏")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(scr.hasNotch ? .orange : .blue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background((scr.hasNotch ? Color.orange : Color.blue).opacity(0.14), in: Capsule())
                                Spacer()
                                Text("分辨率 \(scr.resolution) · 坐标 \(scr.origin) · 顶栏高 \(scr.menuBarHeight)pt")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(8)
                }

                // Changelog
                GroupBox("版本更新日志 (Changelog)") {
                    VStack(alignment: .leading, spacing: 8) {
                        changelogItem(
                            version: "v1.2.0 (2026-12-16)",
                            highlights: "全新无私有权限依赖的 cfprefsd 实时 KVO 跨屏显隐引擎（彻底解决外接无刘海大屏上已收纳图标仍显示在原生顶栏的问题，零闪烁、免重启 MenuBarAgent）；全手势支持外接显示器与上下叠放屏幕就地弹出与热插拔同步；新增「关于」与版本诊断页。"
                        )
                        Divider()
                        changelogItem(
                            version: "v1.1.0 (2026-12-12)",
                            highlights: "升级为紧贴点击图标正下方的多行紧凑网格 / 多行图文卡片面板，内置所见即所得实时定制抽屉与第一排图标自定义排序。"
                        )
                        Divider()
                        changelogItem(
                            version: "v1.0.0",
                            highlights: "初始版本发布：原生 NSStatusItem 零重叠排版、支持第三方应用与 macOS 系统图标管理、Spotlight 风格菜单栏搜索 (⌃⌥F) 与系统间距调节。"
                        )
                    }
                    .padding(8)
                }
            }
            .padding(4)
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 135, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
            Spacer()
        }
    }

    private func changelogItem(version: String, highlights: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(version)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
            Text(highlights)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}
