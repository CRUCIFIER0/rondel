import SwiftUI
import UniformTypeIdentifiers

/// Which modifier opened the menu.
enum TriggerKind { case shift, command, option }

/// What a ring item does when chosen.
enum OrbitCommand: Equatable {
    case pdf(PDFAction)
    case pdfConvert(PDFConvertFormat)
    case convert(ImageFormat)
    case image(ImageTool)
    case media(MediaFormat)
    case video(VideoTool)
    case audio(AudioTool)
    case doc(DocFormat)
    case slides(SlideFormat)
    case sheet(SheetFormat)
    case subtitle(SubtitleFormat)
    case archive(ArchiveFormat)
    case extract
    case file(FileTool)
    case folder(FolderTool)

    static let accent = Color(red: 1.0, green: 0.30, blue: 0.16)

    var tint: Color {
        switch self {
        case .pdf(let a):   a.tint
        case .image(let t): t.tint
        default:            Self.accent
        }
    }

    /// Stable name for the `--cli` test mode, e.g. "video-trim", "media-webm", "sheet-ods".
    var cliName: String {
        switch self {
        case .pdf(let a):      "\(a)"
        case .pdfConvert(let f): "pdf-\(f)"
        case .convert(let f):  "to-\(f)"
        case .image(let t):    "img-\(t)"
        case .media(let f):    "media-\(f)"
        case .video(let t):    "video-\(t)"
        case .audio(let t):    "audio-\(t)"
        case .doc(let f):      "doc-\(f)"
        case .slides(let f):   "slides-\(f)"
        case .sheet(let f):    "sheet-\(f)"
        case .subtitle(let f): "sub-\(f)"
        case .archive(let f):  "archive-\(f)"
        case .extract:         "extract"
        case .file(let t):     "file-\(t.rawValue)"
        case .folder(let t):   "folder-\(t.rawValue)"
        }
    }

    /// Human name, used by History.
    var title: String {
        switch self {
        case .pdf(let a):        a.title
        case .pdfConvert(let f): "PDF to \(f.label)"
        case .convert(let f):    "Convert to \(f.label)"
        case .image(let t):      t.title
        case .media(let f):      "Convert to \(f.label)"
        case .video(let t):      "Video: \(t.title)"
        case .audio(let t):      "Audio: \(t.title)"
        case .doc(let f):        "Convert to \(f.label)"
        case .slides(let f):     "Slides to \(f.label)"
        case .sheet(let f):      "Convert to \(f.label)"
        case .subtitle(let f):   "Convert to \(f.label)"
        case .archive(let f):    "Repack as \(f.label)"
        case .extract:           "Extract Archive"
        case .file(let t):       t.title
        case .folder(let t):     t.title
        }
    }

    /// Verb for batch summaries: "Converted 48 photos".
    var batchVerb: String {
        switch self {
        case .pdfConvert, .convert, .media, .doc, .slides, .sheet, .subtitle, .archive: "Converted"
        case .pdf(.compress), .image(.compress), .video(.compress), .audio(.compress): "Compressed"
        case .pdf(.metadata), .image(.stripMetadata), .video(.metadata), .audio(.metadata): "Cleaned"
        case .pdf(.rotate), .image(.rotate): "Rotated"
        case .pdf(.split), .video(.split): "Split"
        case .image(.resize): "Resized"
        case .image(.removeBackground): "Cut out"
        case .extract: "Extracted"
        case .file(.summarize): "Summarized"
        case .folder(.flatten): "Flattened"
        default: "Processed"
        }
    }

    /// Shrinking files is the point of these, so batch summaries mention space saved.
    var reportsSavings: Bool {
        switch self {
        case .pdf(.compress), .image(.compress), .video(.compress), .audio(.compress), .convert, .media: true
        default: false
        }
    }

    /// Actions that take all the files at once (one output from many inputs).
    var combinesFiles: Bool {
        switch self {
        case .pdf(.merge), .convert(.pdf), .file(.zip), .file(.hash), .file(.rename), .folder(.zip),
             .folder(.rename), .folder(.batchConvert):
            true
        default:
            false
        }
    }

    static var all: [OrbitCommand] {
        PDFAction.allCases.map { .pdf($0) } + PDFConvertFormat.allCases.map { .pdfConvert($0) } + ImageFormat.allCases.map { .convert($0) } + ImageTool.allCases.map { .image($0) }
            + MediaFormat.allCases.map { .media($0) } + VideoTool.allCases.map { .video($0) } + AudioTool.allCases.map { .audio($0) }
            + DocFormat.allCases.map { .doc($0) } + SlideFormat.allCases.map { .slides($0) } + SheetFormat.allCases.map { .sheet($0) }
            + SubtitleFormat.allCases.map { .subtitle($0) } + ArchiveFormat.allCases.map { .archive($0) } + [.extract]
            + FileTool.allCases.map { .file($0) } + FolderTool.allCases.map { .folder($0) }
    }
}

/// One slice of the ring.
struct OrbitItem: Identifiable {
    var id: Int
    let title: String          // shown in the hub while hovered
    let caption: String        // shown inside the slice
    let symbol: String?        // nil → caption is drawn large (format names like "PNG")
    let command: OrbitCommand
    var enabled = true
    var disabledHint = ""
    var tint: Color { command.tint }

    /// A format slice ("MP4"), disabled with `reason` when it can't run.
    static func format(_ label: String, _ command: OrbitCommand, unavailable reason: String? = nil) -> OrbitItem {
        OrbitItem(id: 0, title: "Convert to \(label)", caption: label, symbol: nil, command: command,
                  enabled: reason == nil, disabledHint: reason ?? "")
    }
}

/// The set of slices plus what the hub says when nothing is hovered.
struct OrbitMenu {
    let items: [OrbitItem]
    let hubTitle: String
    let hubSymbol: String
    let files: [URL]

    init(items: [OrbitItem], hubSymbol: String, files: [URL], noun: String) {
        self.items = items.enumerated().map { i, item in var it = item; it.id = i; return it }
        self.hubSymbol = hubSymbol
        self.files = files
        self.hubTitle = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "\(files.count) \(noun)"
    }
}

// MARK: - File classification

enum FileKind: CaseIterable {
    case pdf, image, video, audio, document, epub, presentation, spreadsheet, subtitle, archive, folder, other

    private static let table: [FileKind: Set<String>] = [
        .video: ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "3gp", "ts", "mts", "m2ts", "ogv"],
        .audio: ["mp3", "m4a", "aac", "wav", "aif", "aiff", "aifc", "flac", "ogg", "oga", "opus", "wma", "caf", "amr"],
        .document: ["doc", "docx", "rtf", "rtfd", "odt", "txt", "text", "md", "markdown", "html", "htm", "webarchive"],
        .epub: ["epub"],
        .presentation: ["pptx", "ppt", "key", "odp"],
        .spreadsheet: ["xlsx", "xlsm", "xls", "ods", "csv", "tsv"],
        .subtitle: ["srt", "vtt"],
        .archive: ArchiveWorker.extensions,
    ]

    init(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if values?.isDirectory == true, values?.isPackage != true { self = .folder; return }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { self = .pdf; return }
        if let kind = Self.table.first(where: { $0.value.contains(ext) })?.key { self = kind; return }
        if UTType(filenameExtension: ext)?.conforms(to: .image) == true { self = .image; return }
        self = .other
    }

    /// Whether Summarize can read text from this kind.
    var summarizable: Bool { [.pdf, .document, .epub, .subtitle, .audio, .video].contains(self) }

    private var plural: String {
        switch self {
        case .pdf: "PDFs"; case .image: "photos"; case .video: "videos"; case .audio: "audio files"
        case .document: "documents"; case .epub: "books"; case .presentation: "presentations"
        case .spreadsheet: "spreadsheets"; case .subtitle: "subtitle files"; case .archive: "archives"
        case .folder: "folders"; case .other: "files"
        }
    }
    private var singular: String {
        switch self {
        case .pdf: "PDF"; case .image: "photo"; case .video: "video"; case .audio: "audio file"
        case .document: "document"; case .epub: "book"; case .presentation: "presentation"
        case .spreadsheet: "spreadsheet"; case .subtitle: "subtitle file"; case .archive: "archive"
        case .folder: "folder"; case .other: "file"
        }
    }

    /// "48 photos" style noun for a batch (falls back to "files" for mixed selections).
    static func noun(for files: [URL], count: Int) -> String {
        let kinds = Set(files.map(FileKind.init))
        let kind = kinds.count == 1 ? kinds.first! : .other
        return count == 1 ? kind.singular : kind.plural
    }

    static func noun(kindName: String, count: Int) -> String {
        let kind = FileKind.allCases.first { "\($0)" == kindName } ?? .other
        return count == 1 ? kind.singular : kind.plural
    }
}

// MARK: - Menu builders

enum OrbitMenus {
    /// Picks the menu for the selection and modifier, or nil if nothing is selected (Finder's own menu is shown).
    /// ⇧ converts, ⌘ shows that type's tools, ⌥ shows the any-file ring (folder ring for folders).
    static func menu(for urls: [URL], trigger: TriggerKind) -> OrbitMenu? {
        guard !urls.isEmpty else { return nil }
        let kinds = urls.map(FileKind.init)
        if kinds.allSatisfy({ $0 == .folder }) { return folderMenu(urls) }
        if trigger == .option { return fileMenu(urls) }

        let groups = Dictionary(grouping: urls, by: FileKind.init).filter { $0.key != .other && $0.key != .folder }
        // Mixed selections go to whichever kind has the most files; unknown types get the any-file ring.
        guard let (kind, files) = groups.max(by: { $0.value.count < $1.value.count }) else { return fileMenu(urls) }
        let shift = trigger == .shift
        // Types with no dedicated tools show the any-file ring on ⌘.
        if !shift, [.document, .epub, .presentation, .spreadsheet, .subtitle].contains(kind) { return fileMenu(files) }

        switch kind {
        case .pdf:          return shift ? pdfConvertMenu(files) : pdfMenu(files)
        case .image:        return shift ? imageConvertMenu(files) : imageToolsMenu(files)
        case .video:        return shift ? mediaMenu(files, MediaFormat.videoMenu, noun: "videos", symbol: "film")
                                         : videoToolsMenu(files)
        case .audio:        return shift ? mediaMenu(files, MediaFormat.audioMenu, noun: "audio files", symbol: "waveform")
                                         : audioToolsMenu(files)
        case .document:     return docMenu(files, DocFormat.documentMenu, noun: "documents", symbol: "doc.text.fill")
        case .epub:         return docMenu(files, DocFormat.epubMenu, noun: "books", symbol: "book.closed.fill")
        case .presentation: return slidesMenu(files)
        case .spreadsheet:  return sheetMenu(files)
        case .subtitle:     return subtitleMenu(files)
        case .archive:      return shift ? archiveMenu(files) : extractMenu(files)
        case .folder, .other: return fileMenu(files)
        }
    }

    /// Disabled-reason when every selected file is already `matches`.
    private static func already<T: Equatable>(_ files: [URL], _ format: T, _ of: (URL) -> T?, label: String) -> String? {
        files.allSatisfy({ of($0) == format }) ? "Already \(label)" : nil
    }


    static func pdfConvertMenu(_ files: [URL]) -> OrbitMenu {
        let items = PDFConvertFormat.allCases.map {
            OrbitItem.format($0.label, .pdfConvert($0), unavailable: $0.unavailableReason)
        }
        return OrbitMenu(items: items, hubSymbol: files.count > 1 ? "doc.on.doc.fill" : "doc.richtext.fill", files: files, noun: "PDFs")
    }

    static func pdfMenu(_ files: [URL]) -> OrbitMenu {
        let items = PDFAction.toolsRing.map { a in
            OrbitItem(id: 0, title: a.title, caption: a.caption, symbol: a.symbol, command: .pdf(a),
                      enabled: a.isEnabled(fileCount: files.count), disabledHint: a.disabledHint)
        }
        return OrbitMenu(items: items, hubSymbol: files.count > 1 ? "doc.on.doc.fill" : "doc.richtext.fill", files: files, noun: "PDFs")
    }

    static func imageConvertMenu(_ files: [URL]) -> OrbitMenu {
        let items = ImageFormat.allCases.map { f in
            OrbitItem.format(f.label, .convert(f), unavailable:
                already(files, f, { ImageFormat(url: $0) }, label: f.label) ?? (f.isAvailable ? nil : f.unavailableHint))
        }
        return OrbitMenu(items: items, hubSymbol: "photo.on.rectangle", files: files, noun: "images")
    }

    static func imageToolsMenu(_ files: [URL]) -> OrbitMenu {
        let items = ImageTool.allCases.map { t in
            OrbitItem(id: 0, title: t.title, caption: t.caption, symbol: t.symbol, command: .image(t))
        }
        return OrbitMenu(items: items, hubSymbol: "photo.fill", files: files, noun: "images")
    }

    static func mediaMenu(_ files: [URL], _ formats: [MediaFormat], noun: String, symbol: String) -> OrbitMenu {
        let ffmpeg = ExternalTool.ffmpeg.isAvailable ? nil : ExternalTool.ffmpeg.installHint
        let items = formats.map { f in
            OrbitItem.format(f.label, .media(f), unavailable:
                ffmpeg ?? already(files, f, { MediaFormat(ext: $0.pathExtension) }, label: f.label))
        }
        return OrbitMenu(items: items, hubSymbol: symbol, files: files, noun: noun)
    }

    static func videoToolsMenu(_ files: [URL]) -> OrbitMenu {
        let ffmpeg = ExternalTool.ffmpeg.isAvailable ? nil : ExternalTool.ffmpeg.installHint
        let items = VideoTool.allCases.map { t in
            OrbitItem(id: 0, title: t.title, caption: t.caption, symbol: t.symbol, command: .video(t),
                      enabled: ffmpeg == nil, disabledHint: ffmpeg ?? "")
        }
        return OrbitMenu(items: items, hubSymbol: "film", files: files, noun: "videos")
    }

    static func audioToolsMenu(_ files: [URL]) -> OrbitMenu {
        let ffmpeg = ExternalTool.ffmpeg.isAvailable ? nil : ExternalTool.ffmpeg.installHint
        let items = AudioTool.allCases.map { t in
            OrbitItem(id: 0, title: t.title, caption: t.caption, symbol: t.symbol, command: .audio(t),
                      enabled: ffmpeg == nil, disabledHint: ffmpeg ?? "")
        }
        return OrbitMenu(items: items, hubSymbol: "waveform", files: files, noun: "audio files")
    }

    static func docMenu(_ files: [URL], _ formats: [DocFormat], noun: String, symbol: String) -> OrbitMenu {
        let inputNeedsPandoc = files.contains(where: DocWorker.needsPandoc) && !ExternalTool.pandoc.isAvailable
        let items = formats.map { f in
            OrbitItem.format(f.label, .doc(f), unavailable:
                (inputNeedsPandoc ? ExternalTool.pandoc.installHint : nil)
                ?? already(files, f, { DocFormat(ext: $0.pathExtension) }, label: f.label)
                ?? f.unavailableReason)
        }
        return OrbitMenu(items: items, hubSymbol: symbol, files: files, noun: noun)
    }

    static func slidesMenu(_ files: [URL]) -> OrbitMenu {
        let items = SlideFormat.allCases.map { OrbitItem.format($0.label, .slides($0), unavailable: SlideFormat.unavailableReason) }
        return OrbitMenu(items: items, hubSymbol: "play.rectangle.fill", files: files, noun: "presentations")
    }

    static func sheetMenu(_ files: [URL]) -> OrbitMenu {
        let xlsBlocked = files.contains { $0.pathExtension.lowercased() == "xls" } && !ExternalTool.soffice.isAvailable
        let items = SheetFormat.allCases.map { f in
            OrbitItem.format(f.label, .sheet(f), unavailable:
                (xlsBlocked ? "Old .xls needs LibreOffice" : nil)
                ?? already(files, f.rawValue, { $0.pathExtension.lowercased() }, label: f.label))
        }
        return OrbitMenu(items: items, hubSymbol: "tablecells.fill", files: files, noun: "spreadsheets")
    }

    static func subtitleMenu(_ files: [URL]) -> OrbitMenu {
        let items = SubtitleFormat.allCases.map { f in
            OrbitItem.format(f.label, .subtitle(f), unavailable:
                already(files, f.rawValue, { $0.pathExtension.lowercased() }, label: f.label))
        }
        return OrbitMenu(items: items, hubSymbol: "captions.bubble.fill", files: files, noun: "subtitle files")
    }

    static func archiveMenu(_ files: [URL]) -> OrbitMenu {
        let items = ArchiveFormat.allCases.map { f in
            OrbitItem.format(f.label, .archive(f), unavailable: already(files, f, { ArchiveFormat(url: $0) }, label: f.label))
        }
        return OrbitMenu(items: items, hubSymbol: "archivebox.fill", files: files, noun: "archives")
    }

    /// Any-file ring. Summarize appears first when every file has readable text or speech.
    static func fileMenu(_ files: [URL]) -> OrbitMenu {
        let canSummarize = files.allSatisfy { FileKind($0).summarizable }
        let tools = FileTool.allCases.filter { $0 != .summarize || canSummarize }
        let items = tools.map { t -> OrbitItem in
            var item = OrbitItem(id: 0, title: t.title, caption: t.caption, symbol: t.symbol, command: .file(t))
            if t == .hash, files.contains(where: { FileKind($0) == .folder }) { item.enabled = false; item.disabledHint = "Can't hash folders" }
            if t == .summarize, files.contains(where: { [.audio, .video].contains(FileKind($0)) }), !ExternalTool.ffmpeg.isAvailable {
                item.enabled = false; item.disabledHint = ExternalTool.ffmpeg.installHint
            }
            return item
        }
        return OrbitMenu(items: items, hubSymbol: files.count > 1 ? "doc.on.doc" : "doc", files: files, noun: "items")
    }

    static func folderMenu(_ folders: [URL]) -> OrbitMenu {
        let items = FolderTool.allCases.map { t in
            OrbitItem(id: 0, title: t.title, caption: t.caption, symbol: t.symbol, command: .folder(t))
        }
        return OrbitMenu(items: items, hubSymbol: "folder.fill", files: folders, noun: "folders")
    }

    static func extractMenu(_ files: [URL]) -> OrbitMenu {
        let item = OrbitItem(id: 0, title: "Extract Archive", caption: "EXTRACT", symbol: "arrow.up.bin", command: .extract)
        return OrbitMenu(items: [item], hubSymbol: "archivebox.fill", files: files, noun: "archives")
    }
}
