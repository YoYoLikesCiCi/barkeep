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
        self.displayID = Self.displayID(for: screen)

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
            // On external displays with separate-spaces off or auto-hide menu bar, insetFromVisible is 0;
            // fall back to native status bar thickness (30pt on macOS 27).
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

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
    }

    /// Strict multi-monitor resolution that handles stacked monitors (e.g. external monitor directly above MacBook),
    /// negative X/Y coordinates, and outer top/right boundary pixels without bleeding across screen seams.
    static func screen(containing point: NSPoint) -> NSScreen {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return NSScreen.main!
        }

        // 1. Exact half-open CGRect containment (never ambiguous across adjacent display seams)
        if let exact = screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }

        // 2. Inclusive outer-edge check (e.g. cursor pushed to the very top pixel y == screen.frame.maxY)
        if let inclusive = screens.first(where: { s in
            let f = s.frame
            return point.x >= f.minX && point.x <= f.maxX && point.y >= f.minY && point.y <= f.maxY
        }) {
            return inclusive
        }

        // 3. Nearest screen by Euclidean distance to rect
        var bestScreen = screens[0]
        var bestDistSq = CGFloat.greatestFiniteMagnitude
        for s in screens {
            let f = s.frame
            let clampedX = min(max(point.x, f.minX), f.maxX)
            let clampedY = min(max(point.y, f.minY), f.maxY)
            let dx = point.x - clampedX
            let dy = point.y - clampedY
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                bestScreen = s
            }
        }
        return bestScreen
    }

    static func geometry(containing point: NSPoint) -> ScreenBarGeometry {
        ScreenBarGeometry(screen: screen(containing: point))
    }

    func containsScreenPoint(_ point: NSPoint) -> Bool {
        Self.displayID(for: Self.screen(containing: point)) == displayID
    }

    func isPointInMenuBarZone(_ point: NSPoint) -> Bool {
        guard containsScreenPoint(point) else { return false }
        let bottomThreshold = min(menuBarMinY, floatingBarTopAnchorY) - 4
        return point.y >= bottomThreshold && point.y <= screen.frame.maxY + 2
    }

    /// Ensures a pill/point of `width` never overlaps the physical camera notch cutout; snaps cleanly to nearest side of notch
    func clampXOutsideNotch(_ candidateX: CGFloat, width: CGFloat) -> CGFloat {
        let minScreenX = screen.frame.minX + 36
        let maxScreenX = max(minScreenX, screen.frame.maxX - width - 36)
        var x = min(max(candidateX, minScreenX), maxScreenX)

        guard let notch = notchRect?.insetBy(dx: -6, dy: 0) else {
            return round(x)
        }

        let pillMaxX = x + width
        if pillMaxX > notch.minX && x < notch.maxX {
            let pillCenter = x + width * 0.5
            if pillCenter >= notch.midX {
                x = notch.maxX + 4
            } else {
                x = notch.minX - width - 4
            }
        }
        return round(min(max(x, minScreenX), maxScreenX))
    }

    static var anyScreenHasNotch: Bool {
        NSScreen.screens.contains { ScreenBarGeometry(screen: $0).hasNotch }
    }
}
