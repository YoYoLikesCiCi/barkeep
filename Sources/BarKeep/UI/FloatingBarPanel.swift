import SwiftUI
import AppKit
import Combine

final class KeyableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingBarController: ObservableObject {
    static let shared = FloatingBarController()

    @Published private(set) var pointerOffsetFromLeft: CGFloat?
    @Published private(set) var showTopPointer: Bool = true
    @Published private(set) var maxStripContentWidth: CGFloat = 1200
    @Published var isCustomizingLayout: Bool = false {
        didSet {
            if isCustomizingLayout {
                cancelAutoHideTimer()
            } else if isVisible {
                resetAutoHideTimer()
            }
            DispatchQueue.main.async { [weak self] in
                self?.updatePanelFrame()
            }
        }
    }

    private var panel: KeyableFloatingPanel?
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var autoHideTimer: Timer?
    private var lastAnchorPoint: NSPoint?
    private var cancellables = Set<AnyCancellable>()

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private init() {
        AppSettings.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, self.isVisible else { return }
                DispatchQueue.main.async {
                    self.updatePanelFrame()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, self.isVisible else { return }
                self.lastAnchorPoint = MenuBarManager.shared.anchorPoint()
                self.updatePanelFrame()
            }
            .store(in: &cancellables)
    }

    func toggle(at anchorPoint: NSPoint? = nil) {
        if isVisible {
            hide()
        } else {
            show(at: anchorPoint)
        }
    }

    func showWithCustomizer(at anchorPoint: NSPoint? = nil) {
        show(at: anchorPoint, openCustomizer: true)
    }

    func show(at anchorPoint: NSPoint? = nil, openCustomizer: Bool = false) {
        lastAnchorPoint = anchorPoint ?? MenuBarManager.shared.primaryPillAnchorPoint ?? NSEvent.mouseLocation
        if openCustomizer {
            isCustomizingLayout = true
        }
        StatusItemScanner.shared.scanRunningMenuApps()

        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }

        updatePanelFrame()

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            MenuBarManager.shared.notifyFloatingBarStateChanged(isOpen: true)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
        }

        DispatchQueue.main.async { [weak self] in
            self?.updatePanelFrame()
        }

        installMonitors()
        resetAutoHideTimer()
    }

    func hide() {
        cancelAutoHideTimer()
        removeMonitors()
        if isCustomizingLayout {
            isCustomizingLayout = false
        }
        MenuBarManager.shared.notifyFloatingBarStateChanged(isOpen: false)
        guard let panel = panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    func updatePanelFrame() {
        guard let panel = panel else { return }
        let anchor = lastAnchorPoint ?? MenuBarManager.shared.primaryPillAnchorPoint ?? NSEvent.mouseLocation
        let geom = ScreenBarGeometry.geometry(containing: anchor)
        let screen = geom.screen
        let settings = AppSettings.shared

        let newMaxStrip = max(220, screen.frame.width - 160)
        if abs(maxStripContentWidth - newMaxStrip) > 1 {
            maxStripContentWidth = newMaxStrip
        }

        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? CGSize(width: 280, height: 96)

        let maxAllowedWidth = screen.frame.width - 16
        let width = max(140, min(maxAllowedWidth, fitting.width))
        let height = max(36, fitting.height)

        let desiredOriginX: CGFloat
        switch settings.floatingAnchorAlignment {
        case .centerBelowTrigger, .nearMouseCursor:
            desiredOriginX = round(anchor.x - width * 0.5)
        case .trailingBelowTrigger:
            desiredOriginX = round(anchor.x - width + 24)
        case .leadingBelowTrigger:
            desiredOriginX = round(anchor.x - 24)
        }

        let minOriginX = screen.frame.minX + 8
        let maxOriginX = max(minOriginX, screen.frame.maxX - width - 8)
        let originX = min(max(desiredOriginX, minOriginX), maxOriginX)

        let gap = CGFloat(settings.floatingBarGapFromTop)
        let originY: CGFloat
        var shouldShowTopPointer = true

        if settings.floatingAnchorAlignment == .nearMouseCursor && !geom.isPointInMenuBarZone(anchor) {
            let candidateBelow = round(anchor.y - height - 10)
            let minVisibleY = screen.visibleFrame.minY + 8
            if candidateBelow >= minVisibleY {
                originY = min(round(geom.floatingBarTopAnchorY - height - gap), candidateBelow)
                shouldShowTopPointer = true
            } else {
                originY = min(screen.visibleFrame.maxY - height - 8, round(anchor.y + 16))
                shouldShowTopPointer = false
            }
        } else {
            originY = round(geom.floatingBarTopAnchorY - height - gap)
            shouldShowTopPointer = true
        }

        if showTopPointer != shouldShowTopPointer {
            showTopPointer = shouldShowTopPointer
        }

        let rawRelX = anchor.x - originX
        let minCaretX = max(16, CGFloat(settings.floatingCornerRadius) + 6)
        if shouldShowTopPointer && rawRelX >= minCaretX && rawRelX <= width - minCaretX {
            if pointerOffsetFromLeft == nil || abs((pointerOffsetFromLeft ?? 0) - rawRelX) > 0.5 {
                pointerOffsetFromLeft = rawRelX
            }
        } else if pointerOffsetFromLeft != nil {
            pointerOffsetFromLeft = nil
        }

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    func resetAutoHideTimer() {
        cancelAutoHideTimer()
        guard !isCustomizingLayout else { return }
        let delay = AppSettings.shared.autoHideDelay
        guard delay > 0 else { return }

        autoHideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let panel = self.panel, panel.isVisible else { return }
                if self.isCustomizingLayout {
                    return
                }
                let mouse = NSEvent.mouseLocation
                if panel.frame.insetBy(dx: -8, dy: -8).contains(mouse) {
                    self.resetAutoHideTimer()
                } else {
                    self.hide()
                }
            }
        }
    }

    private func cancelAutoHideTimer() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
    }

    private func createPanel() {
        let rootView = FloatingStatusBarStripView(
            onDismiss: { [weak self] in self?.hide() },
            onItemsChanged: { [weak self] in
                DispatchQueue.main.async { self?.updatePanelFrame() }
            }
        )
        let hosting = NSHostingView(rootView: rootView)

        let p = KeyableFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = hosting

        NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification, object: p)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, self.isVisible else { return }
                DispatchQueue.main.async {
                    self.updatePanelFrame()
                }
            }
            .store(in: &cancellables)

        self.panel = p
    }

    private func installMonitors() {
        removeMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let panel = self.panel, panel.isVisible else { return }
                let mouse = NSEvent.mouseLocation
                if !panel.frame.contains(mouse) {
                    let inTopMenuBar = NSScreen.screens.contains { ScreenBarGeometry(screen: $0).isPointInMenuBarZone(mouse) }
                    if !inTopMenuBar {
                        self.hide()
                    }
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                self?.hide()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
        if let k = localKeyMonitor {
            NSEvent.removeMonitor(k)
            localKeyMonitor = nil
        }
    }
}

private struct TopPointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct FloatingStatusBarStripView: View {
    @ObservedObject private var controller = FloatingBarController.shared
    @ObservedObject private var scanner = StatusItemScanner.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var manager = MenuBarManager.shared

    let onDismiss: () -> Void
    let onItemsChanged: () -> Void

    @State private var hoveredItem: MenuBarItemInfo?

    private var displayedItems: [MenuBarItemInfo] {
        settings.showAllItemsInFloatingBar ? scanner.allItems : scanner.hiddenItems
    }

    private var orderedIDs: [String] {
        displayedItems.map(\.id)
    }

    private var cornerRadius: CGFloat {
        CGFloat(settings.floatingCornerRadius)
    }

    private var multiRowCardInnerWidth: CGFloat {
        let iconSize = CGFloat(settings.floatingBarIconSize)
        let spacing = CGFloat(settings.floatingCellSpacing)
        let labeled = (settings.floatingLayoutStyle == .labeledGrid)
        let cellWidth: CGFloat = labeled ? max(58, iconSize + 36) : (iconSize + 14)
        let targetCols = max(3, min(12, settings.floatingGridColumns))
        let sections = buildSections()
        let maxSectionCount = max(1, sections.map { $0.items.count }.max() ?? 1)
        let effectiveCols = displayedItems.isEmpty ? targetCols : min(targetCols, maxSectionCount)
        let rawGridWidth = displayedItems.isEmpty
            ? 236
            : (CGFloat(effectiveCols) * cellWidth + CGFloat(max(0, effectiveCols - 1)) * spacing)

        if controller.isCustomizingLayout {
            return max(rawGridWidth, 276)
        } else if settings.floatingShowBottomToolbar {
            return max(rawGridWidth, 224)
        } else {
            return rawGridWidth
        }
    }

    var body: some View {
        let fixedInnerW: CGFloat? = (settings.floatingLayoutStyle == .singleRow) ? nil : multiRowCardInnerWidth
        VStack(alignment: .leading, spacing: 0) {
            if controller.showTopPointer, let pointerX = controller.pointerOffsetFromLeft {
                TopPointerTriangle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 13, height: 6)
                    .overlay(
                        TopPointerTriangle()
                            .stroke(Color.primary.opacity(0.16), lineWidth: 0.6)
                    )
                    .offset(x: max(14, pointerX - 10.5), y: 0.6)
                    .zIndex(2)
            }

            VStack(alignment: .leading, spacing: 0) {
                switch settings.floatingLayoutStyle {
                case .compactGrid:
                    multiRowContentView(labeled: false, innerWidth: multiRowCardInnerWidth)
                case .labeledGrid:
                    multiRowContentView(labeled: true, innerWidth: multiRowCardInnerWidth)
                case .singleRow:
                    singleRowContentView()
                }

                if settings.floatingShowBottomToolbar && settings.floatingLayoutStyle != .singleRow {
                    Divider()
                        .frame(width: (fixedInnerW ?? 224) + 16)
                        .opacity(0.45)
                    compactFooterToolbar
                        .frame(width: (fixedInnerW ?? 224) + 16)
                } else if !settings.floatingShowBottomToolbar && controller.isCustomizingLayout {
                    Divider()
                        .frame(width: (fixedInnerW ?? 276) + 16)
                        .opacity(0.45)
                    compactFooterToolbar
                        .frame(width: (fixedInnerW ?? 276) + 16)
                }

                if controller.isCustomizingLayout {
                    Divider()
                        .frame(width: max((fixedInnerW ?? 276) + 16, 292))
                        .opacity(0.5)
                    InlineLayoutCustomizerView(
                        onClose: {
                            controller.isCustomizingLayout = false
                        }
                    )
                    .frame(width: fixedInnerW != nil ? (fixedInnerW! + 16) : 296)
                }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
            )
            .contextMenu {
                Button(controller.isCustomizingLayout ? "收起实时布局定制栏" : "实时定制多行布局与大小...") {
                    controller.isCustomizingLayout.toggle()
                }
                Button(settings.floatingShowBottomToolbar ? "隐藏面板底部工具栏（极简模式）" : "显示面板底部工具栏") {
                    settings.floatingShowBottomToolbar.toggle()
                }
                Divider()
                Button("管理顶部常驻 / 浮动面板图标...") {
                    onDismiss()
                    manager.onRequestOpenSettings?(1)
                }
                Button("打开完整设置页面...") {
                    onDismiss()
                    manager.onRequestOpenSettings?(0)
                }
                Button("关于 BarKeep (v\(AppBuildInfo.version))...") {
                    onDismiss()
                    manager.onRequestOpenSettings?(4)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .fixedSize()
        .onChange(of: displayedItems.count) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingLayoutStyle) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingGridColumns) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingMaxVisibleRows) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingBarIconSize) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingCellSpacing) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingGroupSystemItems) { _, _ in
            onItemsChanged()
        }
        .onChange(of: settings.floatingShowBottomToolbar) { _, _ in
            onItemsChanged()
        }
        .onChange(of: controller.isCustomizingLayout) { _, _ in
            onItemsChanged()
        }
    }

    // MARK: - Multi-Row Compact Grid & Labeled Card Grid

    @ViewBuilder
    private func multiRowContentView(labeled: Bool, innerWidth: CGFloat) -> some View {
        if displayedItems.isEmpty {
            emptyStateView
                .frame(width: innerWidth, alignment: .center)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
        } else {
            let iconSize = CGFloat(settings.floatingBarIconSize)
            let spacing = CGFloat(settings.floatingCellSpacing)
            let cellWidth: CGFloat = labeled ? max(58, iconSize + 36) : (iconSize + 14)
            let cellHeight: CGFloat = labeled ? (iconSize + 28) : (iconSize + 14)
            let targetCols = max(3, min(12, settings.floatingGridColumns))

            let sections = buildSections()
            let maxSectionCount = max(1, sections.map { $0.items.count }.max() ?? 1)
            let effectiveCols = min(targetCols, maxSectionCount)

            let totalRows = sections.reduce(0) { acc, sec in
                acc + Int(ceil(Double(sec.items.count) / Double(max(1, effectiveCols))))
            }
            let maxVisibleRows = max(2, min(10, settings.floatingMaxVisibleRows))
            let sectionHeadersHeight: CGFloat = sections.count > 1 ? CGFloat(sections.count) * 18.0 + 6.0 : 0
            let needsScroll = totalRows > maxVisibleRows
            let scrollHeight = CGFloat(maxVisibleRows) * cellHeight
                + CGFloat(max(0, maxVisibleRows - 1)) * spacing
                + min(sectionHeadersHeight, 22)

            let gridBody = VStack(alignment: .leading, spacing: sections.count > 1 ? 8 : spacing) {
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 4) {
                        if let title = section.headerTitle {
                            Text(title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 3)
                        }
                        let rows = Self.chunk(section.items, into: effectiveCols)
                        VStack(alignment: .leading, spacing: spacing) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowItems in
                                HStack(spacing: spacing) {
                                    ForEach(rowItems) { item in
                                        iconCell(
                                            for: item,
                                            iconSize: iconSize,
                                            cellWidth: cellWidth,
                                            cellHeight: cellHeight,
                                            labeled: labeled
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: innerWidth, alignment: .leading)

            Group {
                if needsScroll {
                    ScrollView(.vertical, showsIndicators: true) {
                        gridBody
                    }
                    .frame(width: innerWidth, height: scrollHeight)
                } else {
                    gridBody
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        }
    }

    private struct GridSection {
        let title: String
        let headerTitle: String?
        let items: [MenuBarItemInfo]
    }

    private func buildSections() -> [GridSection] {
        guard settings.floatingGroupSystemItems else {
            return [GridSection(title: "all", headerTitle: nil, items: displayedItems)]
        }
        let apps = displayedItems.filter { !$0.isSystemItem }
        let sys = displayedItems.filter { $0.isSystemItem }
        if apps.isEmpty || sys.isEmpty {
            return [GridSection(title: "all", headerTitle: nil, items: displayedItems)]
        }
        return [
            GridSection(title: "apps", headerTitle: "常驻应用 (\(apps.count))", items: apps),
            GridSection(title: "sys", headerTitle: "系统控制 (\(sys.count))", items: sys)
        ]
    }

    private static func chunk<T>(_ array: [T], into size: Int) -> [[T]] {
        let step = max(1, size)
        return stride(from: 0, to: array.count, by: step).map {
            Array(array[$0 ..< min($0 + step, array.count)])
        }
    }

    // MARK: - Classic Single-Row Strip

    @ViewBuilder
    private func singleRowContentView() -> some View {
        HStack(spacing: 3) {
            if displayedItems.isEmpty {
                emptyStateView
                    .padding(.horizontal, 6)
            } else {
                let iconSize = CGFloat(settings.floatingBarIconSize)
                let spacing = CGFloat(max(2, min(12, settings.floatingCellSpacing)))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        ForEach(displayedItems) { item in
                            iconCell(
                                for: item,
                                iconSize: iconSize,
                                cellWidth: iconSize + 10,
                                cellHeight: iconSize + 8,
                                labeled: false
                            )
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxWidth: controller.maxStripContentWidth)
                .fixedSize(horizontal: true, vertical: false)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 1, height: 16)
                .padding(.horizontal, 3)

            quickActionButtons
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }

    private var emptyStateView: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("暂无隐藏图标 · 点击 ⇅ 选择要收纳的图标")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(height: 28)
    }

    // MARK: - Footer Toolbar & Quick Action Buttons

    private var compactFooterToolbar: some View {
        HStack(spacing: 4) {
            if let hovered = hoveredItem {
                Text(hovered.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("已收纳 \(displayedItems.count) 项 · 单击打开 / 双击设置")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            quickActionButtons
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var quickActionButtons: some View {
        if !scanner.hasAccessibility {
            Button {
                onDismiss()
                scanner.requestAccessibilityPermission()
            } label: {
                Image(systemName: "bolt.shield")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("授权「辅助功能」以支持纯菜单类图标展开与自动打开应用偏好设置")
        }

        Button {
            controller.isCustomizingLayout.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(controller.isCustomizingLayout ? Color.accentColor : Color.secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(controller.isCustomizingLayout ? Color.accentColor.opacity(0.15) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("实时定制多行布局、每行个数、图标尺寸与对齐方式")

        Button {
            onDismiss()
            manager.onRequestOpenSettings?(1)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("管理顶部常驻 / 下方浮动面板图标与排序")

        Button {
            onDismiss()
            manager.onRequestOpenSearch?()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("快速搜索菜单栏图标 (⌃⌥F)")

        Button {
            onDismiss()
            manager.onRequestOpenSettings?(0)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("BarKeep 完整配置页面（双击顶部图标亦可直接打开）")
    }

    // MARK: - Cell Builder

    private func iconCell(
        for item: MenuBarItemInfo,
        iconSize: CGFloat,
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        labeled: Bool
    ) -> some View {
        FloatingBarIconButton(
            item: item,
            iconSize: iconSize,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            showLabel: labeled,
            isHovered: hoveredItem?.id == item.id,
            isCustomizingLayout: controller.isCustomizingLayout,
            onSingleClick: {
                onDismiss()
                scanner.triggerItem(item)
            },
            onDoubleClick: {
                onDismiss()
                scanner.openAppSettings(item)
            },
            onToggleHiddenState: {
                MenuBarLayoutStore.shared.setItemHiddenInFloatingBar(
                    item.id,
                    hidden: !item.isHiddenInFloatingBar
                ) {
                    scanner.scanRunningMenuApps()
                    onItemsChanged()
                }
            },
            onPinToggle: {
                settings.togglePinned(item.id)
                scanner.scanRunningMenuApps()
            },
            onMoveToFront: {
                settings.moveFloatingItemToFront(id: item.id, currentOrderedIDs: orderedIDs)
                scanner.scanRunningMenuApps()
            },
            onMoveStep: { delta in
                settings.moveFloatingItem(id: item.id, direction: delta, currentOrderedIDs: orderedIDs)
                scanner.scanRunningMenuApps()
            },
            onToggleCustomizer: {
                controller.isCustomizingLayout.toggle()
            },
            onIgnoreFromBar: {
                settings.hiddenFromDrawerIDs.insert(item.id)
                scanner.scanRunningMenuApps()
                onItemsChanged()
            }
        )
        .onHover { inside in
            if inside {
                hoveredItem = item
                FloatingBarController.shared.resetAutoHideTimer()
            } else if hoveredItem?.id == item.id {
                hoveredItem = nil
            }
        }
    }
}

// MARK: - Inline Live Layout Customizer Drawer

private struct InlineLayoutCustomizerView: View {
    @ObservedObject private var settings = AppSettings.shared
    let onClose: () -> Void

    private var columnsBinding: Binding<Double> {
        Binding(
            get: { Double(settings.floatingGridColumns) },
            set: { settings.floatingGridColumns = Int($0.rounded()) }
        )
    }

    private var maxRowsBinding: Binding<Double> {
        Binding(
            get: { Double(settings.floatingMaxVisibleRows) },
            set: { settings.floatingMaxVisibleRows = Int($0.rounded()) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("浮动面板实时定制", systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button("恢复默认") {
                    settings.resetFloatingLayoutDefaults()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            // Layout Mode Segmented Buttons
            HStack(spacing: 5) {
                ForEach(FloatingLayoutStyle.allCases) { style in
                    let selected = settings.floatingLayoutStyle == style
                    Button {
                        settings.floatingLayoutStyle = style
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: style.iconName)
                                .font(.system(size: 10))
                            Text(style.shortLabel)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if settings.floatingLayoutStyle != .singleRow {
                HStack(spacing: 6) {
                    Text("每行个数")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    Slider(value: columnsBinding, in: 3...12, step: 1)
                        .controlSize(.small)
                    Text("\(settings.floatingGridColumns) 列")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(width: 36, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Text("最大行数")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    Slider(value: maxRowsBinding, in: 2...10, step: 1)
                        .controlSize(.small)
                    Text("\(settings.floatingMaxVisibleRows) 行")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(width: 36, alignment: .trailing)
                }
            }

            HStack(spacing: 6) {
                Text("图标尺寸")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
                Slider(value: $settings.floatingBarIconSize, in: 16...32, step: 1)
                    .controlSize(.small)
                Text("\(Int(settings.floatingBarIconSize))px")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(spacing: 6) {
                Text("行列间距")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
                Slider(value: $settings.floatingCellSpacing, in: 2...16, step: 1)
                    .controlSize(.small)
                Text("\(Int(settings.floatingCellSpacing))pt")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(spacing: 6) {
                Text("弹出对齐")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
                HStack(spacing: 4) {
                    ForEach(FloatingAnchorAlignment.allCases) { align in
                        let selected = settings.floatingAnchorAlignment == align
                        Button {
                            settings.floatingAnchorAlignment = align
                        } label: {
                            Text(align.shortLabel)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 12) {
                if settings.floatingLayoutStyle != .singleRow {
                    Toggle("应用/系统分区", isOn: $settings.floatingGroupSystemItems)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 10.5))
                }
                Toggle("显示底部工具栏", isOn: $settings.floatingShowBottomToolbar)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10.5))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(minWidth: 274)
    }
}

// MARK: - Individual Grid / Strip Icon Cell

private struct FloatingBarIconButton: View {
    let item: MenuBarItemInfo
    let iconSize: CGFloat
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let showLabel: Bool
    let isHovered: Bool
    let isCustomizingLayout: Bool
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onToggleHiddenState: () -> Void
    let onPinToggle: () -> Void
    let onMoveToFront: () -> Void
    let onMoveStep: (Int) -> Void
    let onToggleCustomizer: () -> Void
    let onIgnoreFromBar: () -> Void

    @State private var pendingTapWork: DispatchWorkItem?
    @State private var lastTapUptime: TimeInterval = 0

    private var shortTitle: String {
        if let parenIdx = item.name.firstIndex(of: "(") {
            let trimmed = item.name[..<parenIdx].trimmingCharacters(in: .whitespaces)
            if let slashIdx = trimmed.firstIndex(of: "/") {
                return trimmed[..<slashIdx].trimmingCharacters(in: .whitespaces)
            }
            if !trimmed.isEmpty { return trimmed }
        }
        return item.name
    }

    var body: some View {
        Button {
            let now = ProcessInfo.processInfo.systemUptime
            let clickCount = NSApp.currentEvent?.clickCount ?? 1
            if clickCount >= 2 || (now - lastTapUptime) < 0.28 {
                pendingTapWork?.cancel()
                pendingTapWork = nil
                lastTapUptime = 0
                onDoubleClick()
            } else {
                lastTapUptime = now
                pendingTapWork?.cancel()
                let work = DispatchWorkItem {
                    pendingTapWork = nil
                    onSingleClick()
                }
                pendingTapWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: showLabel ? 3 : 0) {
                    if item.isTemplateIcon {
                        Image(nsImage: item.icon)
                            .renderingMode(.template)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: max(12, iconSize - 3), height: max(12, iconSize - 3))
                            .frame(width: iconSize, height: iconSize)
                            .foregroundStyle(.primary)
                    } else {
                        Image(nsImage: item.icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: iconSize, height: iconSize)
                    }

                    if showLabel {
                        Text(shortTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: cellWidth - 6)
                    }
                }
                .frame(width: cellWidth, height: cellHeight)
                .background(
                    RoundedRectangle(cornerRadius: showLabel ? 8 : 7, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.14) : Color.primary.opacity(showLabel ? 0.04 : 0.0))
                )

                if item.isPinned {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 4.5, height: 4.5)
                        .padding(3.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(item.name)（单击打开 · 双击打开配置页 · 右键排序/更多）")
        .contextMenu {
            Button("打开「\(item.name)」") {
                onSingleClick()
            }
            Button("打开「\(item.name)」的配置页面 (⌘,)") {
                onDoubleClick()
            }
            Divider()
            Button("移到第一排首位（最靠近点击处）") {
                onMoveToFront()
            }
            Button("向前移动一位 (←)") {
                onMoveStep(-1)
            }
            Button("向后移动一位 (→)") {
                onMoveStep(1)
            }
            Button(item.isPinned ? "取消在面板置顶" : "固定在面板最前排（置顶）") {
                onPinToggle()
            }
            Divider()
            Button(item.isHiddenInFloatingBar ? "恢复到顶部原生状态栏常驻" : "从顶部状态栏隐藏并收入浮动面板") {
                onToggleHiddenState()
            }
            Button(isCustomizingLayout ? "收起实时布局定制栏" : "实时定制多行布局与大小...") {
                onToggleCustomizer()
            }
            Divider()
            Button("从浮动面板忽略此项") {
                onIgnoreFromBar()
            }
        }
    }
}
