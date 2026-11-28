import Foundation
import AppKit

@MainActor
final class SpacingController: ObservableObject {
    static let shared = SpacingController()

    @Published var itemSpacing: Int = 12
    @Published var selectionPadding: Int = 12
    @Published var isCustomSpacingActive: Bool = false
    @Published var statusMessage: String?

    private init() {
        reloadFromSystem()
    }

    func reloadFromSystem() {
        let spacing = readCurrentHostInt(key: "NSStatusItemSpacing")
        let padding = readCurrentHostInt(key: "NSStatusItemSelectionPadding")
        if let s = spacing {
            itemSpacing = s
            isCustomSpacingActive = true
        } else {
            itemSpacing = 12
            isCustomSpacingActive = (padding != nil)
        }
        if let p = padding {
            selectionPadding = p
        } else {
            selectionPadding = 12
        }
    }

    func applySpacing(spacing: Int, padding: Int) {
        itemSpacing = spacing
        selectionPadding = padding
        runDefaults(["-currentHost", "write", "-globalDomain", "NSStatusItemSpacing", "-int", "\(spacing)"])
        runDefaults(["-currentHost", "write", "-globalDomain", "NSStatusItemSelectionPadding", "-int", "\(padding)"])
        isCustomSpacingActive = true
        restartControlCenter()
        statusMessage = "已应用紧凑间距（间距 \(spacing) / 内边距 \(padding)），新启动或刷新的状态栏图标将立即生效。"
    }

    func resetToSystemDefault() {
        runDefaults(["-currentHost", "delete", "-globalDomain", "NSStatusItemSpacing"])
        runDefaults(["-currentHost", "delete", "-globalDomain", "NSStatusItemSelectionPadding"])
        isCustomSpacingActive = false
        itemSpacing = 12
        selectionPadding = 12
        restartControlCenter()
        statusMessage = "已恢复 macOS 默认菜单栏图标间距。"
    }

    private func readCurrentHostInt(key: String) -> Int? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["-currentHost", "read", "-globalDomain", key]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int(str)
        } catch {
            return nil
        }
    }

    private func runDefaults(_ args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    private func restartControlCenter() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        proc.arguments = ["ControlCenter"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }
}
