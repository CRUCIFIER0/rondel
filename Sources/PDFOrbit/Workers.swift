import AppKit

/// One entry point for every ring command: ask for input (main thread), describe progress, run (background).
enum Workers {
    /// Collects input the command needs. Returns nil if the user cancelled.
    static func options(for command: OrbitCommand, files: [URL]) -> ActionOptions? {
        switch command {
        case .pdf(.protect):
            return Prompt.password(title: "Protect with password",
                                   info: "Anyone opening the PDF will need this password.", confirm: true).map { .password($0) }
        case .pdf(.unlock):
            // Owner-password-only PDFs open without a password; still allow removing restrictions.
            guard files.contains(where: PDFWorker.isLocked) else { return ActionOptions.password("") }
            return Prompt.password(title: "Unlock PDF", info: "Enter the PDF's current password.", confirm: false).map { .password($0) }

        case .video(.trim), .audio(.trim):
            let duration = (try? MediaWorker.probe(files[0]).duration) ?? 0
            guard duration > 0 else { return ActionOptions.none }
            return Prompt.timeRange("Trim “\(files[0].lastPathComponent)”", duration: duration).map { .range(start: $0.0, end: $0.1) }
        case .video(.crop):
            return Prompt.choose("Crop video", "Choose a shape. Crops are centred.", options: MediaWorker.cropChoices).map { .choice($0) }
        case .video(.speed):
            return Prompt.choose("Change speed", "Audio pitch is preserved.", options: MediaWorker.speedChoices, defaultIndex: 3).map { .choice($0) }
        case .video(.snapshot):
            return Prompt.choose("Snapshot", "Save still frames as images.", options: MediaWorker.snapshotChoices).map { .choice($0) }
        case .video(.split):
            return Prompt.choose("Split video", "Each part is re-encoded so the cuts land exactly.",
                                 options: MediaWorker.splitChoices).map { .choice($0) }
        case .audio(.channels):
            return Prompt.choose("Channels", "Choose how to remix the channels.", options: MediaWorker.channelChoices).map { .choice($0) }
        default:
            return ActionOptions.none
        }
    }

    static func progress(_ command: OrbitCommand, files: [URL]) -> String {
        let n = files.count
        switch command {
        case .pdf(let a):     return PDFWorker.progressText(for: a, count: n)
        case .pdfConvert(let f): return f == .xlsx ? "Finding tables…" : "Converting to \(f.label)…"
        case .convert, .image: return ImageWorker.progressText(command, count: n)
        case .media(let f):   return "Converting to \(f.label)…"
        case .video(let t):   return t == .redact ? "Finding faces in every frame…" : "\(t.title)…"
        case .audio(let t):   return t == .bleep ? "Listening for profanity…" : "\(t.title)…"
        case .doc(let f):     return "Converting to \(f.label)…"
        case .slides(let f):  return "Exporting slides to \(f.label)…"
        case .sheet(let f):   return "Converting to \(f.label)…"
        case .subtitle(let f): return "Converting to \(f.label)…"
        case .archive(let f): return "Repacking as \(f.label)…"
        case .extract:        return "Extracting…"
        }
    }

    static func run(_ command: OrbitCommand, files: [URL], options: ActionOptions) throws -> WorkResult {
        switch command {
        case .pdf(let a):
            var password: String?
            if case .password(let p) = options { password = p }
            return try PDFWorker.run(a, files: files, password: password)
        case .pdfConvert(let f): return try PDFConvert.convert(files, to: f)
        case .convert(let f):  return try ImageWorker.convert(files, to: f)
        case .image(let t):    return try ImageWorker.run(t, files: files)
        case .media(let f):    return try MediaWorker.convert(files, to: f)
        case .video(let t):    return try MediaWorker.run(t, files: files, options: options)
        case .audio(let t):    return try MediaWorker.run(t, files: files, options: options)
        case .doc(let f):      return try DocWorker.convert(files, to: f)
        case .slides(let f):   return try SlideWorker.convert(files, to: f)
        case .sheet(let f):    return try SheetWorker.convert(files, to: f)
        case .subtitle(let f): return try SubtitleWorker.convert(files, to: f)
        case .archive(let f):  return try ArchiveWorker.convert(files, to: f)
        case .extract:         return try ArchiveWorker.extract(files)
        }
    }
}
