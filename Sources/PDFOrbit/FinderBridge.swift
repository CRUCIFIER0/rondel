import AppKit
import ApplicationServices

enum FinderBridge {
    enum SelectionError: Error { case notAuthorized, failed(String) }

    static var finderPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
    }

    /// True when the pointer at `point` (CG coords) is over a Finder window or the Desktop.
    /// Asks Accessibility first (it ignores click-through overlays), then falls back to the window list.
    static func finderOwnsWindow(at point: CGPoint) -> Bool {
        guard let finder = finderPID else { return false }

        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var hit: AXUIElement?
        var axPID: pid_t = 0
        if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit {
            AXUIElementGetPid(hit, &axPID)
        }
        if axPID == finder { Log.write("  AX: Finder under pointer"); return true }

        let windowPID = topWindowPID(at: point)
        Log.write("  AX pid=\(axPID) window pid=\(windowPID.map(String.init) ?? "nil") finder=\(finder)")
        return windowPID == finder
    }

    /// Owner of the topmost real window under `point`, skipping invisible and full-screen overlay windows
    /// (e.g. the system Screenshot helper keeps a transparent full-screen window at layer 24).
    private static func topWindowPID(at point: CGPoint) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        let screens = NSScreen.screens.map(\.frame.size)
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha < 0.01 { continue }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.contains(point) else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let coversScreen = screens.contains { bounds.width >= $0.width && bounds.height >= $0.height }
            if layer > 0 && coversScreen { continue } // overlay, not something you click on
            Log.write("  top window: owner=\(info[kCGWindowOwnerName as String] ?? "?") layer=\(layer)")
            return pid
        }
        return nil
    }

    // MARK: - Finder selection via Apple Events

    private static let selectionScript: NSAppleScript? = {
        let source = """
        tell application "Finder"
            set out to ""
            repeat with anItem in (get selection)
                set out to out & POSIX path of (anItem as alias) & linefeed
            end repeat
            return out
        end tell
        """
        let script = NSAppleScript(source: source)
        script?.compileAndReturnError(nil)
        return script
    }()

    static func selectedURLs() -> Result<[URL], SelectionError> {
        guard let script = selectionScript else { return .failure(.failed("script")) }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 || code == -1744 { return .failure(.notAuthorized) }
            return .failure(.failed(error[NSAppleScript.errorMessage] as? String ?? "AppleScript error \(code)"))
        }
        let urls = (result.stringValue ?? "")
            .split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
        return .success(urls)
    }

    // MARK: - Accessibility inspection of the item under the cursor

    struct HitInfo {
        var isSelected = false
        var labels: Set<String> = []
    }

    static func inspect(at point: CGPoint) -> HitInfo {
        var info = HitInfo()
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return info }

        for _ in 0..<5 {
            if let selected: Bool = attribute(element, kAXSelectedAttribute), selected { info.isSelected = true }
            for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, "AXFilename"] {
                if let s: String = attribute(element, key), !s.isEmpty { info.labels.insert(s) }
            }
            guard let parent: AXUIElement = attribute(element, kAXParentAttribute) else { break }
            element = parent
        }
        return info
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self {
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement) as? T
        }
        return value as? T
    }

    // MARK: - Synthetic clicks

    static func postLeftClick(at point: CGPoint) {
        post(.leftMouseDown, .leftMouseUp, button: .left, at: point)
    }

    /// Replays a plain right-click so Finder shows its normal context menu.
    static func replayRightClick(at point: CGPoint) {
        post(.rightMouseDown, .rightMouseUp, button: .right, at: point)
    }

    private static func post(_ down: CGEventType, _ up: CGEventType, button: CGMouseButton, at point: CGPoint) {
        for type in [down, up] {
            guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
            else { continue }
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: kOrbitSyntheticMarker)
            e.post(tap: .cghidEventTap)
        }
    }
}
