import AppKit
import ApplicationServices

enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case maximize, almostMaximize, center, toggleFullScreen
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case topLeftQuarter, topRightQuarter, bottomLeftQuarter, bottomRightQuarter
    case nextDisplay, restore, minimize

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .maximize: return "Maximize Window"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center Window"
        case .toggleFullScreen: return "Toggle Full Screen"
        case .firstThird: return "First Third"
        case .centerThird: return "Center Third"
        case .lastThird: return "Last Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .topLeftQuarter: return "Top Left Quarter"
        case .topRightQuarter: return "Top Right Quarter"
        case .bottomLeftQuarter: return "Bottom Left Quarter"
        case .bottomRightQuarter: return "Bottom Right Quarter"
        case .nextDisplay: return "Move to Next Display"
        case .restore: return "Restore Window"
        case .minimize: return "Minimize Window"
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .maximize: return "rectangle.fill"
        case .almostMaximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .toggleFullScreen: return "arrow.up.left.and.arrow.down.right"
        case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds: return "rectangle.split.3x1.fill"
        case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter: return "square.grid.2x2.fill"
        case .nextDisplay: return "display.2"
        case .restore: return "arrow.uturn.backward"
        case .minimize: return "minus.rectangle"
        }
    }

    /// Target frame in Cocoa coordinates (origin bottom-left) within the screen's visible area.
    func frame(in area: CGRect, current: CGRect) -> CGRect {
        let w = area.width, h = area.height, x = area.minX, y = area.minY
        switch self {
        case .leftHalf: return CGRect(x: x, y: y, width: w / 2, height: h)
        case .rightHalf: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h)
        case .topHalf: return CGRect(x: x, y: y + h / 2, width: w, height: h / 2)
        case .bottomHalf: return CGRect(x: x, y: y, width: w, height: h / 2)
        case .maximize: return area
        case .almostMaximize: return area.insetBy(dx: w * 0.05, dy: h * 0.05)
        case .center:
            let size = CGSize(width: min(current.width, w), height: min(current.height, h))
            return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        case .firstThird: return CGRect(x: x, y: y, width: w / 3, height: h)
        case .centerThird: return CGRect(x: x + w / 3, y: y, width: w / 3, height: h)
        case .lastThird: return CGRect(x: x + 2 * w / 3, y: y, width: w / 3, height: h)
        case .firstTwoThirds: return CGRect(x: x, y: y, width: 2 * w / 3, height: h)
        case .lastTwoThirds: return CGRect(x: x + w / 3, y: y, width: 2 * w / 3, height: h)
        case .topLeftQuarter: return CGRect(x: x, y: y + h / 2, width: w / 2, height: h / 2)
        case .topRightQuarter: return CGRect(x: x + w / 2, y: y + h / 2, width: w / 2, height: h / 2)
        case .bottomLeftQuarter: return CGRect(x: x, y: y, width: w / 2, height: h / 2)
        case .bottomRightQuarter: return CGRect(x: x + w / 2, y: y, width: w / 2, height: h / 2)
        case .nextDisplay, .restore, .minimize, .toggleFullScreen: return current
        }
    }
}

/// Moves and resizes the focused window of the frontmost app through the Accessibility API.
@MainActor
enum WindowManager {
    private static var previousFrames: [CFHashCode: CGRect] = [:]

    static func perform(_ action: WindowAction) {
        guard Feature.windowManagement.isOn else { return }
        guard Accessibility.isTrusted else {
            Accessibility.requestIfNeeded()
            HUD.shared.show("Allow Lumina in Accessibility settings to manage windows", symbol: "lock.shield")
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current,
              let window = focusedWindow(of: app) else {
            HUD.shared.show("No window to manage", symbol: "macwindow")
            return
        }

        switch action {
        case .minimize:
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return
        case .toggleFullScreen:
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
            let isFullScreen = (value as? Bool) ?? false
            AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, (!isFullScreen) as CFBoolean)
            return
        default:
            break
        }

        guard let axFrame = frame(of: window) else { return }
        let current = flip(axFrame)
        let key = CFHash(window)
        let screens = NSScreen.screens
        let screen = screens.max { overlap($0.frame, current) < overlap($1.frame, current) } ?? NSScreen.main!

        let target: CGRect
        switch action {
        case .restore:
            guard let previous = previousFrames[key] else { return }
            target = previous
        case .nextDisplay:
            guard screens.count > 1, let index = screens.firstIndex(of: screen) else { return }
            let from = screen.visibleFrame
            let to = screens[(index + 1) % screens.count].visibleFrame
            let width = min(current.width / from.width * to.width, to.width)
            let height = min(current.height / from.height * to.height, to.height)
            target = CGRect(x: to.minX + (current.minX - from.minX) / from.width * to.width,
                            y: to.minY + (current.minY - from.minY) / from.height * to.height,
                            width: width, height: height)
        default:
            target = action.frame(in: screen.visibleFrame, current: current)
        }
        if action != .restore { previousFrames[key] = current }
        setFrame(of: window, to: flip(target))
    }

    private static func focusedWindow(of app: NSRunningApplication) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, attribute as CFString, &value) == .success, let value,
               CFGetTypeID(value) == AXUIElementGetTypeID() {
                return (value as! AXUIElement)
            }
        }
        return nil
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }

    private static func setFrame(of window: AXUIElement, to rect: CGRect) {
        var position = rect.origin
        var size = rect.size
        guard let positionValue = AXValueCreate(.cgPoint, &position), let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // Size, position, size: moving between displays can clamp the first resize.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
    }

    /// Converts between Cocoa (bottom-left origin) and Accessibility (top-left origin) coordinates.
    private static func flip(_ rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let r = a.intersection(b)
        return r.isNull ? 0 : r.width * r.height
    }
}

@MainActor
enum WindowCommands {
    static let all: [Command] = WindowAction.allCases.map { action in
        Command(id: "window-" + action.rawValue, title: action.title, symbol: action.symbol, color: .blue,
                keywords: ["window", "resize", "snap", "move"], accessory: "Window") { launcher in
            launcher.hide()
            WindowManager.perform(action)
        }
    }
}
