import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        setupStatusItem()

        EventTap.shared.onTrigger = { [weak self] p, kind in self?.handleTrigger(at: p, kind: kind) }
        EventTap.shared.onTriggerRelease = { _ in RadialMenuController.shared.triggerReleased() }
        RadialMenuController.shared.onCommand = { [weak self] cmd, files, p in self?.perform(cmd, files: files, at: p) }

        // `--demo [--cmd] file…` pops the menu at screen centre (UI preview without the event tap).
        if let i = CommandLine.arguments.firstIndex(of: "--demo") {
            var args = Array(CommandLine.arguments[(i + 1)...])
            let kind: TriggerKind = args.first == "--cmd" ? .command : .shift
            if kind == .command { args.removeFirst() }
            let files = (args.isEmpty ? ["/Demo.pdf"] : args).map { URL(fileURLWithPath: $0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if let menu = OrbitMenus.menu(for: files, trigger: kind) {
                    RadialMenuController.shared.show(menu, atCG: Self.screenCenterCG)
                }
            }
            return
        }

        // First run (or permissions missing): show the guide instead of a bare system prompt.
        if !OnboardingWindow.isComplete || !AXIsProcessTrusted() {
            OnboardingWindow.show()
        }
        startWhenTrusted()
    }

    // MARK: Permissions

    private func startWhenTrusted() {
        Log.write("launch: trusted=\(AXIsProcessTrusted()) bundle=\(Bundle.main.bundlePath)")
        if AXIsProcessTrusted(), EventTap.shared.start() { return }
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            if AXIsProcessTrusted(), EventTap.shared.start() {
                t.invalidate()
                self?.permissionTimer = nil
                if !OnboardingWindow.isVisible {
                    Toast.shared.flash("Rondel is ready — ⇧, ⌘ or ⌥ + right-click any file",
                                       symbol: "sparkles", tint: .accentColor, at: Self.screenCenterCG)
                }
            }
        }
    }

    // MARK: Trigger flow

    private func handleTrigger(at p: CGPoint, kind: TriggerKind) {
        Log.write("trigger \(kind) at \(p)")
        // 1. If the item under the pointer is already part of the selection, keep a multi-selection intact.
        let before = (try? FinderBridge.selectedURLs().get()) ?? []
        let hit = FinderBridge.inspect(at: p)
        let selectedNames = Set(before.flatMap { [$0.lastPathComponent, $0.deletingPathExtension().lastPathComponent] })
        let pointerOnSelection = hit.isSelected || !hit.labels.isDisjoint(with: selectedNames)
        Log.write("  selection before=\(before.map(\.lastPathComponent)) hit.selected=\(hit.isSelected) onSelection=\(pointerOnSelection)")

        if pointerOnSelection, let menu = OrbitMenus.menu(for: before, trigger: kind) {
            show(menu, at: p)
            return
        }

        // 2. Otherwise select what's under the pointer, exactly like a normal right-click would.
        FinderBridge.postLeftClick(at: p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            let sel = FinderBridge.selectedURLs()
            Log.write("  selection after click=\(sel)")
            switch sel {
            case .success(let urls):
                if let menu = OrbitMenus.menu(for: urls, trigger: kind) {
                    self?.show(menu, at: p)
                } else {
                    // Not a PDF or image: hand the click back to Finder so its regular context menu appears.
                    FinderBridge.replayRightClick(at: p)
                }
            case .failure(.notAuthorized):
                Toast.shared.flash("Allow Rondel to control Finder (Privacy → Automation)",
                                   symbol: "hand.raised.fill", tint: .orange, at: p)
                Self.openPrivacy("Privacy_Automation")
            case .failure:
                FinderBridge.replayRightClick(at: p)
            }
        }
    }

    private func show(_ menu: OrbitMenu, at p: CGPoint) {
        Log.write("  show menu: \(menu.items.count) items for \(menu.files.count) file(s)")
        RadialMenuController.shared.show(menu, atCG: p)
    }

    // MARK: Actions

    private func perform(_ command: OrbitCommand, files: [URL], at p: CGPoint) {
        if Workers.runInteractive(command, files: files, at: p) { return } // instant / opens a window
        guard let options = Workers.options(for: command, files: files) else { return } // cancelled
        let job = Job(command: command, files: files)
        Toast.shared.showWorking(Workers.progress(command, files: files), at: p, job: job)
        AppQueues.work.async {
            let outcome = JobRunner.execute(job, options: options)
            Log.write("\(command.cliName) → \(outcome.result.isError ? "ERROR " : "")\(outcome.result.message)")
            DispatchQueue.main.async {
                let id = History.shared.record(job: job, outcome: outcome)
                if !outcome.cancelled {
                    NSSound(named: outcome.result.isError ? "Funk" : "Pop")?.play()
                }
                Toast.shared.finish(outcome.result, tint: command.tint, historyID: id, failures: outcome.failures.count)
            }
        }
    }

    // MARK: Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: "Rondel")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for line in ["⇧ Right-click  ·  convert", "⌘ Right-click  ·  tools for that file type", "⌥ Right-click  ·  any file or folder"] {
            let header = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        }
        menu.addItem(.separator())

        if EventTap.shared.isRunning {
            let ok = NSMenuItem(title: "Active", action: nil, keyEquivalent: "")
            ok.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
            ok.isEnabled = false
            menu.addItem(ok)
        } else {
            let fix = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(openAccessibility), keyEquivalent: "")
            fix.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            fix.target = self
            menu.addItem(fix)
        }

        let history = NSMenuItem(title: "History…", action: #selector(openHistory), keyEquivalent: "y")
        history.target = self
        history.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        menu.addItem(history)

        let guide = NSMenuItem(title: "Welcome Guide…", action: #selector(openGuide), keyEquivalent: "")
        guide.target = self
        guide.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        menu.addItem(guide)
        menu.addItem(.separator())

        menu.addItem(saveResultsMenuItem())
        menu.addItem(hoverSoundMenuItem())

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Rondel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openHistory() { HistoryWindow.show() }
    @objc private func openGuide() { OnboardingWindow.show() }

    @objc private func openAccessibility() { Self.openPrivacy("Privacy_Accessibility") }

    /// "Save Results ▸" — next to the original (default) or in one chosen folder.
    private func saveResultsMenuItem() -> NSMenuItem {
        let root = NSMenuItem(title: "Save Results", action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: OutputSettings.useFolder ? "folder" : "doc.on.doc", accessibilityDescription: nil)
        let sub = NSMenu()

        let beside = NSMenuItem(title: "Next to the Original", action: #selector(saveBesideOriginal), keyEquivalent: "")
        beside.target = self
        beside.state = OutputSettings.useFolder ? .off : .on
        sub.addItem(beside)

        let inFolder = NSMenuItem(title: OutputSettings.folder.map { "In “\($0.lastPathComponent)”" } ?? "In a Folder…",
                                  action: #selector(saveInFolder), keyEquivalent: "")
        inFolder.target = self
        inFolder.state = OutputSettings.useFolder ? .on : .off
        if let path = OutputSettings.folder?.path {
            inFolder.toolTip = path
            let pathItem = NSMenuItem(title: (path as NSString).abbreviatingWithTildeInPath, action: nil, keyEquivalent: "")
            pathItem.isEnabled = false
            pathItem.indentationLevel = 1
            sub.addItem(inFolder)
            sub.addItem(pathItem)
        } else {
            sub.addItem(inFolder)
        }

        sub.addItem(.separator())
        let choose = NSMenuItem(title: OutputSettings.folder == nil ? "Choose Folder…" : "Change Folder…",
                                action: #selector(chooseOutputFolder), keyEquivalent: "")
        choose.target = self
        sub.addItem(choose)
        if OutputSettings.folder != nil {
            let show = NSMenuItem(title: "Show Folder in Finder", action: #selector(showOutputFolder), keyEquivalent: "")
            show.target = self
            sub.addItem(show)
        }
        root.submenu = sub
        return root
    }

    @objc private func saveBesideOriginal() { OutputSettings.useFolder = false }

    @objc private func saveInFolder() {
        // First time: pick a folder. Afterwards this just switches back to the saved folder.
        if OutputSettings.folder == nil { OutputSettings.chooseFolder() } else { OutputSettings.useFolder = true }
    }

    @objc private func chooseOutputFolder() { OutputSettings.chooseFolder() }

    @objc private func showOutputFolder() {
        guard let folder = OutputSettings.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// "Hover Sound ▸" — on/off, five styles and three volumes. Picking one plays a preview.
    private func hoverSoundMenuItem() -> NSMenuItem {
        let sound = HoverSound.shared
        let root = NSMenuItem(title: "Hover Sound", action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: sound.isEnabled ? "speaker.wave.2" : "speaker.slash", accessibilityDescription: nil)
        let sub = NSMenu()

        let toggle = NSMenuItem(title: "Play Sound on Hover", action: #selector(toggleHoverSounds), keyEquivalent: "")
        toggle.target = self
        toggle.state = sound.isEnabled ? .on : .off
        sub.addItem(toggle)

        sub.addItem(.separator())
        sub.addItem(.sectionHeader(title: "Style"))
        for style in HoverSound.Style.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(pickHoverStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = style == sound.style ? .on : .off
            item.isEnabled = sound.isEnabled
            sub.addItem(item)
        }

        sub.addItem(.separator())
        sub.addItem(.sectionHeader(title: "Volume"))
        for volume in HoverSound.Volume.allCases {
            let item = NSMenuItem(title: volume.title, action: #selector(pickHoverVolume(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = volume.rawValue
            item.state = volume == sound.volume ? .on : .off
            item.isEnabled = sound.isEnabled
            sub.addItem(item)
        }
        root.submenu = sub
        return root
    }

    @objc private func toggleHoverSounds() {
        HoverSound.shared.isEnabled.toggle()
        if HoverSound.shared.isEnabled { HoverSound.shared.preview() }
    }

    @objc private func pickHoverStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = HoverSound.Style(rawValue: raw) else { return }
        HoverSound.shared.style = style
        HoverSound.shared.preview()
    }

    @objc private func pickHoverVolume(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let volume = HoverSound.Volume(rawValue: raw) else { return }
        HoverSound.shared.volume = volume
        HoverSound.shared.preview()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSSound.beep()
        }
    }

    static func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private static var screenCenterCG: CGPoint {
        let f = NSScreen.main?.frame ?? .zero
        return RadialMenuController.cgPoint(fromAppKit: CGPoint(x: f.midX, y: f.midY))
    }
}

// Headless mode for scripting/testing:
//   Rondel --cli <command> [--password pw] [--choice N] [--range start end] [--text t] [--cancel-after s] file…
//   Rondel --cli list        (prints every command name)
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--cli" {
    var args = Array(CommandLine.arguments.dropFirst(2))
    let name = args.removeFirst()
    if name == "list" { OrbitCommand.all.forEach { print($0.cliName) }; exit(0) }
    var options = ActionOptions.none
    if let i = args.firstIndex(of: "--password"), i + 1 < args.count {
        options = .password(args[i + 1]); args.removeSubrange(i...i + 1)
    }
    if let i = args.firstIndex(of: "--choice"), i + 1 < args.count, let n = Int(args[i + 1]) {
        options = .choice(n); args.removeSubrange(i...i + 1)
    }
    if let i = args.firstIndex(of: "--range"), i + 2 < args.count,
       let s = Double(args[i + 1]), let e = Double(args[i + 2]) {
        options = .range(start: s, end: e); args.removeSubrange(i...i + 2)
    }
    if let i = args.firstIndex(of: "--text"), i + 1 < args.count {
        options = .text(args[i + 1]); args.removeSubrange(i...i + 1)
    }
    var cancelAfter: Double?
    if let i = args.firstIndex(of: "--cancel-after"), i + 1 < args.count {
        cancelAfter = Double(args[i + 1]); args.removeSubrange(i...i + 1)
    }
    guard let command = OrbitCommand.all.first(where: { $0.cliName == name }) else {
        print("Unknown command \(name) — try: --cli list"); exit(2)
    }
    _ = NSApplication.shared // text-system PDF rendering needs an app object
    let job = Job(command: command, files: args.map { URL(fileURLWithPath: $0) })
    if let cancelAfter { DispatchQueue.global().asyncAfter(deadline: .now() + cancelAfter) { job.cancel() } }
    var lastShown = -1
    job.onProgress = { p in let pct = Int(p * 100); if pct / 25 != lastShown / 25 { lastShown = pct; print("  progress \(pct)%") } }
    let outcome = JobRunner.execute(job, options: options)
    outcome.failures.forEach { print("  ✗ \(URL(fileURLWithPath: $0.file).lastPathComponent): \($0.reason)") }
    let r = outcome.result
    print(r.isError ? "Error: \(r.message)" : r.message); r.outputs.forEach { print("  → \($0.path)") }
    exit(r.isError ? 1 : 0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
