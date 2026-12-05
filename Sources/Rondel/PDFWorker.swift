import AppKit
import PDFKit
import Quartz

struct WorkResult {
    var message: String
    var outputs: [URL] = []
    var isError = false
    /// Per-file failures inside an action that processes many files itself (e.g. folder batch convert).
    var failures: [WorkFailure] = []
    /// How many inputs were processed, when the action counts its own (folder batch convert).
    var processedCount: Int?
}

struct WorkFailure: Codable, Hashable {
    var file: String
    var reason: String
}

enum PDFWorker {
    enum Failure: LocalizedError {
        case unreadable(String), locked(String), wrongPassword, notEncrypted, writeFailed(String), cancelled
        var errorDescription: String? {
            switch self {
            case .unreadable(let n):  "Couldn't open “\(n)”"
            case .locked(let n):      "“\(n)” is locked — Unlock it first"
            case .wrongPassword:      "Wrong password"
            case .notEncrypted:       "That PDF isn't password-protected"
            case .writeFailed(let n): "Couldn't save “\(n)”"
            case .cancelled:          "Cancelled"
            }
        }
    }

    static func progressText(for action: PDFAction, count: Int) -> String {
        let noun = count == 1 ? "PDF" : "\(count) PDFs"
        switch action {
        case .compress: return "Compressing \(noun)…"
        case .merge:    return "Merging \(noun)…"
        case .split:    return "Splitting \(noun)…"
        case .rotate:   return "Rotating \(noun)…"
        case .images:   return "Rendering pages…"
        case .text:     return "Extracting text…"
        case .protect:  return "Encrypting…"
        case .unlock:   return "Unlocking…"
        case .metadata: return "Removing metadata…"
        case .organize: return "Opening…"
        }
    }

    /// Runs on a background queue. `password` is collected on the main thread beforehand when needed.
    static func run(_ action: PDFAction, files: [URL], password: String?) throws -> WorkResult {
        switch action {
        case .compress: return try compress(files)
        case .merge:    return try merge(files)
        case .split:    return try perFile(files, verb: "Split") { try split($0) }
        case .rotate:   return try perFile(files, verb: "Rotated") { try [rotate($0)] }
        case .images:   return try perFile(files, verb: "Exported") { try toImages($0) }
        case .text:     return try extractText(files)
        case .protect:  return try perFile(files, verb: "Protected") { try [protect($0, password: password ?? "")] }
        case .unlock:   return try perFile(files, verb: "Unlocked") { try [unlock($0, password: password ?? "")] }
        case .metadata: return try perFile(files, verb: "Removed metadata from") { try [stripMetadata($0)] }
        case .organize: throw WorkError("Organize opens a window") // handled by the app, not the worker
        }
    }

    // MARK: Actions

    private static func compress(_ files: [URL]) throws -> WorkResult {
        var before: Int64 = 0, after: Int64 = 0
        var outputs: [URL] = []
        for url in files {
            let doc = try open(url)
            let out = uniqueURL(url, suffix: "compressed")
            // The Quartz filter applies the chosen strength. PDFKit's own "optimize for screen" overrides it
            // unpredictably, so it's only a fallback if the filter can't be created.
            let options: [PDFDocumentWriteOption: Any] = compressionFilter.map { [PDFDocumentWriteOption(rawValue: "QuartzFilter"): $0] }
                ?? [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
            guard doc.write(to: out, withOptions: options) else { throw Failure.writeFailed(out.lastPathComponent) }
            let b = fileSize(url), a = fileSize(out)
            if a >= b {
                try? FileManager.default.removeItem(at: out)   // no gain; don't leave a bigger copy behind
                continue
            }
            before += b; after += a; outputs.append(out)
        }
        guard !outputs.isEmpty else { return WorkResult(message: "Already as small as it gets") }
        let fmt = ByteCountFormatter()
        let pct = Int((1 - Double(after) / Double(max(before, 1))) * 100)
        return WorkResult(message: "\(fmt.string(fromByteCount: before)) → \(fmt.string(fromByteCount: after))  (−\(pct)%)",
                          outputs: outputs)
    }

    private static func merge(_ files: [URL]) throws -> WorkResult {
        let sorted = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let merged = PDFDocument()
        for url in sorted {
            let doc = try open(url)
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i)?.copy() as? PDFPage else { continue }
                merged.insert(page, at: merged.pageCount)
            }
        }
        let folder = sorted[0].deletingLastPathComponent()
        let out = uniqueURL(folder.appendingPathComponent("Merged.pdf"))
        guard merged.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        return WorkResult(message: "Merged \(sorted.count) PDFs · \(merged.pageCount) pages", outputs: [out])
    }

    private static func split(_ url: URL) throws -> [URL] {
        let doc = try open(url)
        let base = url.deletingPathExtension().lastPathComponent
        let folder = uniqueURL(url.deletingLastPathComponent().appendingPathComponent("\(base) – Pages"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digits = String(doc.pageCount).count
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i)?.copy() as? PDFPage else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            let n = String(format: "%0\(digits)d", i + 1)
            let out = folder.appendingPathComponent("\(base) – \(n).pdf")
            guard single.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        }
        return [folder]
    }

    private static func rotate(_ url: URL) throws -> URL {
        let doc = try open(url)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            page.rotation = (page.rotation + 90) % 360
        }
        let out = uniqueURL(url, suffix: "rotated")
        guard doc.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        return out
    }

    private static func toImages(_ url: URL) throws -> [URL] {
        let doc = try open(url)
        let base = url.deletingPathExtension().lastPathComponent
        let folder = uniqueURL(url.deletingLastPathComponent().appendingPathComponent("\(base) – Images"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try renderPages(of: doc, baseName: base, into: folder, jpeg: false)
        return [folder]
    }

    /// Renders every page at 144 dpi as "<base> – 01.png" (or .jpg) into `folder`.
    static func renderPages(of doc: PDFDocument, baseName base: String, into folder: URL, jpeg: Bool) throws {
        let digits = String(doc.pageCount).count
        let scale: CGFloat = 2 // 144 dpi
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let sideways = page.rotation % 180 != 0
            let pts = sideways ? CGSize(width: box.height, height: box.width) : box.size
            let px = CGSize(width: (pts.width * scale).rounded(), height: (pts.height * scale).rounded())

            guard let ctx = CGContext(data: nil, width: Int(px.width), height: Int(px.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(.white)
            ctx.fill(CGRect(origin: .zero, size: px))
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx) // PDFKit applies the page rotation itself

            guard let cg = ctx.makeImage() else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                            : rep.representation(using: .png, properties: [:])
            guard let data else { continue }
            let n = String(format: "%0\(digits)d", i + 1)
            try data.write(to: folder.appendingPathComponent("\(base) – \(n).\(jpeg ? "jpg" : "png")"))
        }
    }

    private static func extractText(_ files: [URL]) throws -> WorkResult {
        var outputs: [URL] = []
        var all: [String] = []
        for url in files {
            let doc = try open(url)
            let text = doc.string ?? ""
            let out = uniqueURL(url.deletingPathExtension().appendingPathExtension("txt"))
            try text.write(to: out, atomically: true, encoding: .utf8)
            outputs.append(out)
            all.append(text)
        }
        let joined = all.joined(separator: "\n\n")
        let copy = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
        }
        if Thread.isMainThread { copy() } else { DispatchQueue.main.sync(execute: copy) }
        if joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return WorkResult(message: "No text found — it may be a scan", outputs: outputs)
        }
        let words = joined.split { $0.isWhitespace || $0.isNewline }.count
        return WorkResult(message: "\(words) words saved & copied", outputs: outputs)
    }

    /// Drops title/author/subject/keywords/creator and XMP; PDFKit only re-adds a Producer string.
    private static func stripMetadata(_ url: URL) throws -> URL {
        let doc = try open(url)
        doc.documentAttributes = [:]
        let clean = PDFDocument() // rebuilding also leaves the old XMP metadata stream behind
        for i in 0..<doc.pageCount {
            if let p = doc.page(at: i)?.copy() as? PDFPage { clean.insert(p, at: clean.pageCount) }
        }
        clean.documentAttributes = [:]
        let out = uniqueURL(url, suffix: "no metadata")
        guard clean.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        return out
    }

    private static func protect(_ url: URL, password: String) throws -> URL {
        let doc = try open(url)
        let out = uniqueURL(url, suffix: "protected")
        guard doc.write(to: out, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password])
        else { throw Failure.writeFailed(out.lastPathComponent) }
        return out
    }

    private static func unlock(_ url: URL, password: String) throws -> URL {
        guard let doc = PDFDocument(url: url) else { throw Failure.unreadable(url.lastPathComponent) }
        guard doc.isEncrypted else { throw Failure.notEncrypted }
        if doc.isLocked, !doc.unlock(withPassword: password) { throw Failure.wrongPassword }
        // Rebuild page-by-page so no encryption dictionary is carried over.
        let clean = PDFDocument()
        for i in 0..<doc.pageCount {
            if let p = doc.page(at: i)?.copy() as? PDFPage { clean.insert(p, at: clean.pageCount) }
        }
        let out = uniqueURL(url, suffix: "unlocked")
        guard clean.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        return out
    }

    /// Quartz filter: re-encode images as JPEG (q 0.65) and downsample to ~150 dpi — readable, much smaller.
    /// Quartz filter for the chosen strength: re-encodes images as JPEG and downsamples them.
    private static var compressionFilter: QuartzFilter? {
        let strength = Prefs.pdfCompression
        let plist: [String: Any] = [
            "Domains": ["Applications": true],
            "FilterType": 1,
            "Name": "Rondel Compress",
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "Compression Quality": strength.pdfQuality,
                "ImageCompression": "ImageJPEGCompress",
                "ImageScaleSettings": [
                    "ImageResolution": strength.pdfDPI, "ImageScaleInterpolate": true,
                    "ImageSizeMax": 2400, "ImageSizeMin": 0,
                ],
            ]]],
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RondelCompress-\(strength.rawValue).qfilter")
        guard (plist as NSDictionary).write(to: url, atomically: true) else { return nil }
        return QuartzFilter(url: url)
    }

    // MARK: Helpers

    private static func perFile(_ files: [URL], verb: String, _ body: (URL) throws -> [URL]) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files { outputs += try body(url) }
        let what = files.count == 1 ? "“\(files[0].deletingPathExtension().lastPathComponent)”" : "\(files.count) PDFs"
        return WorkResult(message: "\(verb) \(what)", outputs: outputs)
    }

    private static func open(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw Failure.unreadable(url.lastPathComponent) }
        if doc.isLocked { throw Failure.locked(url.lastPathComponent) }
        return doc
    }

    static func isLocked(_ url: URL) -> Bool { PDFDocument(url: url)?.isLocked ?? false }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
    }

    /// "Report.pdf" + "rotated" → "Report (rotated).pdf", then " 2", " 3"… if taken.
    private static func uniqueURL(_ url: URL, suffix: String) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        return uniqueURL(url.deletingLastPathComponent().appendingPathComponent("\(base) (\(suffix)).\(url.pathExtension)"))
    }

    private static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
