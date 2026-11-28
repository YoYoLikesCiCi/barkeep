import SwiftUI
import AppKit

final class KeyableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingBarController: ObservableObject {
    static let shared = FloatingBarController()

    @Published private(set) var pointerOffsetFromLeft: CGFloat?

    private var panel: KeyableFloatingPanel?
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var autoHideTimer: Timer?
    private var lastAnchorPoint: NSPoint?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private init() {}

    func toggle(at anchorPoint: NSPoint? = nil) {
        if isVisible {
            hide()
        } else {
            show(at: anchorPoint)
        }
    }

    func show(at anchorPoint: NSPoint? = nil) {
        lastAnchorPoint = anchorPoint ?? NSEvent.mouseLocation
        StatusItemScanner.shared.scanRunningMenuApps()

        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }

        updatePanelFrame()

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        MenuBarManager.shared.notifyFloatingBarStateChanged(isOpen: true)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            panel.animator().alphaValue = 1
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
        MenuBarManager.shared.notifyFloatingBarStateChanged(isOpen: false)
        guard let panel = panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    func updatePanelFrame() {
        guard let panel = panel else { return }
        let anchor = lastAnchorPoint ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(anchor, $0.frame, false) })
            ?? MenuBarManager.shared.currentMenuBarScreen
            ?? NSScreen.main
            ?? NSScreen.screens.first!
        let settings = AppSettings.shared

        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? CGSize(width: 420, height: 44)

        let maxAllowedWidth = screen.frame.width - 16
        let width = max(180, min(maxAllowedWidth, fitting.width))
        let height = max(36, fitting.height)

        // Center the floating bar horizontally directly underneath the clicked anchor X position!
        let desiredOriginX = round(anchor.x - width * 0.5)
        let minOriginX = screen.frame.minX + 8
        let maxOriginX = max(minOriginX, screen.frame.maxX - width - 8)
        let originX = min(max(desiredOriginX, minOriginX), maxOriginX)

        // Compute relative X of the click inside the floating bar for the subtle top pointer caret
        let rawRelX = anchor.x - originX
        if rawRelX >= 18 && rawRelX <= width - 18 {
            pointerOffsetFromLeft = rawRelX
        } else {
            pointerOffsetFromLeft = nil
        }

        let gap = CGFloat(settings.floatingBarGapFromTop)
        let originY = screen.visibleFrame.maxY - height - gap

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    func resetAutoHideTimer() {
        cancelAutoHideTimer()
        let delay = AppSettings.shared.autoHideDelay
        guard delay > 0 else { return }

        autoHideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let panel = self.panel, panel.isVisible else { return }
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
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 46),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = hosting
        self.panel = p
    }

    private func installMonitors() {
        removeMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let panel = self.panel, panel.isVisible else { return }
                let mouse = NSEvent.mouseLocation
                if !panel.frame.contains(mouse) {
                    let inTopMenuBar = NSScreen.screens.contains { s in
                        NSMouseInRect(mouse, s.frame, false) && mouse.y >= s.frame.maxY - 34
                    }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Subtle upward caret aligned directly to the user's click X coordinate
            if let pointerX = controller.pointerOffsetFromLeft {
                TopPointerTriangle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 12, height: 5)
                    .overlay(
                        TopPointerTriangle()
                            .stroke(Color.primary.opacity(0.16), lineWidth: 0.6)
                    )
                    .offset(x: max(14, pointerX - 10), y: 0.5)
                    .zIndex(2)
            }

            HStack(spacing: 3) {
                if displayedItems.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("暂无隐藏图标 · 点击右侧 ⇅ 选择要收纳的图标")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(displayedItems) { item in
                                FloatingBarIconButton(
                                    item: item,
                                    iconSize: CGFloat(settings.floatingBarIconSize),
                                    isHovered: hoveredItem?.id == item.id,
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
                                    onIgnoreFromBar: {
                                        settings.hiddenFromDrawerIDs.insert(item.id)
                                        scanner.scanRunningMenuApps()
                                        onItemsChanged()
                                    }
                                )
                                .onHover { inside in
                                    hoveredItem = inside ? item : nil
                                    if inside {
                                        FloatingBarController.shared.resetAutoHideTimer()
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .frame(maxWidth: (NSScreen.main?.frame.width ?? 1600) - 160)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(width: 1, height: 16)
                    .padding(.horizontal, 3)

                if !scanner.hasAccessibility {
                    Button {
                        onDismiss()
                        scanner.requestAccessibilityPermission()
                    } label: {
                        Image(systemName: "bolt.shield")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.orange)
                            .frame(width: 24, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("授权「辅助功能」以支持纯菜单类图标展开与自动打开应用偏好设置")
                }

                Button {
                    onDismiss()
                    manager.onRequestOpenSettings?(1)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("管理顶部常驻 / 下方浮动栏图标")

                Button {
                    onDismiss()
                    manager.onRequestOpenSearch?()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("快速搜索菜单栏图标 (⌃⌥F)")

                Button {
                    onDismiss()
                    manager.onRequestOpenSettings?(0)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("BarKeep 配置页面（双击顶部图标亦可直接打开）")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
            )

            if let hovered = hoveredItem {
                HStack {
                    Spacer()
                    Text("\(hovered.name)（单击打开 · 双击打开其配置页）")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                    Spacer()
                }
                .padding(.top, 3)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .fixedSize()
        .onChange(of: displayedItems.count) { _, _ in
            onItemsChanged()
        }
    }
}

private struct FloatingBarIconButton: View {
    let item: MenuBarItemInfo
    let iconSize: CGFloat
    let isHovered: Bool
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onToggleHiddenState: () -> Void
    let onPinToggle: () -> Void
    let onIgnoreFromBar: () -> Void

    @State private var pendingTapWork: DispatchWorkItem?
    @State private var lastTapUptime: TimeInterval = 0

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
            Group {
                if item.isTemplateIcon {
                    Image(nsImage: item.icon)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: iconSize - 3, height: iconSize - 3)
                        .foregroundStyle(.primary)
                } else {
                    Image(nsImage: item.icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: iconSize, height: iconSize)
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(item.name)（单击打开 · 双击打开配置页 · 右键更多）")
        .contextMenu {
            Button("打开「\(item.name)」") {
                onSingleClick()
            }
            Button("打开「\(item.name)」的配置页面 (⌘,)") {
                onDoubleClick()
            }
            Divider()
            Button(item.isHiddenInFloatingBar ? "恢复到顶部原生状态栏常驻" : "从顶部状态栏隐藏并收入浮动栏") {
                onToggleHiddenState()
            }
            Button(item.isPinned ? "取消在浮动栏置顶" : "在浮动栏靠左置顶") {
                onPinToggle()
            }
            Divider()
            Button("从浮动栏面板忽略此项") {
                onIgnoreFromBar()
            }
        }
    }
}
