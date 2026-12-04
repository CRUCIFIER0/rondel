import AppKit
import ApplicationServices
import Combine
import SwiftUI

// MARK: - Permission checks

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }

    enum State { case granted, denied, notAsked }

    /// Finder automation status. Never prompts unless `ask` is true (prompting blocks, so call off the main thread).
    static func finder(ask: Bool = false) -> State {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let desc = target.aeDesc else { return .notAsked }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notAsked // errAEEventWouldRequireUserConsent, or Finder not running
        }
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}

// MARK: - Model

final class OnboardingModel: ObservableObject {
    @Published var step = 0
    @Published var accessibility = Permissions.accessibility
    @Published var finder: Permissions.State = .notAsked
    @Published var askingFinder = false
    let demo = RadialMenuModel(menu: OrbitMenus.imageConvertMenu([URL(fileURLWithPath: "/Holiday.heic")]))

    private var timers: Set<AnyCancellable> = []
    let stepCount = 4

    init() {
        DispatchQueue.global().async { [weak self] in
            let state = Permissions.finder()
            DispatchQueue.main.async { self?.finder = state }
        }
        // Live permission status.
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.accessibility = Permissions.accessibility }
            .store(in: &timers)
        // Demo ring: sweep the hover around the slices.
        Timer.publish(every: 0.7, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let self, self.step == 0 else { return }
                let n = self.demo.items.count
                withAnimation(.smooth(duration: 0.18)) { self.demo.hovered = ((self.demo.hovered ?? -1) + 1) % n }
            }
            .store(in: &timers)
    }

    func askFinder() {
        askingFinder = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let state = Permissions.finder(ask: true)
            DispatchQueue.main.async { self?.finder = state; self?.askingFinder = false }
        }
    }
}

// MARK: - View

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    var finish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch model.step {
                case 0: welcome
                case 1: accessibilityStep
                case 2: finderStep
                default: cheatSheet
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(model.step)

            footer
        }
        .frame(width: 640, height: 560)
        .background(.background)
    }

    // Step 0
    private var welcome: some View {
        VStack(spacing: 14) {
            RadialMenuView(model: model.demo)
                .scaleEffect(0.82)
                .frame(width: 300, height: 300)
                .allowsHitTesting(false)
            Text("Welcome to Rondel").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Hold a modifier and right-click any file in Finder.\nA glass ring opens around your cursor — pick what to do.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.system(size: 14))
        }
        .padding(.top, 10)
    }

    // Step 1
    private var accessibilityStep: some View {
        permissionCard(
            icon: "hand.point.up.left.fill",
            title: "Let Rondel see your clicks",
            text: "Rondel needs Accessibility access to notice ⇧/⌘/⌥ + right-click in Finder and open the ring instead of Finder's menu. It doesn't record or send anything.",
            granted: model.accessibility,
            pending: false,
            button: model.accessibility ? nil : ("Open Accessibility Settings", {
                Permissions.requestAccessibility()
                AppDelegate.openPrivacy("Privacy_Accessibility")
            }),
            hint: "Turn on Rondel in the list. This page updates by itself."
        )
    }

    // Step 2
    private var finderStep: some View {
        permissionCard(
            icon: "folder.fill",
            title: "Let Rondel ask Finder what you clicked",
            text: "Rondel asks Finder which files are selected, so actions run on exactly what you picked. macOS will ask you to allow this once.",
            granted: model.finder == .granted,
            pending: model.askingFinder,
            button: model.finder == .granted ? nil : (model.finder == .denied ? ("Open Automation Settings", {
                AppDelegate.openPrivacy("Privacy_Automation")
            }) : ("Allow Finder Access", { model.askFinder() })),
            hint: model.finder == .denied ? "It was declined earlier — turn on Finder under Rondel in Automation."
                                          : "Click Allow when macOS asks."
        )
    }

    // Step 3
    private var cheatSheet: some View {
        VStack(spacing: 22) {
            Text("You're all set").font(.system(size: 28, weight: .bold, design: .rounded))
            VStack(spacing: 12) {
                shortcut("⇧", "Shift + right-click", "Convert — PNG, MP4, DOCX, PDF and more")
                shortcut("⌘", "Command + right-click", "Tools for that file type — compress, trim, organize…")
                shortcut("⌥", "Option + right-click", "Any file or folder — summarize, zip, rename, AirDrop, hash")
            }
            Text("Point at a slice and click, or hold the right button, drag to a slice and let go.\nEverything you run is listed under History in the menu bar.")
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 40)
    }

    private func shortcut(_ key: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 16) {
            Text(key)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 52, height: 52)
                .foregroundStyle(OrbitCommand.accent)
                .glassEffect(.regular.tint(OrbitCommand.accent.opacity(0.15)), in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func permissionCard(icon: String, title: String, text: String, granted: Bool, pending: Bool,
                                button: (String, () -> Void)?, hint: String) -> some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(granted ? Color.green.opacity(0.15) : OrbitCommand.accent.opacity(0.12))
                    .frame(width: 110, height: 110)
                Image(systemName: granted ? "checkmark" : icon)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(granted ? .green : OrbitCommand.accent)
                    .contentTransition(.symbolEffect(.replace))
            }
            .animation(.spring(duration: 0.45, bounce: 0.35), value: granted)
            Text(title).font(.system(size: 24, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 440)
            if granted {
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
            } else if pending {
                ProgressView().controlSize(.small)
            } else if let (label, action) = button {
                Button(label, action: action)
                    .buttonStyle(.glassProminent)
                    .tint(OrbitCommand.accent)
                    .controlSize(.large)
                Text(hint).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 40)
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 7) {
                ForEach(0..<model.stepCount, id: \.self) { i in
                    Capsule()
                        .fill(i == model.step ? OrbitCommand.accent : Color.secondary.opacity(0.3))
                        .frame(width: i == model.step ? 20 : 7, height: 7)
                }
            }
            .animation(.spring(duration: 0.35), value: model.step)
            Spacer()
            if model.step > 0 {
                Button("Back") { withAnimation(.spring(duration: 0.4)) { model.step -= 1 } }
                    .buttonStyle(.glass)
            }
            Button(model.step == model.stepCount - 1 ? "Start Using Rondel" : (canSkip ? "Continue" : "Skip for Now")) {
                if model.step == model.stepCount - 1 { finish() }
                else { withAnimation(.spring(duration: 0.4)) { model.step += 1 } }
            }
            .buttonStyle(.glassProminent)
            .tint(OrbitCommand.accent)
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
        .padding(20)
    }

    private var canSkip: Bool {
        switch model.step {
        case 1: model.accessibility
        case 2: model.finder == .granted
        default: true
        }
    }
}

// MARK: - Window

final class OnboardingWindow: NSObject, NSWindowDelegate {
    private static var current: OnboardingWindow?
    private var window: NSWindow?

    static var isComplete: Bool {
        get { UserDefaults.standard.bool(forKey: "onboardingComplete") }
        set { UserDefaults.standard.set(newValue, forKey: "onboardingComplete") }
    }
    static var isVisible: Bool { current?.window?.isVisible == true }

    static func show() {
        if let w = current?.window { NSApp.activate(); w.makeKeyAndOrderFront(nil); return }
        let controller = OnboardingWindow()
        let model = OnboardingModel()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: OnboardingView(model: model) { [weak controller] in
            isComplete = true
            controller?.window?.close()
        })
        window.center()
        window.delegate = controller
        controller.window = window
        current = controller
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { Self.current = nil }
}
