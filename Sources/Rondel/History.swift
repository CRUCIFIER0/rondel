import AppKit
import SwiftUI

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var date: Date
    var title: String
    var message: String
    var files: [String]
    var outputs: [String]
    var duration: Double
    var bytesIn: Int64
    var bytesOut: Int64
    var failures: [WorkFailure]
    var cancelled: Bool
    var isError: Bool

    var status: Status {
        if cancelled { return .cancelled }
        if isError { return .failed }
        return failures.isEmpty ? .ok : .partial
    }
    enum Status { case ok, partial, failed, cancelled }

    var savedBytes: Int64? { bytesOut > 0 && bytesIn > bytesOut ? bytesIn - bytesOut : nil }
}

/// Every job Rondel has run, newest first. Stored in ~/Library/Application Support/Rondel/history.json.
final class History: ObservableObject {
    static let shared = History()
    @Published private(set) var entries: [HistoryEntry] = []
    private var limit: Int { Prefs.historyLimit }

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rondel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    private init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder.history.decode([HistoryEntry].self, from: data) {
            entries = saved
        }
    }

    @discardableResult
    func record(job: Job, outcome: JobOutcome) -> UUID {
        let entry = HistoryEntry(id: job.id, date: job.started, title: job.command.title, message: outcome.result.message,
                                 files: job.files.map(\.path), outputs: outcome.result.outputs.map(\.path),
                                 duration: outcome.duration, bytesIn: outcome.bytesIn, bytesOut: outcome.bytesOut,
                                 failures: outcome.failures, cancelled: outcome.cancelled, isError: outcome.result.isError)
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
        return entry.id
    }

    func clear() { entries = []; save() }

    private func save() {
        let snapshot = entries
        let target = url
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder.history.encode(snapshot) { try? data.write(to: target, options: .atomic) }
        }
    }
}

private extension JSONEncoder {
    static var history: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
private extension JSONDecoder {
    static var history: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

// MARK: - Window

struct HistoryView: View {
    @ObservedObject var history = History.shared
    @State var selection: UUID?
    @State private var search = ""

    private var filtered: [HistoryEntry] {
        guard !search.isEmpty else { return history.entries }
        return history.entries.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.files.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $selection) { entry in
                HistoryRow(entry: entry).tag(entry.id)
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search actions or files")
            .navigationSplitViewColumnWidth(min: 260, ideal: 300)
            .overlay {
                if history.entries.isEmpty {
                    ContentUnavailableView("No history yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Actions you run from the ring show up here."))
                }
            }
            .toolbar {
                ToolbarItem {
                    Button("Clear", systemImage: "trash") { history.clear(); selection = nil }
                        .disabled(history.entries.isEmpty)
                        .help("Clear history")
                }
            }
        } detail: {
            if let id = selection, let entry = history.entries.first(where: { $0.id == id }) {
                HistoryDetail(entry: entry)
            } else {
                ContentUnavailableView("Select an action", systemImage: "sidebar.left")
            }
        }
        .frame(minWidth: 760, minHeight: 460)
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    var body: some View {
        HStack(spacing: 10) {
            StatusIcon(status: entry.status)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.system(size: 13, weight: .semibold))
                Text(entry.files.count == 1 ? URL(fileURLWithPath: entry.files[0]).lastPathComponent : "\(entry.files.count) files")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(entry.date, format: .relative(presentation: .numeric))
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }
}

private struct StatusIcon: View {
    let status: HistoryEntry.Status
    var body: some View {
        let (name, color): (String, Color) = switch status {
        case .ok: ("checkmark.circle.fill", .green)
        case .partial: ("exclamationmark.circle.fill", .orange)
        case .failed: ("xmark.octagon.fill", .red)
        case .cancelled: ("stop.circle.fill", .secondary)
        }
        return Image(systemName: name).foregroundStyle(color).font(.system(size: 16))
    }
}

private struct HistoryDetail: View {
    let entry: HistoryEntry
    private let bytes = ByteCountFormatter()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    StatusIcon(status: entry.status).font(.system(size: 26))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.title2.weight(.semibold))
                        Text(entry.message).foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    stat("When", entry.date.formatted(date: .abbreviated, time: .shortened))
                    stat("Took", Duration.seconds(entry.duration).formatted(.units(allowed: [.minutes, .seconds, .milliseconds], width: .abbreviated, maximumUnitCount: 2)))
                    stat("Files", "\(entry.files.count)")
                    if let saved = entry.savedBytes { stat("Saved", bytes.string(fromByteCount: saved)) }
                    else if entry.bytesOut > 0 { stat("Output", bytes.string(fromByteCount: entry.bytesOut)) }
                }

                if !entry.failures.isEmpty {
                    section("Failed (\(entry.failures.count))") {
                        ForEach(entry.failures, id: \.self) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: f.file).lastPathComponent).font(.callout.weight(.medium))
                                Text(f.reason).font(.caption).foregroundStyle(.orange)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if !entry.outputs.isEmpty {
                    section("Created (\(entry.outputs.count))") { fileList(entry.outputs) }
                }
                section("Input (\(entry.files.count))") { fileList(entry.files) }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func fileList(_ paths: [String]) -> some View {
        ForEach(paths.prefix(200), id: \.self) { path in
            let exists = FileManager.default.fileExists(atPath: path)
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                Text(URL(fileURLWithPath: path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(exists ? .primary : .tertiary)
                Spacer()
                if exists {
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                        .buttonStyle(.link).font(.caption)
                } else {
                    Text("moved or deleted").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

final class HistoryWindow: NSObject, NSWindowDelegate {
    private static var shared: HistoryWindow?
    private var window: NSWindow?

    static func show(selecting id: UUID? = nil) {
        if let existing = shared, let w = existing.window {
            w.contentView = NSHostingView(rootView: HistoryView(selection: id ?? History.shared.entries.first?.id))
            NSApp.activate(); w.makeKeyAndOrderFront(nil)
            return
        }
        let controller = HistoryWindow()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Rondel History"
        window.contentView = NSHostingView(rootView: HistoryView(selection: id ?? History.shared.entries.first?.id))
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("RondelHistory")
        window.delegate = controller
        controller.window = window
        shared = controller
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { Self.shared = nil }
}
