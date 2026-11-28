import AppKit
import CoreGraphics

struct ScreenBarGeometry {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let hasNotch: Bool
    let notchRect: CGRect?
    let auxLeft: CGRect?
    let auxRight: CGRect?
    let menuBarHeight: CGFloat
    let menuBarMinY: CGFloat
    let floatingBarTopAnchorY: CGFloat

    init(screen: NSScreen) {
        self.screen = screen
        self.displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0

        let leftArea = screen.auxiliaryTopLeftArea
        let rightArea = screen.auxiliaryTopRightArea
        let safeTop = screen.safeAreaInsets.top

        if safeTop > 0 || (leftArea != nil && rightArea != nil && leftArea!.width > 0 && rightArea!.width > 0) {
            self.hasNotch = true
            self.auxLeft = leftArea
            self.auxRight = rightArea

            if let l = leftArea, let r = rightArea, r.minX > l.maxX {
                let h = max(safeTop, r.height, 32)
                self.notchRect = CGRect(x: l.maxX, y: screen.frame.maxY - h, width: r.minX - l.maxX, height: h)
            } else {
                // Fallback centered ~200pt camera housing estimate if auxiliary rects unavailable
                let w: CGFloat = 200
                let h = max(safeTop, 32)
                self.notchRect = CGRect(x: screen.frame.midX - w * 0.5, y: screen.frame.maxY - h, width: w, height: h)
            }

            let barH: CGFloat
            if let r = rightArea, r.height >= 24 {
                barH = r.height
                self.menuBarMinY = r.minY
            } else {
                barH = max(safeTop, NSStatusBar.system.thickness, 32)
                self.menuBarMinY = screen.frame.maxY - barH
            }
            self.menuBarHeight = barH

            let visibleTop = screen.visibleFrame.maxY
            let safeBottom = screen.frame.maxY - max(safeTop, barH)
            self.floatingBarTopAnchorY = min(visibleTop, safeBottom)
        } else {
            self.hasNotch = false
            self.auxLeft = nil
            self.auxRight = nil
            self.notchRect = nil

            let insetFromVisible = screen.frame.maxY - screen.visibleFrame.maxY
            let rawSysThickness = max(NSStatusBar.system.thickness, 24)
            // When menu bar auto-hide is enabled, insetFromVisible is 0; fall back cleanly to system bar thickness (30pt on macOS 27)
            let barH: CGFloat
            if insetFromVisible >= 22 && insetFromVisible <= 48 {
                barH = insetFromVisible
            } else {
                barH = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? max(rawSysThickness, 30) : rawSysThickness
            }
            self.menuBarHeight = barH
            self.menuBarMinY = screen.frame.maxY - barH
            self.floatingBarTopAnchorY = min(screen.visibleFrame.maxY, self.menuBarMinY)
        }
    }

    /// Inclusive hit-test that accounts for top-most pixel (mouse.y == screen.frame.maxY) and notched 37-44pt menu bar heights
    func containsScreenPoint(_ point: NSPoint) -> Bool {
        screen.frame.insetBy(dx: -2, dy: -2).contains(point)
    }

    func isPointInMenuBarZone(_ point: NSPoint) -> Bool {
        guard containsScreenPoint(point) else { return false }
        let bottomThreshold = min(menuBarMinY, floatingBarTopAnchorY) - 4
        return point.y >= bottomThreshold && point.y <= screen.frame.maxY + 4
    }

    /// Ensures a pill of `width` never overlaps the physical camera notch cutout; snaps cleanly to nearest side of notch
    func clampXOutsideNotch(_ candidateX: CGFloat, width: CGFloat) -> CGFloat {
        let minScreenX = screen.frame.minX + 60
        let maxScreenX = screen.frame.maxX - width - 60
        var x = min(max(candidateX, minScreenX), maxScreenX)

        guard let notch = notchRect?.insetBy(dx: -6, dy: 0) else {
            return round(x)
        }

        let pillMaxX = x + width
        if pillMaxX > notch.minX && x < notch.maxX {
            let pillCenter = x + width * 0.5
            if pillCenter >= notch.midX {
                // Snap to right of notch (status bar side)
                x = notch.maxX + 4
            } else {
                // Snap to left of notch
                x = notch.minX - width - 4
            }
        }
        return round(min(max(x, minScreenX), maxScreenX))
    }

    static func geometry(containing point: NSPoint) -> ScreenBarGeometry {
        if let match = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(point) }) {
            return ScreenBarGeometry(screen: match)
        }
        let fallback = NSScreen.main ?? NSScreen.screens.first!
        return ScreenBarGeometry(screen: fallback)
    }

    static var anyScreenHasNotch: Bool {
        NSScreen.screens.contains { ScreenBarGeometry(screen: $0).hasNotch }
    }
}
