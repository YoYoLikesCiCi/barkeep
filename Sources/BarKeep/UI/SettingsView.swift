import SwiftUI
import AppKit

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = SettingsWindowController()

    @Published var selectedTab: Int = 0
    private var window: NSWindow?

    func show(tab: Int = 0) {
        selectedTab = tab
        StatusItemScanner.shared.scanRunningMenuApps()
        SpacingController.shared.reloadFromSystem()

        if window == nil {
            let contentView = SettingsRootView()
            let hosting = NSHostingController(rootView: contentView)
            let win = NSWindow(contentViewController: hosting)
            win.title = "BarKeep — 浮动状态栏管理设置"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.setContentSize(NSSize(width: 690, height: 540))
            win.center()
            win.isReleasedWhenClosed = false
            win.delegate = self
            self.window = win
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
                    Label("浮动状态栏", systemImage: "menubar.dock.rectangle")
                }
                .tag(0)

            IconAllocatorTab()
                .tabItem {
                    Label("图标显隐分配", systemImage: "arrow.up.arrow.down.square")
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
        }
        .padding(16)
        .frame(minWidth: 670, minHeight: 520)
    }
}

// MARK: - Tab 1: Floating Bar Settings & Quick Presets

private struct FloatingBarSettingsTab: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var scanner = StatusItemScanner.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("原生级隐藏 + 正下方浮动状态栏（双显示器完美同步）", systemImage: "sparkles")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Button("弹出浮动状态栏预览") {
                                FloatingBarController.shared.show()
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

                            Label("已从顶部隐藏并收入浮动栏：\(scanner.hiddenItems.count) 个", systemImage: "tray.and.arrow.down.fill")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }

                        Text("一键批量精简预设（按你当前从右到左的图标顺序保留最右侧常用图标，其余全部从原生状态栏彻底隐藏并放入下方浮动栏）：")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            if ScreenBarGeometry.anyScreenHasNotch {
                                Button("刘海屏专属（顶部仅留最右 3 个应用）") {
                                    MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 3, items: scanner.allItems) {
                                        scanner.scanRunningMenuApps()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            Button("极简（留最右 4 个应用）") {
                                MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 4, items: scanner.allItems) {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)

                            Button("适中（留最右 7 个应用）") {
                                MenuBarLayoutStore.shared.hideAllExceptRightmost(keepCount: 7, items: scanner.allItems) {
                                    scanner.scanRunningMenuApps()
                                }
                            }
                            .controlSize(.small)

                            Button("宽松（留最右 11 个应用）") {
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

                GroupBox("浮动状态栏位置、尺寸与交互") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("浮动栏距离顶部原生状态栏间距：")
                                .frame(width: 220, alignment: .leading)
                            Slider(value: $settings.floatingBarGapFromTop, in: 1...18, step: 1) { _ in
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            Text("\(Int(settings.floatingBarGapFromTop)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 55, alignment: .trailing)
                        }

                        HStack {
                            Text("浮动栏内部图标尺寸：")
                                .frame(width: 220, alignment: .leading)
                            Slider(value: $settings.floatingBarIconSize, in: 16...26, step: 1) { _ in
                                FloatingBarController.shared.updatePanelFrame()
                            }
                            Text("\(Int(settings.floatingBarIconSize)) px")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 55, alignment: .trailing)
                        }

                        HStack {
                            Text("无操作自动收起浮动栏延迟：")
                                .frame(width: 220, alignment: .leading)
                            Slider(value: $settings.autoHideDelay, in: 0...30, step: 1)
                            Text(settings.autoHideDelay == 0 ? "不自动收起" : "\(Int(settings.autoHideDelay)) 秒")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 75, alignment: .trailing)
                        }

                        Divider()

                        Toggle("鼠标移到屏幕右上角状态栏区域时自动弹出浮动状态栏（悬停即出）", isOn: $settings.expandOnHover)
                        Toggle("在主开关图标上滑动滚轮 / 双指轻扫切换弹出与收起", isOn: $settings.scrollToToggle)
                        Toggle("在浮动状态栏中也同时展示顶部常驻图标", isOn: $settings.showAllItemsInFloatingBar)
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

// MARK: - Tab 2: Visual Icon Allocator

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("精细管理每个应用及 macOS 系统图标的显隐位置")
                        .font(.system(size: 13, weight: .semibold))
                    Text("支持第三方应用与系统原生图标（Wi-Fi、蓝牙、声音、输入法、电池、密码、天气等）零闪烁收纳。")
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
                                Label("隐藏进浮动栏", systemImage: "arrow.right.circle")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .listStyle(.plain)
                }

                GroupBox("下方浮动状态栏 · 已从顶部隐藏 (\(filteredHidden.count))") {
                    List(filteredHidden) { item in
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
                                settings.togglePinned(item.id)
                                scanner.scanRunningMenuApps()
                            } label: {
                                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                    .foregroundStyle(item.isPinned ? .orange : .secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("在浮动状态栏中靠左置顶")

                            Button {
                                MenuBarLayoutStore.shared.setItemHiddenInFloatingBar(item.id, hidden: false) {
                                    scanner.scanRunningMenuApps()
                                }
                            } label: {
                                Label("恢复到顶部", systemImage: "arrow.left.circle")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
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
                GroupBox("顶部主开关图标样式与位置（也可直接在顶部状态栏按住图标左右拖动！）") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("主控制图标样式：", selection: $settings.iconPreset) {
                            ForEach(ToggleIconPreset.allCases) { preset in
                                Label(preset.label, systemImage: preset.rawValue).tag(preset)
                            }
                        }

                        HStack {
                            let isCurrentNotched = MenuBarManager.shared.currentMenuBarScreen.map { ScreenBarGeometry(screen: $0).hasNotch } ?? false
                            Text(isCurrentNotched ? "刘海屏图标距右距离：" : "标准屏图标距右距离：")
                            Slider(value: Binding(
                                get: { isCurrentNotched ? settings.pillOffsetNotched : settings.pillOffsetStandard },
                                set: { newVal in
                                    if isCurrentNotched {
                                        settings.useCustomPillNotched = true
                                        settings.pillOffsetNotched = newVal
                                    } else {
                                        settings.useCustomPillStandard = true
                                        settings.pillOffsetStandard = newVal
                                    }
                                    MenuBarManager.shared.repositionAllPills()
                                }
                            ), in: 60...1500, step: 10)
                            Text("\(Int(isCurrentNotched ? settings.pillOffsetNotched : settings.pillOffsetStandard)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                            Button("自动避让对齐") {
                                MenuBarManager.shared.resetPillToAutoPositionForCurrentScreen()
                            }
                            .controlSize(.small)
                        }
                        Text("提示：有刘海屏与无刘海屏的位置独立记忆互不干扰；拖动经过摄像头刘海区域时会自动磁吸跨过刘海，绝不被遮挡。")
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
                GroupBox("全局快捷键") {
                    VStack(alignment: .leading, spacing: 10) {
                        shortcutRow(title: "在鼠标点击位置正下方弹出 / 收起浮动状态栏", keys: "单击顶部主图标（或 ⌃⌥B）")
                        Divider()
                        shortcutRow(title: "直接打开 BarKeep 配置页面", keys: "双击顶部主图标")
                        Divider()
                        shortcutRow(title: "打开浮动栏内某个第三方应用的配置页面", keys: "双击浮动栏内的对应应用图标")
                        Divider()
                        shortcutRow(title: "打开菜单栏图标快速搜索面板", keys: "⌃ Control + ⌥ Option + F")
                        Divider()
                        shortcutRow(title: "打开右键快捷管理菜单", keys: "右键点击顶部主图标")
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
