import Foundation
import AppKit

enum AppBuildInfo {
    static let fallbackVersion = "1.2.0"
    static let fallbackBuild = "20261216.2"
    static let buildDate = "2026-12-16"
    static let githubURLString = "https://github.com/YoYoLikesCiCi/barkeep"
    static let launchDate = Date()

    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? fallbackVersion
    }

    static var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? fallbackBuild
    }

    static var fullVersionLabel: String {
        "v\(version) (Build \(buildNumber))"
    }

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "io.github.yoyolikescici.barkeep"
    }

    static var runningBundlePath: String {
        let bundlePath = Bundle.main.bundlePath
        if bundlePath.hasSuffix(".app") {
            return bundlePath
        }
        return Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? bundlePath
    }

    static var processID: Int32 {
        ProcessInfo.processInfo.processIdentifier
    }

    static var launchTimeFormatted: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: launchDate)
    }

    static var osAndArchDescription: String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "Apple Silicon (arm64)"
        #elseif arch(x86_64)
        let arch = "Intel (x86_64)"
        #else
        let arch = "macOS Native"
        #endif
        return "macOS \(os) · \(arch)"
    }

    struct ConnectedScreenInfo: Identifiable {
        let id: String
        let index: Int
        let name: String
        let resolution: String
        let origin: String
        let hasNotch: Bool
        let menuBarHeight: Int
    }

    @MainActor
    static var connectedScreens: [ConnectedScreenInfo] {
        NSScreen.screens.enumerated().map { idx, screen in
            let geom = ScreenBarGeometry(screen: screen)
            let f = screen.frame
            return ConnectedScreenInfo(
                id: "\(geom.displayID)-\(idx)",
                index: idx + 1,
                name: screen.localizedName,
                resolution: "\(Int(f.width)) × \(Int(f.height))",
                origin: "(\(Int(f.minX)), \(Int(f.minY)))",
                hasNotch: geom.hasNotch,
                menuBarHeight: Int(geom.menuBarHeight.rounded())
            )
        }
    }

    @MainActor
    static func diagnosticReport(shownCount: Int, hiddenCount: Int) -> String {
        var lines: [String] = [
            "BarKeep \(fullVersionLabel)",
            "Bundle ID: \(bundleIdentifier)",
            "运行路径: \(runningBundlePath)",
            "进程 PID: \(processID) (启动于 \(launchTimeFormatted))",
            "系统环境: \(osAndArchDescription)",
            "图标统计: 顶部常驻 \(shownCount) 个 / 已跨屏收纳隐藏 \(hiddenCount) 个",
            "显示器列表 (\(connectedScreens.count)):"
        ]
        for s in connectedScreens {
            lines.append("  - 屏幕 \(s.index): \(s.name) | \(s.resolution) @ \(s.origin) | \(s.hasNotch ? "刘海屏" : "标准无刘海屏") | 顶栏高 \(s.menuBarHeight)pt")
        }
        return lines.joined(separator: "\n")
    }
}
