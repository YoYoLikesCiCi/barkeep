import Foundation
import AppKit
import ApplicationServices

struct MenuBarItemInfo: Identifiable, Hashable {
    let id: String                  // Canonical ID: bundleID or "system:<0..8>"
    let pid: pid_t
    let bundleIdentifier: String
    let name: String
    let badgeLabel: String?
    let icon: NSImage
    let isTemplateIcon: Bool        // True for monochrome SF Symbol system icons so dark/light mode tints natively
    let isSystemItem: Bool          // True for macOS built-in system status bar items
    let settingsURLString: String?  // Deep link to System Settings pane when double-clicked
    let launchAppPath: String?      // Optional system app path (e.g. Weather.app, Passwords.app)
    let preferredPosition: Double
    let isHiddenInFloatingBar: Bool
    let isPinned: Bool

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: MenuBarItemInfo, rhs: MenuBarItemInfo) -> Bool {
        lhs.id == rhs.id
    }
}

struct SystemStatusItemSpec {
    let id: String                  // "system:0" .. "system:8" or system bundle ID
    let assessmentEnumIndex: Int?   // 0..8 for MBSystemItemIdentifier, nil for bundle-backed system extras
    let associatedBundles: [String] // Bundle IDs to omit when hidden (for bundle-backed system extras)
    let name: String
    let sfSymbol: String
    let appBundleIconPath: String?
    let settingsURL: String
    let launchAppPath: String?
    let moduleKeyInAgent: String?   // Key in TrailingItemPreferredPositions e.g. "module:WiFi"
    let visibleCCKey: String?       // Key in com.apple.controlcenter e.g. "NSStatusItem VisibleCC WiFi"
    let groupShowKey: String?       // Key in group.com.apple.controlcenter e.g. "showWeather", "showTimeMachine"
    let defaultPosition: Double

    init(
        id: String,
        assessmentEnumIndex: Int?,
        associatedBundles: [String],
        name: String,
        sfSymbol: String,
        appBundleIconPath: String?,
        settingsURL: String,
        launchAppPath: String?,
        moduleKeyInAgent: String?,
        visibleCCKey: String?,
        groupShowKey: String? = nil,
        defaultPosition: Double
    ) {
        self.id = id
        self.assessmentEnumIndex = assessmentEnumIndex
        self.associatedBundles = associatedBundles
        self.name = name
        self.sfSymbol = sfSymbol
        self.appBundleIconPath = appBundleIconPath
        self.settingsURL = settingsURL
        self.launchAppPath = launchAppPath
        self.moduleKeyInAgent = moduleKeyInAgent
        self.visibleCCKey = visibleCCKey
        self.groupShowKey = groupShowKey
        self.defaultPosition = defaultPosition
    }
}

enum SystemMenuBarCatalog {
    static let allSpecs: [SystemStatusItemSpec] = [
        SystemStatusItemSpec(
            id: "system:6",
            assessmentEnumIndex: 6,
            associatedBundles: [],
            name: "Wi-Fi",
            sfSymbol: "wifi",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.wifi-settings-extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:WiFi",
            visibleCCKey: "NSStatusItem VisibleCC WiFi",
            defaultPosition: 151.5
        ),
        SystemStatusItemSpec(
            id: "system:1",
            assessmentEnumIndex: 1,
            associatedBundles: [],
            name: "蓝牙 (Bluetooth)",
            sfSymbol: "dot.radiowaves.left.and.right",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.BluetoothSettings",
            launchAppPath: nil,
            moduleKeyInAgent: "module:Bluetooth",
            visibleCCKey: "NSStatusItem VisibleCC Bluetooth",
            defaultPosition: 356.5
        ),
        SystemStatusItemSpec(
            id: "system:5",
            assessmentEnumIndex: 5,
            associatedBundles: [],
            name: "声音 / 音量 (Sound)",
            sfSymbol: "speaker.wave.2.fill",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Sound-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:Sound",
            visibleCCKey: "NSStatusItem VisibleCC Sound",
            defaultPosition: 242.5
        ),
        SystemStatusItemSpec(
            id: "com.apple.TextInputMenuAgent",
            assessmentEnumIndex: nil,
            associatedBundles: ["com.apple.TextInputMenuAgent"],
            name: "输入法 (Input Source)",
            sfSymbol: "character.book.closed.fill",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "status:com.apple.TextInputMenuAgent::Item-0",
            visibleCCKey: nil,
            defaultPosition: 316.0
        ),
        SystemStatusItemSpec(
            id: "system:0",
            assessmentEnumIndex: 0,
            associatedBundles: [],
            name: "电池 (Battery)",
            sfSymbol: "battery.100percent",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Battery-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:Battery",
            visibleCCKey: "NSStatusItem VisibleCC Battery",
            defaultPosition: 579.0
        ),
        SystemStatusItemSpec(
            id: "system:7",
            assessmentEnumIndex: 7,
            associatedBundles: [],
            name: "屏幕镜像 (Screen Mirroring)",
            sfSymbol: "rectangle.on.rectangle",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:ScreenMirroring",
            visibleCCKey: "NSStatusItem VisibleCC ScreenMirroring",
            defaultPosition: 422.0
        ),
        SystemStatusItemSpec(
            id: "system:3",
            assessmentEnumIndex: 3,
            associatedBundles: [],
            name: "显示器亮度 (Displays)",
            sfSymbol: "sun.max.fill",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Displays-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:Display",
            visibleCCKey: "NSStatusItem VisibleCC Display",
            defaultPosition: 1017.0
        ),
        SystemStatusItemSpec(
            id: "system:4",
            assessmentEnumIndex: 4,
            associatedBundles: [],
            name: "键盘亮度 (Keyboard)",
            sfSymbol: "light.max",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:KeyboardBrightness",
            visibleCCKey: "NSStatusItem VisibleCC KeyboardBrightness",
            defaultPosition: 1030.0
        ),
        SystemStatusItemSpec(
            id: "com.apple.Passwords",
            assessmentEnumIndex: nil,
            associatedBundles: ["com.apple.Passwords", "com.apple.Passwords.MenuBarExtra"],
            name: "密码 (Passwords)",
            sfSymbol: "key.fill",
            appBundleIconPath: "/System/Applications/Passwords.app",
            settingsURL: "x-apple.systempreferences:com.apple.Passwords-Settings.extension",
            launchAppPath: "/System/Applications/Passwords.app",
            moduleKeyInAgent: "status:com.apple.Passwords.MenuBarExtra::Item-0",
            visibleCCKey: nil,
            defaultPosition: 605.0
        ),
        SystemStatusItemSpec(
            id: "com.apple.weather.menu",
            assessmentEnumIndex: nil,
            associatedBundles: ["com.apple.weather.menu"],
            name: "天气 (Weather)",
            sfSymbol: "cloud.sun.fill",
            appBundleIconPath: "/System/Applications/Weather.app",
            settingsURL: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            launchAppPath: "/System/Applications/Weather.app",
            moduleKeyInAgent: "status:com.apple.weather.menu::Item-0",
            visibleCCKey: nil,
            groupShowKey: "showWeather",
            defaultPosition: 421.0
        ),
        SystemStatusItemSpec(
            id: "com.apple.systemuiserver",
            assessmentEnumIndex: nil,
            associatedBundles: ["com.apple.systemuiserver"],
            name: "时间机器 / Siri (SystemUI)",
            sfSymbol: "clock.arrow.circlepath",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "status:com.apple.systemuiserver::com.apple.menuextra.TimeMachine",
            visibleCCKey: nil,
            groupShowKey: "showTimeMachine",
            defaultPosition: 585.0
        ),
        SystemStatusItemSpec(
            id: "com.apple.SSMenuAgent",
            assessmentEnumIndex: nil,
            associatedBundles: ["com.apple.SSMenuAgent"],
            name: "屏幕共享 (Screen Sharing)",
            sfSymbol: "rectangle.inset.filled.and.person.filled",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Sharing-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "status:com.apple.SSMenuAgent::Item-0",
            visibleCCKey: nil,
            defaultPosition: 375.0
        ),
        SystemStatusItemSpec(
            id: "system:8",
            assessmentEnumIndex: 8,
            associatedBundles: [],
            name: "控制中心 (Control Center)",
            sfSymbol: "switch.2",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:BentoBox-0",
            visibleCCKey: "NSStatusItem VisibleCC BentoBox-0",
            defaultPosition: 87.5
        ),
        SystemStatusItemSpec(
            id: "system:2",
            assessmentEnumIndex: 2,
            associatedBundles: [],
            name: "时钟与日期 (Clock)",
            sfSymbol: "clock.fill",
            appBundleIconPath: nil,
            settingsURL: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension",
            launchAppPath: nil,
            moduleKeyInAgent: "module:Clock",
            visibleCCKey: "NSStatusItem VisibleCC Clock",
            defaultPosition: 0.0
        )
    ]

    static func spec(for id: String) -> SystemStatusItemSpec? {
        allSpecs.first { $0.id == id }
    }
}
