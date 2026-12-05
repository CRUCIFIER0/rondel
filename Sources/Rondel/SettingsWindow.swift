import AppKit
import ServiceManagement
import Speech
import SwiftUI

// MARK: - Panes

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, output, quality, sounds, permissions, history, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .output: "Output"
        case .quality: "Quality"
        case .sounds: "Sounds"
        case .permissions: "Permissions & Tools"
        case .history: "History"
        case .about: "About Rondel"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .output: "folder.fill"
        case .quality: "slider.horizontal.3"
        case .sounds: "speaker.wave.2.fill"
        case .permissions: "lock.shield.fill"
        case .history: "clock.arrow.circlepath"
        case .about: "info.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .general: .gray
        case .output: .blue
        case .quality: .orange
        case .sounds: .pink
        case .permissions: .green
        case .history: .indigo
        case .about: OrbitCommand.accent
        }
    }
}

struct SettingsView: View {
    @State var pane: SettingsPane? = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $pane) { p in
                Label { Text(p.title) } icon: { PaneIcon(pane: p) }
                    .tag(p)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: GeneralPane()
                case .output: OutputPane()
                case .quality: QualityPane()
                case .sounds: SoundsPane()
                case .permissions: PermissionsPane()
                case .history: HistoryPane()
                case .about: AboutPane()
                }
            }
            .formStyle(.grouped)
            .navigationTitle((pane ?? .general).title)
        }
        .frame(minWidth: 760, minHeight: 540)
    }
}

/// Coloured rounded-square icon, like System Settings.
private struct PaneIcon: View {
    let pane: SettingsPane
    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - General

private struct GeneralPane: View {
    @AppStorage(Prefs.Key.triggerShift) private var shift = true
    @AppStorage(Prefs.Key.triggerCommand) private var command = true
    @AppStorage(Prefs.Key.triggerOption) private var option = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                TriggerRow(key: "⇧", title: "Shift + right-click", detail: "Convert to another format", isOn: $shift)
                TriggerRow(key: "⌘", title: "Command + right-click", detail: "Tools for that file type", isOn: $command)
                TriggerRow(key: "⌥", title: "Option + right-click", detail: "Any file or folder: summarize, zip, rename…", isOn: $option)
            } header: {
                Text("Open the ring with")
            } footer: {
                Text(!shift && !command && !option
                     ? "All rings are off — Rondel won't respond to right-clicks."
                     : "Turned-off shortcuts go back to Finder's normal behaviour. Control-click always shows Finder's menu.")
                    .foregroundStyle(!shift && !command && !option ? .orange : .secondary)
            }

            Section("Startup") {
                Toggle(isOn: $launchAtLogin) {
                    Text("Open Rondel at login")
                    Text("Keeps the rings available after you restart your Mac.")
                }
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.orange) }
            }

            Section("Help") {
                LabeledContent("Welcome Guide") {
                    Button("Show Guide") { OnboardingWindow.show() }
                }
                LabeledContent("History of actions") {
                    Button("Open History") { HistoryWindow.show() }
                }
            }
        }
    }
}

private struct TriggerRow: View {
    let key: String, title: String, detail: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                Text(key)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? OrbitCommand.accent : .secondary)
                    .frame(width: 30, height: 30)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Output

private struct OutputPane: View {
    @State private var useFolder = OutputSettings.useFolder
    @State private var folder = OutputSettings.folder
    @AppStorage(Prefs.Key.revealWhenDone) private var reveal = false
    @AppStorage(Prefs.Key.playDoneSound) private var sound = true

    var body: some View {
        Form {
            Section {
                Picker("Save results", selection: $useFolder) {
                    Text("Next to the original file").tag(false)
                    Text("In one folder").tag(true)
                }
                .pickerStyle(.radioGroup)
                .onChange(of: useFolder) { _, on in
                    if on && OutputSettings.folder == nil {
                        if !OutputSettings.chooseFolder() { useFolder = false }
                    } else {
                        OutputSettings.useFolder = on
                    }
                    folder = OutputSettings.folder
                }

                if useFolder, let folder {
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                            .resizable().frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.lastPathComponent).font(.headline)
                            Text((folder.path as NSString).abbreviatingWithTildeInPath)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Change…") { if OutputSettings.chooseFolder() { self.folder = OutputSettings.folder } }
                        Button("Show in Finder") {
                            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folder)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Where new files go")
            } footer: {
                Text(useFolder
                     ? "Every result lands in this folder. If a name is taken, a number is added — nothing is ever overwritten."
                     : "Results appear right beside the file you clicked, e.g. “photo.jpg” → “photo.webp”. Originals are never changed.")
            }

            Section("When an action finishes") {
                Toggle(isOn: $reveal) {
                    Text("Show the result in Finder")
                    Text("Selects the new file so you can use it straight away.")
                }
                Toggle(isOn: $sound) {
                    Text("Play a sound")
                    Text("A soft pop on success, a gentle alert if something failed.")
                }
            }
        }
    }
}

// MARK: - Quality

private struct QualityPane: View {
    @AppStorage(Prefs.Key.imageQuality) private var imageQuality = 85.0
    @AppStorage(Prefs.Key.imageCompression) private var imageCompression = Prefs.Strength.balanced.rawValue
    @AppStorage(Prefs.Key.videoCompression) private var videoCompression = Prefs.Strength.balanced.rawValue
    @AppStorage(Prefs.Key.videoMaxEdge) private var videoMaxEdge = 1920
    @AppStorage(Prefs.Key.audioBitrate) private var audioBitrate = 96
    @AppStorage(Prefs.Key.pdfCompression) private var pdfCompression = Prefs.Strength.balanced.rawValue

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        Slider(value: $imageQuality, in: 40...100, step: 5)
                        Text("\(Int(imageQuality))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                } label: {
                    Text("Conversion quality")
                    Text("For JPG, HEIC, AVIF and WEBP").font(.caption).foregroundStyle(.secondary)
                }
                StrengthPicker(title: "Compress", selection: $imageCompression,
                               detail: ["Barely noticeable, smaller files", "Good balance (recommended)", "Smallest files, visible softening"])
            } header: { Label("Images", systemImage: "photo") }

            Section {
                StrengthPicker(title: "Compress", selection: $videoCompression,
                               detail: ["Near-original quality", "Good balance (recommended)", "Smallest files"])
                Picker("Shrink large videos to", selection: $videoMaxEdge) {
                    Text("Keep original size").tag(0)
                    Text("4K (3840 px)").tag(3840)
                    Text("1080p (1920 px)").tag(1920)
                    Text("720p (1280 px)").tag(1280)
                }
            } header: { Label("Video", systemImage: "film") }

            Section {
                Picker("Compress to", selection: $audioBitrate) {
                    Text("64 kbps · voice").tag(64)
                    Text("96 kbps · podcasts (recommended)").tag(96)
                    Text("128 kbps · music").tag(128)
                    Text("160 kbps · high quality").tag(160)
                }
            } header: { Label("Audio", systemImage: "waveform") }

            Section {
                StrengthPicker(title: "Compress", selection: $pdfCompression,
                               detail: ["Sharp images, modest savings", "Good balance (recommended)", "Smallest files, softer images"])
            } header: { Label("PDF", systemImage: "doc.richtext") } footer: {
                HStack {
                    Text("Text in PDFs always stays sharp — only pictures are re-compressed.")
                    Spacer()
                    Button("Restore Defaults") {
                        imageQuality = 85; imageCompression = "balanced"; videoCompression = "balanced"
                        videoMaxEdge = 1920; audioBitrate = 96; pdfCompression = "balanced"
                    }
                }
            }
        }
    }
}

private struct StrengthPicker: View {
    let title: String
    @Binding var selection: String
    let detail: [String]

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 4) {
                Picker(title, selection: $selection) {
                    ForEach(Prefs.Strength.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                Text(detail[Prefs.Strength.allCases.firstIndex { $0.rawValue == selection } ?? 1])
                    .font(.caption).foregroundStyle(.secondary)
            }
        } label: { Text(title) }
    }
}

// MARK: - Sounds

private struct SoundsPane: View {
    @AppStorage("hoverSoundsEnabled") private var enabled = true
    @AppStorage("hoverSoundStyle") private var style = HoverSound.Style.wood.rawValue
    @AppStorage("hoverSoundVolume") private var volume = HoverSound.Volume.medium.rawValue

    private let symbols: [HoverSound.Style: String] = [
        .tick: "metronome.fill", .soft: "cloud.fill", .glass: "wineglass.fill", .wood: "tree.fill", .bubble: "bubbles.and.sparkles.fill",
    ]

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) {
                    Text("Play a sound when pointing at a slice")
                    Text("A tiny tactile click as you move around the ring.")
                }
                .onChange(of: enabled) { _, on in if on { HoverSound.shared.preview() } }
            }

            Section("Sound") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    ForEach(HoverSound.Style.allCases, id: \.self) { s in
                        let picked = s.rawValue == style
                        Button {
                            style = s.rawValue
                            HoverSound.shared.preview()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: symbols[s] ?? "speaker.wave.2.fill")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(picked ? .white : OrbitCommand.accent)
                                Text(s.rawValue.capitalized).font(.callout.weight(.semibold))
                                    .foregroundStyle(picked ? .white : .primary)
                                Text(s.title.components(separatedBy: "— ").last ?? "")
                                    .font(.caption2)
                                    .foregroundStyle(picked ? .white.opacity(0.85) : .secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 82)
                            .background(picked ? AnyShapeStyle(OrbitCommand.accent.gradient) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
            }

            Section {
                Picker("Volume", selection: $volume) {
                    ForEach(HoverSound.Volume.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: volume) { _, _ in HoverSound.shared.preview() }
                .disabled(!enabled)
            } footer: {
                Text("Click a sound to hear it. Greyed-out slices play a softer, lower version.")
            }
        }
    }
}

// MARK: - Permissions & tools

private struct PermissionsPane: View {
    @State private var accessibility = Permissions.accessibility
    @State private var finder: Permissions.State = .notAsked
    @State private var speech = SFSpeechRecognizer.authorizationStatus()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                StatusRow(title: "Accessibility", detail: "Notices ⇧/⌘/⌥ + right-click in Finder",
                          state: accessibility ? .ok : .needed, button: accessibility ? nil : "Open Settings") {
                    Permissions.requestAccessibility()
                    AppDelegate.openPrivacy("Privacy_Accessibility")
                }
                StatusRow(title: "Finder", detail: "Reads which files you selected",
                          state: finder == .granted ? .ok : .needed,
                          button: finder == .granted ? nil : (finder == .denied ? "Open Settings" : "Allow")) {
                    if finder == .denied { AppDelegate.openPrivacy("Privacy_Automation") }
                    else { DispatchQueue.global().async { let s = Permissions.finder(ask: true); DispatchQueue.main.async { finder = s } } }
                }
                StatusRow(title: "Speech Recognition", detail: "Only for Bleep and summarizing recordings",
                          state: speech == .authorized ? .ok : .optional,
                          button: speech == .denied ? "Open Settings" : nil) {
                    AppDelegate.openPrivacy("Privacy_SpeechRecognition")
                }
            } header: { Text("Permissions") } footer: {
                Text("Everything runs on your Mac. Rondel never uploads your files.")
            }

            Section("Built-in engines") {
                toolRow(.ffmpeg, title: "ffmpeg", detail: "Video & audio")
                toolRow(.pandoc, title: "pandoc", detail: "Markdown, EPUB, Word")
                toolRow(.cwebp, title: "WebP encoder", detail: "WEBP images")
                StatusRow(title: "Apple Intelligence", detail: "AI summaries (otherwise a quick built-in summary)",
                          state: Summarizer.aiAvailable ? .ok : .optional, button: nil) {}
            }

            Section {
                StatusRow(title: "Pages", detail: "Export to .pages", state: AppCheck.pages ? .ok : .optional,
                          button: AppCheck.pages ? nil : "Get Pages") { openAppStore("id409201541") }
                StatusRow(title: "Keynote or LibreOffice", detail: "Convert presentations",
                          state: AppCheck.keynote || ExternalTool.soffice.isAvailable ? .ok : .optional,
                          button: AppCheck.keynote ? nil : "Get Keynote") { openAppStore("id409183694") }
            } header: { Text("Optional apps") } footer: {
                Text("Missing apps only grey out the few slices that need them.")
            }
        }
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in refresh() }
    }

    private func refresh() {
        accessibility = Permissions.accessibility
        speech = SFSpeechRecognizer.authorizationStatus()
        DispatchQueue.global().async { let s = Permissions.finder(); DispatchQueue.main.async { finder = s } }
    }

    private func toolRow(_ tool: ExternalTool, title: String, detail: String) -> some View {
        let path = tool.path
        let bundled = path?.hasPrefix(Bundle.main.bundlePath) == true
        return StatusRow(title: title, detail: path == nil ? "\(detail) · not found" : "\(detail) · \(bundled ? "built in" : "from Homebrew")",
                         state: path == nil ? .needed : .ok, button: nil) {}
    }

    private func openAppStore(_ id: String) {
        NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/\(id)")!)
    }
}

private struct StatusRow: View {
    enum State { case ok, needed, optional }
    let title: String, detail: String
    let state: State
    let button: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state == .ok ? "checkmark.circle.fill" : state == .needed ? "exclamationmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(state == .ok ? .green : state == .needed ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let button { Button(button, action: action) }
            else if state == .ok { Text("Ready").font(.caption).foregroundStyle(.secondary) }
            else if state == .optional { Text("Optional").font(.caption).foregroundStyle(.tertiary) }
        }
    }
}

// MARK: - History

private struct HistoryPane: View {
    @AppStorage(Prefs.Key.historyLimit) private var limit = 500
    @ObservedObject private var history = History.shared
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Picker("Remember the last", selection: $limit) {
                    Text("100 actions").tag(100)
                    Text("500 actions").tag(500)
                    Text("1,000 actions").tag(1000)
                    Text("2,000 actions").tag(2000)
                }
                LabeledContent("Saved now", value: "\(history.entries.count) actions")
            } footer: {
                Text("History lists what ran, on which files, how long it took and how much space it saved. It stays on this Mac.")
            }
            Section {
                HStack {
                    Button("Open History") { HistoryWindow.show() }
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClear = true }
                        .disabled(history.entries.isEmpty)
                }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        } message: {
            Text("This removes the list of past actions. Your files aren't touched.")
        }
    }
}

// MARK: - About

private struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            Text("Rondel").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("Hold ⇧, ⌘ or ⌥ and right-click any file in Finder.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Welcome Guide") { OnboardingWindow.show() }
                Button("Open Log") { NSWorkspace.shared.open(Log.url) }
            }
            .buttonStyle(.glass)
            .padding(.top, 6)
            Spacer()
            Text("Video and audio by FFmpeg · documents by pandoc · both GPL, bundled unmodified.")
                .font(.caption2).foregroundStyle(.tertiary)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Window

final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var current: SettingsWindow?
    private var window: NSWindow?

    static func show(_ pane: SettingsPane = .general) {
        if let w = current?.window {
            w.contentView = NSHostingView(rootView: SettingsView(pane: pane))
            NSApp.activate(); w.makeKeyAndOrderFront(nil)
            return
        }
        let controller = SettingsWindow()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 580),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Rondel Settings"
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(pane: pane))
        window.setFrameAutosaveName("RondelSettings")
        window.center()
        window.delegate = controller
        controller.window = window
        current = controller
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { Self.current = nil }
}
