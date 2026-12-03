import AppKit
import PDFKit

// MARK: - Documents & EPUB

enum DocFormat: String, CaseIterable {
    case pages, pdf, docx, txt, md, html, epub, png, jpg

    static let documentMenu: [DocFormat] = [.pages, .pdf, .docx, .txt, .md, .html, .epub, .png, .jpg]
    static let epubMenu: [DocFormat] = [.pdf, .docx, .pages, .txt, .md, .html]

    init?(ext: String) {
        switch ext.lowercased() {
        case "markdown": self = .md
        case "htm": self = .html
        case "text": self = .txt
        default: self.init(rawValue: ext.lowercased())
        }
    }

    var label: String { rawValue.uppercased() }

    /// Why this target can't be produced on this Mac, or nil if it can.
    var unavailableReason: String? {
        switch self {
        case .md, .epub: ExternalTool.pandoc.isAvailable ? nil : ExternalTool.pandoc.installHint
        case .pages:     AppCheck.pages ? nil : "Needs the Pages app"
        default:         nil
        }
    }
}

enum DocWorker {
    /// Extensions `textutil` (built into macOS) can read.
    static let textutilReadable: Set<String> = ["doc", "docx", "rtf", "rtfd", "odt", "txt", "text", "html", "htm", "webarchive", "wordml"]
    /// Extensions only pandoc can read here.
    static let pandocOnly: Set<String> = ["md", "markdown", "epub"]

    static func needsPandoc(_ url: URL) -> Bool { pandocOnly.contains(url.pathExtension.lowercased()) }

    static func convert(_ files: [URL], to format: DocFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files where DocFormat(ext: url.pathExtension) != format {
            outputs.append(try convert(url, to: format))
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) files"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    static func convert(_ url: URL, to format: DocFormat) throws -> URL {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent
        switch format {
        case .txt:
            let out = FileOps.sibling(url, ext: "txt")
            if needsPandoc(url) { try pandoc(url, to: "plain", out: out, extra: ["--wrap=none"]) }
            else { try textutil(url, to: "txt", out: out) }
            return out

        case .html:
            let out = FileOps.sibling(url, ext: "html")
            if needsPandoc(url) { try pandoc(url, to: "html5", out: out, extra: ["-s", "--embed-resources", "--metadata", "pagetitle=\(title)"]) }
            else { try textutil(url, to: "html", out: out) }
            return out

        case .docx:
            let out = FileOps.sibling(url, ext: "docx")
            if needsPandoc(url) { try pandoc(url, to: "docx", out: out) }
            else { try textutil(url, to: "docx", out: out) }
            return out

        case .md:
            let out = FileOps.sibling(url, ext: "md")
            try withPandocReadable(url) { src in try pandoc(src, to: "gfm", out: out, extra: ["--wrap=none"]) }
            return out

        case .epub:
            let out = FileOps.sibling(url, ext: "epub")
            try withPandocReadable(url) { src in
                try pandoc(src, to: "epub3", out: out, extra: ["--metadata", "title=\(title)"])
            }
            return out

        case .pdf:
            let out = FileOps.sibling(url, ext: "pdf")
            try makePDF(from: url, to: out)
            return out

        case .png, .jpg:
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            let pdf = tmp.appendingPathComponent("doc.pdf")
            try makePDF(from: url, to: pdf)
            guard let doc = PDFDocument(url: pdf) else { throw WorkError("Couldn't render “\(url.lastPathComponent)”") }
            let folder = try FileOps.siblingFolder(url, "Pages")
            try PDFWorker.renderPages(of: doc, baseName: title, into: folder, jpeg: format == .jpg)
            return folder

        case .pages:
            guard AppCheck.pages else { throw WorkError("Needs the Pages app") }
            let out = FileOps.sibling(url, ext: "pages")
            // Pages opens Word/RTF/text directly; give it a .docx for anything else.
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            var src = url
            if !["doc", "docx", "rtf", "txt"].contains(ext) {
                src = tmp.appendingPathComponent("\(title).docx")
                if needsPandoc(url) { try pandoc(url, to: "docx", out: src) } else { try textutil(url, to: "docx", out: src) }
            }
            try Shell.appleScript("""
            tell application "Pages"
                set d to open (POSIX file \(quoted(src.path)))
                save d in (POSIX file \(quoted(out.path)))
                close d saving no
            end tell
            """)
            return out
        }
    }

    // MARK: PDF rendering

    /// Best available renderer: LibreOffice for office formats, otherwise macOS's text system.
    static func makePDF(from url: URL, to out: URL) throws {
        let ext = url.pathExtension.lowercased()
        if ["doc", "docx", "odt"].contains(ext), let soffice = ExternalTool.soffice.path {
            try office(url, to: "pdf", using: soffice, out: out)
            return
        }
        let text = try attributedString(from: url)
        try writePDF(text, to: out)
    }

    static func attributedString(from url: URL) throws -> NSAttributedString {
        var source = url
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        if needsPandoc(url) {
            source = tmp.appendingPathComponent("doc.html")
            // pagetitle sets <title> without printing a title block above the content.
            try pandoc(url, to: "html5", out: source, extra: ["-s", "--embed-resources",
                                                              "--metadata", "pagetitle=\(url.deletingPathExtension().lastPathComponent)"])
            // pandoc's CSS offers a dark palette via light-dark(); pin it to light for printing.
            let html = try String(contentsOf: source, encoding: .utf8)
                .replacingOccurrences(of: "color-scheme: light dark", with: "color-scheme: light")
            try html.write(to: source, atomically: true, encoding: .utf8)
        }
        return try FileOps.onMain {
            do { return try lightAppearance { try NSAttributedString(url: source, options: [:], documentAttributes: nil) } }
            catch { throw WorkError("Couldn't read “\(url.lastPathComponent)”") }
        }
    }

    /// Runs `body` with the light (Aqua) appearance so imported/printed text resolves to dark-on-white,
    /// even when the Mac is in Dark Mode (otherwise default text comes out white on a white page).
    static func lightAppearance<T>(_ body: () throws -> T) throws -> T {
        var result: Result<T, Error>!
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            result = Result { try body() }
        }
        return try result.get()
    }

    /// Paginates an attributed string onto Letter/A4 pages and saves a PDF.
    static func writePDF(_ text: NSAttributedString, to out: URL, landscape: Bool = false) throws {
        try FileOps.onMain {
            let info = NSPrintInfo(dictionary: [
                .jobDisposition: NSPrintInfo.JobDisposition.save,
                .jobSavingURL: out,
            ])
            let usesMetric = Locale.current.measurementSystem != .us
            var paper = usesMetric ? NSSize(width: 595, height: 842) : NSSize(width: 612, height: 792)
            if landscape { paper = NSSize(width: paper.height, height: paper.width) }
            info.paperSize = paper
            info.orientation = landscape ? .landscape : .portrait
            for edge in [\NSPrintInfo.topMargin, \.bottomMargin, \.leftMargin, \.rightMargin] { info[keyPath: edge] = 54 }
            info.horizontalPagination = .fit
            info.verticalPagination = .automatic
            info.isHorizontallyCentered = false
            info.isVerticallyCentered = false

            let width = paper.width - 108
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
            view.appearance = NSAppearance(named: .aqua)
            view.isEditable = false
            view.drawsBackground = true
            view.backgroundColor = .white
            view.textContainerInset = .zero
            view.textContainer?.lineFragmentPadding = 0
            view.isVerticallyResizable = true
            view.textStorage?.setAttributedString(text)
            if let lm = view.layoutManager, let tc = view.textContainer {
                lm.ensureLayout(for: tc)
                view.setFrameSize(NSSize(width: width, height: max(lm.usedRect(for: tc).height, 10)))
            }
            let op = NSPrintOperation(view: view, printInfo: info)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            let ok = try lightAppearance { op.run() }
            guard ok, FileManager.default.fileExists(atPath: out.path) else {
                throw WorkError("Couldn't make PDF")
            }
        }
    }

    // MARK: Tool wrappers

    static func textutil(_ url: URL, to format: String, out: URL) throws {
        try Shell.run("/usr/bin/textutil", ["-convert", format, "-output", out.path, url.path])
    }

    static func pandoc(_ url: URL, to format: String, out: URL, extra: [String] = []) throws {
        var from: [String] = []
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "txt", "text": from = ["-f", "gfm"]
        case "htm": from = ["-f", "html"]
        default: break
        }
        try Shell.run(try ExternalTool.pandoc.require(),
                      from + ["-t", format, "-o", out.path] + extra + [url.path],
                      cwd: url.deletingLastPathComponent())
    }

    /// pandoc can't read .doc/.rtf; route those through textutil → HTML first.
    private static func withPandocReadable(_ url: URL, _ body: (URL) throws -> Void) throws {
        let ext = url.pathExtension.lowercased()
        if ["md", "markdown", "txt", "text", "docx", "odt", "html", "htm", "epub"].contains(ext) { return try body(url) }
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let html = tmp.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).html")
        try textutil(url, to: "html", out: html)
        try body(html)
    }

    /// LibreOffice headless conversion into `out`.
    static func office(_ url: URL, to format: String, using soffice: String, out: URL) throws {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Shell.run(soffice, ["--headless", "--norestore", "--convert-to", format, "--outdir", tmp.path, url.path])
        let produced = tmp.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension(format)
        guard FileManager.default.fileExists(atPath: produced.path) else { throw WorkError("LibreOffice couldn't convert it") }
        try FileManager.default.moveItem(at: produced, to: out)
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

// MARK: - Presentations

enum SlideFormat: String, CaseIterable {
    case pdf, jpg, png
    var label: String { rawValue.uppercased() }

    static var unavailableReason: String? {
        ExternalTool.soffice.isAvailable || AppCheck.keynote ? nil : "Needs Keynote or LibreOffice"
    }
}

enum SlideWorker {
    static func convert(_ files: [URL], to format: SlideFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files {
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            let pdf = tmp.appendingPathComponent("slides.pdf")
            try exportPDF(url, to: pdf)
            if format == .pdf {
                let out = FileOps.sibling(url, ext: "pdf")
                try FileManager.default.moveItem(at: pdf, to: out)
                outputs.append(out)
            } else {
                guard let doc = PDFDocument(url: pdf) else { throw WorkError("Couldn't read the exported slides") }
                let folder = try FileOps.siblingFolder(url, "Slides")
                try PDFWorker.renderPages(of: doc, baseName: url.deletingPathExtension().lastPathComponent,
                                          into: folder, jpeg: format == .jpg)
                outputs.append(folder)
            }
        }
        let what = files.count == 1 ? "“\(files[0].deletingPathExtension().lastPathComponent)”" : "\(files.count) presentations"
        return WorkResult(message: "Exported \(what)", outputs: outputs)
    }

    private static func exportPDF(_ url: URL, to out: URL) throws {
        if AppCheck.keynote {
            try Shell.appleScript("""
            tell application "Keynote"
                set d to open (POSIX file \(DocWorker.quoted(url.path)))
                export d to (POSIX file \(DocWorker.quoted(out.path))) as PDF
                close d saving no
            end tell
            """)
        } else if let soffice = ExternalTool.soffice.path {
            try DocWorker.office(url, to: "pdf", using: soffice, out: out)
        } else {
            throw WorkError("Needs Keynote or LibreOffice")
        }
    }
}
