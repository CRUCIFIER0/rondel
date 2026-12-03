import AppKit
import PDFKit
import Vision

/// Shift-ring targets for PDFs, in ring order (DOCX at 12 o'clock, clockwise).
enum PDFConvertFormat: String, CaseIterable {
    case docx, pages, pptx, xlsx, jpg, png, epub, txt, md

    var label: String { rawValue.uppercased() }

    var unavailableReason: String? {
        switch self {
        case .pptx, .epub, .md: ExternalTool.pandoc.isAvailable ? nil : ExternalTool.pandoc.installHint
        case .pages:            AppCheck.pages ? nil : "Needs the Pages app"
        default:                nil
        }
    }
}

enum PDFConvert {
    static func convert(_ files: [URL], to format: PDFConvertFormat) throws -> WorkResult {
        var outputs: [URL] = []
        var notes = Set<String>()
        for url in files {
            guard let doc = PDFDocument(url: url) else { throw WorkError("Couldn't open “\(url.lastPathComponent)”") }
            if doc.isLocked { throw WorkError("“\(url.lastPathComponent)” is locked — Unlock it first") }
            let (out, note) = try convert(doc, url: url, to: format)
            outputs.append(out)
            if let note { notes.insert(note) }
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) files"
        return WorkResult(message: (["Saved \(what)"] + notes.sorted()).joined(separator: " · "), outputs: outputs)
    }

    private static func convert(_ doc: PDFDocument, url: URL, to format: PDFConvertFormat) throws -> (URL, String?) {
        let title = url.deletingPathExtension().lastPathComponent
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        switch format {
        case .png, .jpg:
            let folder = try FileOps.siblingFolder(url, "Pages")
            try PDFWorker.renderPages(of: doc, baseName: title, into: folder, jpeg: format == .jpg)
            return (folder, nil)

        case .txt:
            let (pages, ocr) = pageTexts(doc)
            let out = FileOps.sibling(url, ext: "txt")
            try pages.joined(separator: "\n\n").write(to: out, atomically: true, encoding: .utf8)
            return (out, ocr ? "read with OCR" : nil)

        case .docx:
            let (text, ocr) = richText(doc)
            let out = FileOps.sibling(url, ext: "docx")
            let data = try text.data(from: NSRange(location: 0, length: text.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            try data.write(to: out)
            return (out, ocr ? "read with OCR" : nil)

        case .md, .epub:
            let (text, ocr) = richText(doc)
            let html = tmp.appendingPathComponent("\(title).html")
            let data = try text.data(from: NSRange(location: 0, length: text.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
            try data.write(to: html)
            let out = FileOps.sibling(url, ext: format.rawValue)
            if format == .md {
                try DocWorker.pandoc(html, to: "gfm", out: out, extra: ["--wrap=none"])
            } else {
                try DocWorker.pandoc(html, to: "epub3", out: out, extra: ["--metadata", "title=\(title)"])
            }
            return (out, ocr ? "read with OCR" : nil)

        case .pages:
            guard AppCheck.pages else { throw WorkError("Needs the Pages app") }
            let (text, _) = richText(doc)
            let docx = tmp.appendingPathComponent("\(title).docx")
            try text.data(from: NSRange(location: 0, length: text.length),
                          documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: docx)
            let pages = try DocWorker.convert(docx, to: .pages) // lands in tmp, move it next to the PDF
            let out = FileOps.sibling(url, ext: "pages")
            try FileManager.default.moveItem(at: pages, to: out)
            return (out, nil)

        case .pptx:
            // One slide per page, each a full-bleed picture of the page.
            let images = tmp.appendingPathComponent("img")
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            try PDFWorker.renderPages(of: doc, baseName: "p", into: images, jpeg: false)
            let files = try FileManager.default.contentsOfDirectory(atPath: images.path).sorted()
            let md = files.map { "![](img/\($0))" }.joined(separator: "\n\n---\n\n")
            let source = tmp.appendingPathComponent("slides.md")
            try md.write(to: source, atomically: true, encoding: .utf8)
            let out = FileOps.sibling(url, ext: "pptx")
            try DocWorker.pandoc(source, to: "pptx", out: out)
            return (out, nil)

        case .xlsx:
            var sheets: [SheetWorker.Sheet] = []
            var ocrUsed = false
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                var cells = textCells(page)
                if cells.isEmpty { cells = ocrCells(page); ocrUsed = ocrUsed || !cells.isEmpty }
                let rows = TableBuilder.rows(from: cells)
                if !rows.isEmpty { sheets.append(.init(name: "Page \(i + 1)", rows: rows)) }
            }
            guard !sheets.isEmpty else { throw WorkError("No text or tables found") }
            if sheets.count > 30 { // very long PDFs: one sheet, pages separated by a blank row
                sheets = [.init(name: "All pages", rows: sheets.flatMap { $0.rows + [[]] })]
            }
            let out = FileOps.sibling(url, ext: "xlsx")
            try XLSXWriter.write(sheets, to: out)
            return (out, ocrUsed ? "read with OCR" : nil)
        }
    }

    // MARK: Text extraction (with OCR fallback for scanned pages)

    static func pageTexts(_ doc: PDFDocument) -> ([String], Bool) {
        var ocr = false
        let pages = (0..<doc.pageCount).compactMap { doc.page(at: $0) }.map { page -> String in
            let s = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !s.isEmpty { return s }
            let lines = ocrCells(page).sorted { $0.midY > $1.midY }.map(\.text)
            if !lines.isEmpty { ocr = true }
            return lines.joined(separator: "\n")
        }
        return (pages, ocr)
    }

    /// Styled text of the whole document (fonts, bold, sizes), page by page.
    static func richText(_ doc: PDFDocument) -> (NSAttributedString, Bool) {
        let out = NSMutableAttributedString()
        var ocr = false
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            if i > 0 { out.append(NSAttributedString(string: "\n\n")) }
            if let styled = page.attributedString, !styled.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(styled)
            } else {
                let lines = ocrCells(page).sorted { $0.midY > $1.midY }.map(\.text)
                if !lines.isEmpty { ocr = true }
                out.append(NSAttributedString(string: lines.joined(separator: "\n"),
                                              attributes: [.font: NSFont.systemFont(ofSize: 11)]))
            }
        }
        // Text pulled out of PDFs carries no colour, which reads as white in Dark Mode exports.
        out.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: out.length)) { value, range, _ in
            if value == nil { out.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        }
        return (out, ocr)
    }

    /// A run of text and where it sits on the page (PDF points, origin bottom-left).
    struct Cell { var text: String; var minX: CGFloat; var maxX: CGFloat; var midY: CGFloat; var height: CGFloat }

    /// Splits the page into lines (using PDFKit's own line detection), then splits each line into
    /// cells wherever there's a gap much wider than a word space.
    static func textCells(_ page: PDFPage) -> [Cell] {
        guard let string = page.string, !string.isEmpty,
              let all = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        // Line boxes from PDFKit. Character boxes alone are tight around the ink ("o" vs "O" vs "g"),
        // so grouping by their centres splits real lines apart.
        var lines: [(box: CGRect, glyphs: [(ch: String, box: CGRect)])] = all.selectionsByLine()
            .map { ($0.bounds(for: page), []) }
            .filter { $0.box.height > 0 }
        guard !lines.isEmpty else { return [] }

        let ns = string as NSString
        for i in 0..<ns.length {
            let ch = ns.substring(with: NSRange(location: i, length: 1))
            if ch == "\n" || ch == "\r" { continue }
            // A selection over the same range as `string` keeps text and position in sync;
            // characterBounds(at:) drifts by one wherever PDFKit synthesized a space.
            guard let box = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page),
                  box.width > 0 || ch == " " else { continue }
            let mid = CGPoint(x: box.midX, y: box.midY)
            // The line whose box contains the glyph; otherwise the vertically nearest one.
            let li = lines.firstIndex { $0.box.insetBy(dx: -2, dy: 0).contains(mid) }
                ?? lines.indices.min { abs(lines[$0].box.midY - mid.y) < abs(lines[$1].box.midY - mid.y) }!
            lines[li].glyphs.append((ch, box))
        }

        var cells: [Cell] = []
        for line in lines.sorted(by: { $0.box.midY > $1.box.midY }) where !line.glyphs.isEmpty {
            let em = line.box.height
            var current: Cell?
            var lastMaxX = -CGFloat.infinity
            var pendingSpace = false
            for g in line.glyphs.sorted(by: { $0.box.minX < $1.box.minX }) {
                if g.ch.trimmingCharacters(in: .whitespaces).isEmpty { pendingSpace = true; continue }
                let gap = g.box.minX - lastMaxX
                if var c = current, gap < em * 0.75 {          // same cell
                    if pendingSpace || gap > em * 0.2 { c.text += " " }
                    c.text += g.ch
                    c.maxX = max(c.maxX, g.box.maxX)
                    current = c
                } else {                                      // wide gap → new cell
                    if let c = current { cells.append(c) }
                    current = Cell(text: g.ch, minX: g.box.minX, maxX: g.box.maxX, midY: line.box.midY, height: em)
                }
                lastMaxX = max(lastMaxX, g.box.maxX)
                pendingSpace = false
            }
            if let c = current { cells.append(c) }
        }
        return cells
    }

    /// Vision OCR on a 2× render of the page; each recognized text run becomes a cell.
    static func ocrCells(_ page: PDFPage) -> [Cell] {
        let bounds = page.bounds(for: .cropBox)
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: bounds.width * scale, height: bounds.height * scale))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .cropBox, to: ctx)
        guard let image = ctx.makeImage() else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            let b = obs.boundingBox // normalized, bottom-left origin
            return Cell(text: text, minX: bounds.minX + b.minX * bounds.width, maxX: bounds.minX + b.maxX * bounds.width,
                        midY: bounds.minY + b.midY * bounds.height, height: b.height * bounds.height)
        }
    }
}

// MARK: - Table reconstruction

enum TableBuilder {
    /// Turns positioned text runs into rows × columns: rows by vertical position,
    /// columns by clustering where runs start across the whole page.
    static func rows(from cells: [PDFConvert.Cell]) -> [[String]] {
        guard !cells.isEmpty else { return [] }

        // Rows
        let byY = cells.sorted { $0.midY > $1.midY }
        var rowGroups: [[PDFConvert.Cell]] = []
        for c in byY {
            if let first = rowGroups.last?.first, abs(first.midY - c.midY) < max(first.height, c.height) * 0.6 {
                rowGroups[rowGroups.count - 1].append(c)
            } else {
                rowGroups.append([c])
            }
        }

        // Column anchors: cluster the left edges of runs.
        let starts = cells.map(\.minX).sorted()
        var anchors: [CGFloat] = []
        var cluster: [CGFloat] = []
        for x in starts {
            if let last = cluster.last, x - last > 14 {
                anchors.append(cluster.min()!); cluster = []
            }
            cluster.append(x)
        }
        if !cluster.isEmpty { anchors.append(cluster.min()!) }

        return rowGroups.map { group in
            var row = Array(repeating: "", count: anchors.count)
            for c in group.sorted(by: { $0.minX < $1.minX }) {
                // Rightmost anchor at or left of the run's start (with a little tolerance).
                let col = anchors.lastIndex { $0 <= c.minX + 4 } ?? 0
                row[col] = row[col].isEmpty ? c.text : row[col] + " " + c.text
            }
            while row.last?.isEmpty == true { row.removeLast() }
            return row
        }.filter { !$0.isEmpty }
    }
}

// MARK: - XLSX writer

enum XLSXWriter {
    static func write(_ sheets: [SheetWorker.Sheet], to out: URL) throws {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default
        for dir in ["_rels", "xl/_rels", "xl/worksheets"] {
            try fm.createDirectory(at: tmp.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        func put(_ path: String, _ body: String) throws {
            try body.write(to: tmp.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        let n = sheets.count
        try put("[Content_Types].xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        \((1...n).map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined())
        </Types>
        """)
        try put("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """)
        var used = Set<String>()
        let names = sheets.map { sheet -> String in
            var name = String(sheet.name.filter { !"[]:*?/\\".contains($0) }.prefix(31))
            if name.isEmpty { name = "Sheet" }
            var unique = name, k = 2
            while used.contains(unique.lowercased()) { unique = "\(name.prefix(28)) \(k)"; k += 1 }
            used.insert(unique.lowercased())
            return unique
        }
        try put("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets>\(names.enumerated().map { "<sheet name=\"\(xml($0.element))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined())</sheets>
        </workbook>
        """)
        try put("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \((1...n).map { "<Relationship Id=\"rId\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined())
        </Relationships>
        """)
        for (i, sheet) in sheets.enumerated() {
            var rows = ""
            for (r, row) in sheet.rows.enumerated() {
                rows += "<row r=\"\(r + 1)\">"
                for (c, value) in row.enumerated() where !value.isEmpty {
                    let ref = column(c) + String(r + 1)
                    let numeric = value.replacingOccurrences(of: ",", with: "")
                    if let num = Double(numeric), numeric.first != "0" || numeric == "0" || numeric.hasPrefix("0.") {
                        rows += "<c r=\"\(ref)\"><v>\(num)</v></c>"
                    } else {
                        rows += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xml(value))</t></is></c>"
                    }
                }
                rows += "</row>"
            }
            try put("xl/worksheets/sheet\(i + 1).xml", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\(rows)</sheetData></worksheet>
            """)
        }
        try Shell.run("/usr/bin/zip", ["-X", "-r", "-q", "-nw", out.path, "[Content_Types].xml", "_rels", "xl"], cwd: tmp)
    }

    static func column(_ index: Int) -> String {
        var n = index + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    private static func xml(_ s: String) -> String {
        String(s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" })
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
