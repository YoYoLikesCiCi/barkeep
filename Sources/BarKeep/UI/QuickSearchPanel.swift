import SwiftUI
import AppKit

@MainActor
final class QuickSearchController {
    static let shared = QuickSearchController()

    private var panel: KeyableFloatingPanel?

    private init() {}

    func toggle() {
        if let p = panel, p.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        StatusItemScanner.shared.scanRunningMenuApps()
        if panel == nil {
            let root = QuickSearchView(onClose: { [weak self] in self?.hide() })
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(x: 0, y: 0, width: 480, height: 340)

            let p = KeyableFloatingPanel(
                contentRect: host.frame,
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.contentView = host
            self.panel = p
        }

        guard let panel = panel else { return }
        let screen = ScreenBarGeometry.screen(containing: NSEvent.mouseLocation)
        let x = round(screen.frame.midX - 240)
        let y = round(screen.visibleFrame.maxY - 380)
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

struct QuickSearchView: View {
    @ObservedObject private var scanner = StatusItemScanner.shared
    @ObservedObject private var manager = MenuBarManager.shared

    let onClose: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    private var results: [MenuBarItemInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scanner.allItems }
        return scanner.allItems.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("搜索菜单栏图标与应用（回车立即打开，Esc 关闭）...", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isSearchFocused)
                    .onSubmit {
                        triggerSelected()
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Text("⌃⌥F")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(14)

            Divider()

            if results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "menubar.arrow.up.rectangle")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text("没有找到匹配的菜单栏应用")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    selectedIndex = idx
                                    triggerSelected()
                                } label: {
                                    HStack(spacing: 10) {
                                        if item.isTemplateIcon {
                                            Image(nsImage: item.icon)
                                                .renderingMode(.template)
                                                .resizable()
                                                .aspectRatio(contentMode: .fit)
                                                .frame(width: 19, height: 19)
                                                .frame(width: 24, height: 24)
                                                .foregroundStyle(.primary)
                                        } else {
                                            Image(nsImage: item.icon)
                                                .resizable()
                                                .frame(width: 24, height: 24)
                                        }

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(.primary)
                                            Text(item.isHiddenInFloatingBar ? "位于下方浮动状态栏" : "位于顶部常驻状态栏")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        if idx == selectedIndex {
                                            Text("↵ 打开")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(idx == selectedIndex ? Color.accentColor.opacity(0.22) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 250)
                    .onChange(of: selectedIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 480)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
        )
        .onAppear {
            query = ""
            selectedIndex = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isSearchFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.upArrow) {
            if selectedIndex > 0 { selectedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if selectedIndex + 1 < results.count { selectedIndex += 1 }
            return .handled
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    private func triggerSelected() {
        guard results.indices.contains(selectedIndex) else { return }
        let chosen = results[selectedIndex]
        onClose()
        scanner.triggerItem(chosen)
    }
}
