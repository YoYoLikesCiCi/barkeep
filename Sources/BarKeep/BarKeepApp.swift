import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let manager = MenuBarManager.shared

        manager.onRequestToggleFloatingBar = { point in
            FloatingBarController.shared.toggle(at: point)
        }
        manager.onRequestShowFloatingBar = { point in
            FloatingBarController.shared.show(at: point)
        }
        manager.onRequestHideFloatingBar = {
            FloatingBarController.shared.hide()
        }
        manager.onRequestOpenSearch = {
            QuickSearchController.shared.toggle()
        }
        manager.onRequestOpenSettings = { tab in
            SettingsWindowController.shared.show(tab: tab)
        }

        manager.setup()

        let hotKeys = HotKeyManager.shared
        hotKeys.onToggleHidden = {
            FloatingBarController.shared.toggle(at: NSEvent.mouseLocation)
        }
        hotKeys.onToggleFloatingBar = {
            FloatingBarController.shared.toggle(at: NSEvent.mouseLocation)
        }
        hotKeys.onOpenQuickSearch = {
            QuickSearchController.shared.toggle()
        }
        hotKeys.registerDefaultHotKeys()

        StatusItemScanner.shared.scanRunningMenuApps()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            FloatingBarController.shared.show(at: manager.primaryPillAnchorPoint)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show(tab: 0)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarLayoutStore.shared.invalidateAssertionOnTerminate()
        HotKeyManager.shared.unregisterAll()
    }
}

@main
struct BarKeepMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
