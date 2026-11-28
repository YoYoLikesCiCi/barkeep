import Foundation
import AppKit
import ApplicationServices

struct MenuBarItemInfo: Identifiable, Hashable {
    let id: String                  // Canonical registry ID in ControlCenter trackedApplications
    let pid: pid_t
    let bundleIdentifier: String
    let name: String
    let badgeLabel: String?
    let icon: NSImage
    let preferredPosition: Double
    let isHiddenInFloatingBar: Bool // True == genuinely hidden (isAllowed=false) in native top bar!
    let isPinned: Bool

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: MenuBarItemInfo, rhs: MenuBarItemInfo) -> Bool {
        lhs.id == rhs.id
    }
}
