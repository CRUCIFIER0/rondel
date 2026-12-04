import AppKit
import CryptoKit
import Quartz
import SwiftUI

// MARK: - Commands

/// ⌥ ring (and ⌘ for types without their own tools): works on any file.
enum FileTool: String, CaseIterable {
    case summarize, zip, copyPath, rename, airdrop, hash, quickLook, reveal

    var title: String {
        switch self {
        case .summarize: "Summarize"
        case .zip:       "Compress to ZIP"
        case .copyPath:  "Copy Path"
        case .rename:    "Rename"
        case .airdrop:   "Share via AirDrop"
        case .hash:      "Copy SHA-256"
        case .quickLook: "Quick Look"
        case .reveal:    "Reveal in Finder"
        }
    }
    var caption: String {
        switch self {
        case .summarize: "SUMMARIZE"; case .zip: "ZIP"; case .copyPath: "COPY PATH"; case .rename: "RENAME"
        case .airdrop: "AIRDROP"; case .hash: "HASH"; case .quickLook: "QUICK LOOK"; case .reveal: "REVEAL"
        }
    }
    var symbol: String {
        switch self {
        case .summarize: "text.append"
        case .zip:       "doc.zipper"
        case .copyPath:  "link"
        case .rename:    "character.cursor.ibeam"
        case .airdrop:   "airplayaudio"
        case .hash:      "number"
        case .quickLook: "eye"
        case .reveal:    "folder"
        }
    }
}

/// Folder ring.
enum FolderTool: String, CaseIterable {
    case zip, batchConvert, flatten, largestFiles, copyPath, rename

    var title: String {
        switch self {
        case .zip:          "Compress to ZIP"
        case .batchConvert: "Convert Everything Inside"
        case .flatten:      "Flatten"
        case .largestFiles: "Largest Files"
        case .copyPath:     "Copy Path"
        case .rename:       "Rename"
        }
    }
    var caption: String {
        switch self {
        case .zip: "ZIP"; case .batchConvert: "CONVERT ALL"; case .flatten: "FLATTEN"
        case .largestFiles: "LARGEST"; case .copyPath: "COPY PATH"; case .rename: "RENAME"
        }
    }
    var symbol: String {
        switch self {
        case .zip:          "doc.zipper"
        case .batchConvert: "arrow.triangle.2.circlepath"
        case .flatten:      "square.3.layers.3d.down.right"
        case .largestFiles: "chart.bar.xaxis"
        case .copyPath:     "link"
        case .rename:       "character.cursor.ibeam"
        }
    }
}

// MARK: - Format resolution (shared by folder batch convert and Shortcuts)

enum FormatResolver {
    /// The command that converts a file of `kind` to the format with extension `target`, if Rondel can.
    static func command(for kind: FileKind, to target: String) -> OrbitCommand? {
        let t = target.lowercased()
        switch kind {
        case .image:
            if let f = ImageFormat.allCases.first(where: { $0.fileExtension == t || "\($0)" == t }) { return .convert(f) }
        case .pdf:
            if let f = PDFConvertFormat(rawValue: t) { return .pdfConvert(f) }
            if t == "jpeg" { return .pdfConvert(.jpg) }
        case .video, .audio:
            if let f = MediaFormat(ext: t) { return .media(f) }
        case .document, .epub:
            if let f = DocFormat(ext: t) { return .doc(f) }
        case .spreadsheet:
            if let f = SheetFormat(rawValue: t) { return .sheet(f) }
        case .presentation:
            if let f = SlideFormat(rawValue: t) { return .slides(f) }
        case .subtitle:
            if let f = SubtitleFormat(rawValue: t) { return .subtitle(f) }
        case .archive:
            if let f = ArchiveFormat(rawValue: t == "tgz" || t == "gz" ? "gzip" : t) { return .archive(f) }
        case .folder, .other:
            break
        }
        if t == "zip" { return .file(.zip) }
        return nil
    }
}

// MARK: - File actions

enum FileTools {
    /// One ZIP for everything selected ("name.zip" for one item, "Archive.zip" for several).
    static func zip(_ files: [URL]) throws -> WorkResult {
        guard let first = files.first else { throw WorkError("Nothing selected") }
        let parent = first.deletingLastPathComponent()
        let name = files.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        let out = FileOps.unique(parent.appendingPathComponent("\(name).zip"))
        let sameParent = files.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL }
        if sameParent {
            try Shell.run("/usr/bin/zip", ["-r", "-y", "-X", "-q", out.path] + files.map(\.lastPathComponent), cwd: parent)
        } else {
            try Shell.run("/usr/bin/zip", ["-r", "-y", "-X", "-q", out.path] + files.map(\.path))
        }
        let before = files.reduce(Int64(0)) { $0 + FileOps.totalSize($1) }, after = FileOps.size(out)
        let fmt = ByteCountFormatter()
        return WorkResult(message: "Zipped \(files.count == 1 ? "“\(first.lastPathComponent)”" : "\(files.count) items") · \(fmt.string(fromByteCount: before)) → \(fmt.string(fromByteCount: after))",
                          outputs: [out])
    }

    /// SHA-256 of each file, copied to the clipboard.
    static func hash(_ files: [URL]) throws -> WorkResult {
        var lines: [String] = []
        for (i, url) in files.enumerated() {
            Job.current?.beginFile(i, of: files.count)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue { throw WorkError("Can't hash a folder — zip it first") }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let total = max(Double(FileOps.size(url)), 1)
            var hasher = SHA256(), read = 0.0
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
                try Job.checkCancelled()
                hasher.update(data: chunk)
                read += Double(chunk.count)
                Job.current?.report(read / total)
            }
            let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            lines.append(files.count == 1 ? hex : "\(hex)  \(url.lastPathComponent)")
        }
        let text = lines.joined(separator: "\n")
        FileOps.onMain {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        let shown = files.count == 1 ? "SHA-256 \(text.prefix(12))… copied" : "Copied SHA-256 of \(files.count) files"
        return WorkResult(message: shown)
    }

    /// One file: new name (extension kept unless typed). Several: a pattern where ### becomes 001, 002…
    static func rename(_ files: [URL], to pattern: String) throws -> WorkResult {
        let fm = FileManager.default
        var outputs: [URL] = []
        let sorted = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for (i, url) in sorted.enumerated() {
            let isFolder = url.hasDirectoryPath
            var name: String
            if sorted.count == 1 {
                name = pattern
            } else if let run = pattern.range(of: "#+", options: .regularExpression) {
                let width = pattern[run].count
                name = pattern.replacingCharacters(in: run, with: String(format: "%0\(width)d", i + 1))
            } else {
                name = "\(pattern) \(i + 1)"
            }
            if !isFolder, !url.pathExtension.isEmpty, URL(fileURLWithPath: name).pathExtension.isEmpty {
                name += ".\(url.pathExtension)"
            }
            let target = url.deletingLastPathComponent().appendingPathComponent(name)
            if target.standardizedFileURL == url.standardizedFileURL { outputs.append(url); continue }
            if fm.fileExists(atPath: target.path) { throw WorkError("“\(name)” already exists") }
            try fm.moveItem(at: url, to: target)
            outputs.append(target)
        }
        return WorkResult(message: outputs.count == 1 ? "Renamed to “\(outputs[0].lastPathComponent)”" : "Renamed \(outputs.count) items",
                          outputs: outputs)
    }

    // Instant actions on the main thread

    static func copyPath(_ files: [URL]) -> String {
        let text = files.map(\.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return files.count == 1 ? "Copied path" : "Copied \(files.count) paths"
    }

    static func airdrop(_ files: [URL]) -> Bool {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: files) else { return false }
        NSApp.activate()
        service.perform(withItems: files)
        return true
    }

    static func quickLook(_ files: [URL]) { QuickLookController.shared.show(files) }
}

/// Feeds Finder files to the system Quick Look panel.
final class QuickLookController: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLookController()
    private var items: [URL] = []

    func show(_ urls: [URL]) {
        items = urls
        NSApp.activate()
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { items[index] as NSURL }
}

// MARK: - Folder actions

enum FolderWorker {
    /// Regular files inside a folder (recursively), skipping hidden files and package contents.
    static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        return e.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: Set(keys)).isRegularFile) == true }
    }

    struct Plan { let label: String; let key: String }

    /// What "Convert Everything Inside" can offer, based on what the folders contain.
    static func plans(for folders: [URL]) -> [Plan] {
        let all = folders.flatMap(files(in:))
        let counts = Dictionary(grouping: all, by: FileKind.init).mapValues(\.count)
        var plans: [Plan] = []
        func add(_ kind: FileKind, _ noun: String, _ formats: [String]) {
            guard let n = counts[kind], n > 0 else { return }
            for f in formats { plans.append(Plan(label: "\(noun) → \(f.uppercased())  (\(n))", key: "\(kind):\(f)")) }
        }
        add(.image, "Images", ["jpg", "png", "webp", "heic"])
        add(.video, "Videos", ["mp4", "gif"])
        add(.audio, "Audio", ["mp3", "m4a"])
        add(.document, "Documents", ["pdf", "docx"])
        add(.pdf, "PDFs", ["docx", "txt"])
        add(.spreadsheet, "Spreadsheets", ["csv", "pdf"])
        return plans
    }

    /// Converts every matching file inside, writing results to "<folder> (converted)/<same sub-path>".
    static func batchConvert(_ folders: [URL], plan key: String) throws -> WorkResult {
        let parts = key.split(separator: ":").map(String.init)
        guard parts.count == 2 else { throw WorkError("Nothing chosen") }
        let (kindName, target) = (parts[0], parts[1])
        var outputs: [URL] = []
        var failures: [WorkFailure] = []
        var done = 0
        let fm = FileManager.default

        for folder in folders {
            let matching = files(in: folder).filter { "\(FileKind($0))" == kindName }
            let root = FileOps.unique(folder.deletingLastPathComponent()
                .appendingPathComponent("\(folder.lastPathComponent) (\(target.uppercased()))"))
            for (i, file) in matching.enumerated() {
                try Job.checkCancelled()
                Job.current?.beginFile(i, of: matching.count)
                guard let command = FormatResolver.command(for: FileKind(file), to: target) else { continue }
                if FormatResolver.isAlready(file, target) { continue }
                do {
                    let r = try Workers.run(command, files: [file], options: .none)
                    if r.isError { failures.append(.init(file: file.path, reason: r.message)); continue }
                    // Move results into the mirror folder, keeping the sub-folder structure.
                    let relative = file.deletingLastPathComponent().path.dropFirst(folder.path.count)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let destDir = relative.isEmpty ? root : root.appendingPathComponent(relative)
                    try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                    for o in r.outputs {
                        let dest = FileOps.unique(destDir.appendingPathComponent(o.lastPathComponent))
                        try fm.moveItem(at: o, to: dest)
                    }
                    done += 1
                } catch is CancelledError {
                    throw CancelledError()
                } catch {
                    failures.append(.init(file: file.path, reason: error.localizedDescription))
                }
            }
            if fm.fileExists(atPath: root.path) { outputs.append(root) }
        }
        let noun = FileKind.noun(kindName: kindName, count: done)
        var message = "Converted \(done) \(noun) to \(target.uppercased())"
        if !failures.isEmpty { message += " · \(failures.count) failed" }
        var r = WorkResult(message: message, outputs: outputs, isError: done == 0 && !failures.isEmpty)
        r.failures = failures
        r.processedCount = done
        return r
    }

    /// Copies every file from all sub-folders into one flat sibling folder (APFS clones: no extra space).
    static func flatten(_ folder: URL) throws -> WorkResult {
        let all = files(in: folder)
        guard !all.isEmpty else { throw WorkError("“\(folder.lastPathComponent)” has no files") }
        let out = FileOps.unique(folder.deletingLastPathComponent().appendingPathComponent("\(folder.lastPathComponent) (flattened)"))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (i, f) in all.enumerated() {
            try Job.checkCancelled()
            Job.current?.report(Double(i) / Double(all.count))
            try FileManager.default.copyItem(at: f, to: FileOps.unique(out.appendingPathComponent(f.lastPathComponent)))
        }
        return WorkResult(message: "Flattened \(all.count) files", outputs: [out])
    }

    struct Big: Identifiable { let id = UUID(); let url: URL; let size: Int64 }

    static func largest(in folders: [URL], limit: Int = 40) -> (items: [Big], total: Int64, count: Int) {
        var all: [Big] = []
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        for folder in folders {
            guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { continue }
            for case let f as URL in e {
                guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                let size = Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
                total += size
                all.append(Big(url: f, size: size))
            }
        }
        let count = all.count
        all.sort { $0.size > $1.size }
        return (Array(all.prefix(limit)), total, count)
    }
}

extension FormatResolver {
    static func isAlready(_ url: URL, _ target: String) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == target || (ext == "jpeg" && target == "jpg") || (ext == "jpg" && target == "jpeg")
    }
}

// MARK: - Largest files window

struct LargestFilesView: View {
    let folders: [URL]
    let items: [FolderWorker.Big]
    let total: Int64
    let count: Int
    private let fmt = ByteCountFormatter()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(folders.count == 1 ? folders[0].lastPathComponent : "\(folders.count) folders")
                        .font(.title2.weight(.semibold))
                    Text("\(fmt.string(fromByteCount: total)) in \(count) files · largest \(items.count) shown")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()
            List(items) { item in
                let share = total > 0 ? Double(item.size) / Double(items.first?.size ?? 1) : 0
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        GeometryReader { g in
                            Capsule().fill(OrbitCommand.accent.gradient).frame(width: max(4, g.size.width * share), height: 5)
                        }
                        .frame(height: 5)
                        Text(relative(item.url)).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                    }
                    Text(fmt.string(fromByteCount: item.size))
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .frame(width: 80, alignment: .trailing)
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                .padding(.vertical, 3)
            }
        }
        .frame(minWidth: 620, minHeight: 480)
    }

    private func relative(_ url: URL) -> String {
        for f in folders where url.path.hasPrefix(f.path) {
            return f.lastPathComponent + url.deletingLastPathComponent().path.dropFirst(f.path.count)
        }
        return url.deletingLastPathComponent().path
    }
}

enum LargestFilesWindow {
    private static var windows: [NSWindow] = []

    static func show(_ folders: [URL], at point: CGPoint) {
        Toast.shared.showWorking("Measuring folder…", at: point)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = FolderWorker.largest(in: folders)
            DispatchQueue.main.async {
                Toast.shared.finish(WorkResult(message: "\(ByteCountFormatter().string(fromByteCount: result.total)) in \(result.count) files"),
                                    tint: OrbitCommand.accent)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                                      styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                      backing: .buffered, defer: false)
                window.title = "Largest Files"
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: LargestFilesView(folders: folders, items: result.items,
                                                                              total: result.total, count: result.count))
                window.center()
                windows.append(window)
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}

// MARK: - Rename prompt

extension Prompt {
    /// Returns the new name (one item) or numbering pattern (several), or nil if cancelled.
    static func rename(_ files: [URL]) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        let single = files.count == 1
        alert.messageText = single ? "Rename “\(files[0].lastPathComponent)”" : "Rename \(files.count) items"
        alert.informativeText = single ? "The extension is kept if you leave it off."
                                       : "Use ### where the number goes (e.g. “Trip ###” → Trip 001, Trip 002…). Extensions are kept."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = single ? files[0].deletingPathExtension().lastPathComponent : "\(files[0].deletingLastPathComponent().lastPathComponent) ###"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.contains("/") ? nil : name
    }
}
