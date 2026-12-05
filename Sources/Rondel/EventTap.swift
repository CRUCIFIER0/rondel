import AppKit
import CoreGraphics
import ApplicationServices

/// Marks events we synthesize so the tap never reacts to its own output.
let kOrbitSyntheticMarker: Int64 = 0x0B17_F00D

/// Global Quartz event tap that intercepts Shift + right-click over Finder windows
/// (including desktop icons) and swallows it so Finder's context menu never opens.
final class EventTap {
    static let shared = EventTap()

    /// Called on the main thread with the click location in global CG (top-left origin) coordinates.
    var onTrigger: ((CGPoint, TriggerKind) -> Void)?
    /// Called when the right button that triggered the menu is released.
    var onTriggerRelease: ((CGPoint) -> Void)?

    private var tap: CFMachPort?
    private var swallowNextRightUp = false

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
            return me.handle(type: type, event: event)
        }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { Log.write("tapCreate FAILED (trusted=\(AXIsProcessTrusted()))"); return false }
        Log.write("event tap started")

        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)

        case .rightMouseDown:
            guard event.getIntegerValueField(.eventSourceUserData) != kOrbitSyntheticMarker else { break }
            let flags = event.flags
            Log.write("rightMouseDown at \(event.location) flags=0x\(String(flags.rawValue, radix: 16)) shift=\(flags.contains(.maskShift))")
            let shift = flags.contains(.maskShift), cmd = flags.contains(.maskCommand), opt = flags.contains(.maskAlternate)
            // Exactly one of ⇧ / ⌘ / ⌥ (Control-click is Finder's own right-click, so leave it alone).
            guard !flags.contains(.maskControl), [shift, cmd, opt].filter({ $0 }).count == 1 else { break }
            let kind: TriggerKind = shift ? .shift : cmd ? .command : .option
            guard Prefs.trigger(kind) else { break } // turned off in Settings → Finder behaves normally
            let location = event.location
            guard FinderBridge.finderOwnsWindow(at: location) else { Log.write("  not over Finder → pass through"); break }
            Log.write("  over Finder → swallowing")
            swallowNextRightUp = true
            DispatchQueue.main.async { [weak self] in self?.onTrigger?(location, kind) }
            return nil

        case .rightMouseUp:
            if swallowNextRightUp {
                swallowNextRightUp = false
                let location = event.location
                DispatchQueue.main.async { [weak self] in self?.onTriggerRelease?(location) }
                return nil
            }

        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
