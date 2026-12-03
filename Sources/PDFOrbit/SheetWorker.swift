import AppKit

// MARK: - Spreadsheets

enum SheetFormat: String, CaseIterable {
    case ods, csv, tsv, pdf
    var label: String { rawValue.uppercased() }
}

/// Reads CSV/TSV/XLSX/ODS natively (XLS via LibreOffice) and writes ODS/CSV/TSV/PDF.
enum SheetWorker {
    struct Sheet { var name: String; var rows: [[String]] }

    static func convert(_ files: [URL], to format: SheetFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files where url.pathExtension.lowercased() != format.rawValue {
            let sheets = try read(url)
            guard sheets.contains(where: { !$0.rows.isEmpty }) else { throw WorkError("“\(url.lastPathComponent)” is empty") }
            outputs += try write(sheets, like: url, as: format)
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) files"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    // MARK: Reading

    static func read(_ url: URL) throws -> [Sheet] {
        let name = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "csv":
            return [Sheet(name: name, rows: parseDelimited(try text(url), separator: sniffSeparator(try text(url))))]
        case "tsv", "tab":
            return [Sheet(name: name, rows: parseDelimited(try text(url), separator: "\t"))]
        case "xlsx", "xlsm": return try readXLSX(url)
        case "ods": return try readODS(url)
        case "xls":
            guard let soffice = ExternalTool.soffice.path else { throw WorkError("Old .xls files need LibreOffice") }
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            let xlsx = tmp.appendingPathComponent("\(name).xlsx")
            try DocWorker.office(url, to: "xlsx", using: soffice, out: xlsx)
            return try readXLSX(xlsx)
        default:
            throw WorkError("Can't read .\(url.pathExtension) spreadsheets")
        }
    }

    private static func text(_ url: URL) throws -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        return try String(contentsOf: url, encoding: .isoLatin1)
    }

    /// Excel in some locales writes ";"-separated "CSV".
    private static func sniffSeparator(_ s: String) -> Character {
        let head = s.prefix(4000)
        return head.filter { $0 == ";" }.count > head.filter { $0 == "," }.count ? ";" : ","
    }

    /// RFC 4180: quoted fields, doubled quotes, newlines inside quotes.
    static func parseDelimited(_ s: String, separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var inQuotes = false
        var chars = Array(s.replacingOccurrences(of: "\r\n", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else { field.append(c) }
            } else if c == "\"" { inQuotes = true }
            else if c == separator { row.append(field); field = "" }
            else if c == "\n" || c == "\r" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    private static func unzip(_ archive: URL, _ member: String) throws -> Data {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("member")
        try Shell.run("/usr/bin/unzip", ["-p", archive.path, member], stdout: out)
        return try Data(contentsOf: out)
    }

    private static func readXLSX(_ url: URL) throws -> [Sheet] {
        let shared = (try? unzip(url, "xl/sharedStrings.xml")).map(SharedStringsParser.parse) ?? []
        let workbook = WorkbookParser.parse(try unzip(url, "xl/workbook.xml"))
        let rels = RelsParser.parse((try? unzip(url, "xl/_rels/workbook.xml.rels")) ?? Data())

        var sheets: [Sheet] = []
        for (i, entry) in workbook.enumerated() {
            var target = rels[entry.rid] ?? "worksheets/sheet\(i + 1).xml"
            if target.hasPrefix("/") { target.removeFirst() } else { target = "xl/" + target }
            guard let data = try? unzip(url, target) else { continue }
            sheets.append(Sheet(name: entry.name, rows: XLSXSheetParser.parse(data, shared: shared)))
        }
        return sheets
    }

    private static func readODS(_ url: URL) throws -> [Sheet] {
        ODSParser.parse(try unzip(url, "content.xml"))
    }

    // MARK: Writing

    private static func write(_ sheets: [Sheet], like url: URL, as format: SheetFormat) throws -> [URL] {
        let nonEmpty = sheets.filter { !$0.rows.isEmpty }
        switch format {
        case .csv, .tsv:
            let sep = format == .csv ? "," : "\t"
            return try nonEmpty.map { sheet in
                let out = nonEmpty.count == 1
                    ? FileOps.sibling(url, ext: format.rawValue)
                    : FileOps.unique(url.deletingLastPathComponent().appendingPathComponent(
                        "\(url.deletingPathExtension().lastPathComponent) – \(sheet.name).\(format.rawValue)"))
                let body = sheet.rows.map { $0.map { escape($0, sep: sep) }.joined(separator: sep) }.joined(separator: "\n")
                try (body + "\n").write(to: out, atomically: true, encoding: .utf8)
                return out
            }
        case .ods:
            let out = FileOps.sibling(url, ext: "ods")
            try writeODS(nonEmpty, to: out)
            return [out]
        case .pdf:
            let out = FileOps.sibling(url, ext: "pdf")
            try TablePDF.render(nonEmpty, to: out)
            return [out]
        }
    }

    private static func escape(_ field: String, sep: String) -> String {
        guard field.contains(sep) || field.contains("\"") || field.contains("\n") else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func writeODS(_ sheets: [Sheet], to out: URL) throws {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try "application/vnd.oasis.opendocument.spreadsheet".write(to: tmp.appendingPathComponent("mimetype"),
                                                                   atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">
         <manifest:file-entry manifest:full-path="/" manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/>
         <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
        </manifest:manifest>
        """.write(to: tmp.appendingPathComponent("META-INF/manifest.xml"), atomically: true, encoding: .utf8)

        var body = ""
        for sheet in sheets {
            body += "<table:table table:name=\"\(xml(sheet.name))\">"
            for row in sheet.rows {
                body += "<table:table-row>"
                for cell in row {
                    if cell.isEmpty { body += "<table:table-cell/>"; continue }
                    if let n = Double(cell.replacingOccurrences(of: ",", with: "")), !cell.hasPrefix("0") || cell == "0" || cell.hasPrefix("0.") {
                        body += "<table:table-cell office:value-type=\"float\" office:value=\"\(n)\"><text:p>\(xml(cell))</text:p></table:table-cell>"
                    } else {
                        body += "<table:table-cell office:value-type=\"string\"><text:p>\(xml(cell))</text:p></table:table-cell>"
                    }
                }
                body += "</table:table-row>"
            }
            body += "</table:table>"
        }
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.2">
        <office:body><office:spreadsheet>\(body)</office:spreadsheet></office:body></office:document-content>
        """.write(to: tmp.appendingPathComponent("content.xml"), atomically: true, encoding: .utf8)

        // mimetype must be the first entry, stored uncompressed.
        try Shell.run("/usr/bin/zip", ["-X", "-0", "-q", out.path, "mimetype"], cwd: tmp)
        try Shell.run("/usr/bin/zip", ["-X", "-r", "-q", out.path, "META-INF", "content.xml"], cwd: tmp)
    }
}

// MARK: - Table PDF

/// Draws sheets as a paginated grid with Core Graphics + Core Text.
/// Fast for thousands of rows, thread-safe, header row repeated on every page,
/// and sheets wider than a page continue on further pages (column groups).
enum TablePDF {
    private static let fontSize: CGFloat = 7.5
    private static let rowHeight: CGFloat = 13
    private static let margin: CGFloat = 30
    private static let maxColumnWidth: CGFloat = 220
    private static let minColumnWidth: CGFloat = 26
    private static let padding: CGFloat = 4

    static func render(_ sheets: [SheetWorker.Sheet], to out: URL) throws {
        let paper = DocWorker.paperSize(landscape: true)
        var box = CGRect(origin: .zero, size: paper)
        guard let pdf = CGContext(out as CFURL, mediaBox: &box, nil) else { throw WorkError("Couldn't make PDF") }

        let regular = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let bold = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let titleFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 11, nil)
        let usableWidth = paper.width - margin * 2
        let titleHeight: CGFloat = 22
        let bodyRowsPerPage = max(1, Int((paper.height - margin * 2 - titleHeight) / rowHeight) - 1)
        var pageCount = 0

        for sheet in sheets {
            let width = sheet.rows.map(\.count).max() ?? 0
            guard width > 0 else { continue }
            let rows = sheet.rows.map { $0 + Array(repeating: "", count: width - $0.count) }
            let header = rows[0]
            let body = Array(rows.dropFirst())

            // Column widths from the widest cell in the first 400 rows.
            let sample = rows.prefix(400)
            let widths: [CGFloat] = (0..<width).map { c in
                let widest = sample.map { measure(clean($0[c]), font: c == 0 ? bold : regular) }.max() ?? 0
                return min(maxColumnWidth, max(minColumnWidth, widest + padding * 2))
            }

            // Group columns so each group fits the page width.
            var groups: [Range<Int>] = []
            var start = 0, used: CGFloat = 0
            for c in 0..<width {
                if used + widths[c] > usableWidth, c > start { groups.append(start..<c); start = c; used = 0 }
                used += widths[c]
            }
            groups.append(start..<width)

            for (g, cols) in groups.enumerated() {
                let chunks = stride(from: 0, to: max(body.count, 1), by: bodyRowsPerPage).map {
                    Array(body[min($0, body.count)..<min($0 + bodyRowsPerPage, body.count)])
                }
                for (p, chunk) in chunks.enumerated() {
                    pdf.beginPDFPage(nil)
                    pageCount += 1
                    var title = sheet.name
                    if groups.count > 1 { title += "  ·  columns \(cols.lowerBound + 1)–\(cols.upperBound)" }
                    if chunks.count > 1 { title += "  ·  \(p + 1)/\(chunks.count)" }
                    _ = g
                    draw(title, font: titleFont, color: .black, at: CGPoint(x: margin, y: paper.height - margin - 12),
                         maxWidth: usableWidth, in: pdf)

                    var y = paper.height - margin - titleHeight
                    drawRow(header, cols: cols, widths: widths, top: y, header: true, font: bold, in: pdf)
                    y -= rowHeight
                    for (i, row) in chunk.enumerated() {
                        if i % 2 == 1 {
                            pdf.setFillColor(CGColor(gray: 0.965, alpha: 1))
                            pdf.fill(CGRect(x: margin, y: y - rowHeight, width: cols.reduce(0) { $0 + widths[$1] }, height: rowHeight))
                        }
                        drawRow(row, cols: cols, widths: widths, top: y, header: false, font: regular, in: pdf)
                        y -= rowHeight
                    }
                    pdf.endPDFPage()
                }
            }
        }
        if pageCount == 0 { pdf.beginPDFPage(nil); pdf.endPDFPage() }
        pdf.closePDF()
    }

    private static func drawRow(_ row: [String], cols: Range<Int>, widths: [CGFloat], top: CGFloat,
                                header: Bool, font: CTFont, in pdf: CGContext) {
        var x = margin
        let total = cols.reduce(0) { $0 + widths[$1] }
        if header {
            pdf.setFillColor(CGColor(gray: 0.9, alpha: 1))
            pdf.fill(CGRect(x: x, y: top - rowHeight, width: total, height: rowHeight))
        }
        pdf.setStrokeColor(CGColor(gray: 0.78, alpha: 1))
        pdf.setLineWidth(0.4)
        for c in cols {
            let cell = CGRect(x: x, y: top - rowHeight, width: widths[c], height: rowHeight)
            pdf.stroke(cell)
            let text = clean(row[c])
            if !text.isEmpty {
                let numeric = Double(text.replacingOccurrences(of: ",", with: "")) != nil
                let w = measure(text, font: font)
                let tx = numeric && !header ? x + widths[c] - padding - min(w, widths[c] - padding * 2) : x + padding
                draw(text, font: font, color: .black, at: CGPoint(x: tx, y: top - rowHeight + 3.6),
                     maxWidth: widths[c] - padding * 2, in: pdf)
            }
            x += widths[c]
        }
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\t", with: " ")
    }

    private static func line(_ s: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font,
                                                    .init(kCTForegroundColorAttributeName as String): color]
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    }

    private static func measure(_ s: String, font: CTFont) -> CGFloat {
        s.isEmpty ? 0 : CGFloat(CTLineGetTypographicBounds(line(s, font: font, color: .black), nil, nil, nil))
    }

    /// Draws one line of text, truncated with "…" to `maxWidth`.
    private static func draw(_ s: String, font: CTFont, color: CGColor, at p: CGPoint, maxWidth: CGFloat, in pdf: CGContext) {
        var l = line(s, font: font, color: color)
        if CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) > maxWidth {
            let ellipsis = line("…", font: font, color: color)
            l = CTLineCreateTruncatedLine(l, Double(maxWidth), .end, ellipsis) ?? l
        }
        pdf.textPosition = p
        CTLineDraw(l, pdf)
    }
}

// MARK: - XML parsers

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current = "", inT = false, inSI = false
    static func parse(_ data: Data) -> [String] {
        let p = SharedStringsParser(); let x = XMLParser(data: data); x.delegate = p; x.parse(); return p.strings
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if e == "si" { inSI = true; current = "" }
        if e == "t" { inT = true }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if inSI && inT { current += s } }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "t" { inT = false }
        if e == "si" { inSI = false; strings.append(current) }
    }
}

private final class WorkbookParser: NSObject, XMLParserDelegate {
    var sheets: [(name: String, rid: String)] = []
    static func parse(_ data: Data) -> [(name: String, rid: String)] {
        let p = WorkbookParser(); let x = XMLParser(data: data); x.delegate = p; x.parse(); return p.sheets
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if e == "sheet" { sheets.append((a["name"] ?? "Sheet", a["r:id"] ?? a.first { $0.key.hasSuffix(":id") }?.value ?? "")) }
    }
}

private final class RelsParser: NSObject, XMLParserDelegate {
    var map: [String: String] = [:]
    static func parse(_ data: Data) -> [String: String] {
        let p = RelsParser(); let x = XMLParser(data: data); x.delegate = p; x.parse(); return p.map
    }
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if e == "Relationship", let id = a["Id"], let t = a["Target"] { map[id] = t }
    }
}

private final class XLSXSheetParser: NSObject, XMLParserDelegate {
    private let shared: [String]
    private var cells: [Int: [Int: String]] = [:]
    private var row = 0, col = 0, type = "", value = "", capture = false
    init(shared: [String]) { self.shared = shared }

    static func parse(_ data: Data, shared: [String]) -> [[String]] {
        let p = XLSXSheetParser(shared: shared); let x = XMLParser(data: data); x.delegate = p; x.parse()
        guard let maxRow = p.cells.keys.max() else { return [] }
        let maxCol = p.cells.values.flatMap(\.keys).max() ?? 0
        return (0...maxRow).map { r in (0...maxCol).map { p.cells[r]?[$0] ?? "" } }
    }

    private static func column(_ ref: String) -> Int {
        ref.prefix { $0.isLetter }.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        switch e {
        case "row": row = (Int(a["r"] ?? "") ?? (row + 1)) - 1; col = -1
        case "c":
            col = a["r"].map(Self.column) ?? (col + 1)
            type = a["t"] ?? "n"; value = ""
        case "v", "t": capture = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if capture { value += s } }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "v", "t": capture = false
        case "c":
            var text = value
            if type == "s", let i = Int(value), i < shared.count { text = shared[i] }
            if type == "b" { text = value == "1" ? "TRUE" : "FALSE" }
            if !text.isEmpty { cells[row, default: [:]][col] = text }
        default: break
        }
    }
}

private final class ODSParser: NSObject, XMLParserDelegate {
    private var sheets: [SheetWorker.Sheet] = []
    private var rows: [[String]] = [], row: [String] = []
    private var cell = "", inCell = false, paragraphs = 0
    private var rowRepeat = 1, colRepeat = 1

    static func parse(_ data: Data) -> [SheetWorker.Sheet] {
        let p = ODSParser(); let x = XMLParser(data: data); x.delegate = p; x.parse(); return p.sheets
    }

    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        switch e {
        case "table:table": sheets.append(.init(name: a["table:name"] ?? "Sheet", rows: [])); rows = []
        case "table:table-row": row = []; rowRepeat = min(Int(a["table:number-rows-repeated"] ?? "1") ?? 1, 10_000)
        case "table:table-cell", "table:covered-table-cell":
            inCell = true; cell = ""; paragraphs = 0
            colRepeat = min(Int(a["table:number-columns-repeated"] ?? "1") ?? 1, 1_000)
        case "text:p": if paragraphs > 0 { cell += "\n" }; paragraphs += 1
        case "text:s": cell += String(repeating: " ", count: Int(a["text:c"] ?? "1") ?? 1)
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if inCell { cell += s } }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        switch e {
        case "table:table-cell", "table:covered-table-cell":
            inCell = false
            row += Array(repeating: cell, count: colRepeat)
        case "table:table-row":
            while row.last?.isEmpty == true { row.removeLast() }       // trailing empty cells
            rows += Array(repeating: row, count: row.isEmpty ? min(rowRepeat, 1) : rowRepeat)
        case "table:table":
            while rows.last?.isEmpty == true { rows.removeLast() }     // trailing empty rows
            let width = rows.map(\.count).max() ?? 0
            sheets[sheets.count - 1].rows = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
        default: break
        }
    }
}

// MARK: - Subtitles

enum SubtitleFormat: String, CaseIterable {
    case srt, vtt, txt
    var label: String { rawValue.uppercased() }
}

enum SubtitleWorker {
    struct Cue { var start: Double; var end: Double; var text: String }

    static func convert(_ files: [URL], to format: SubtitleFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files where url.pathExtension.lowercased() != format.rawValue {
            let cues = parse(try String(contentsOf: url, encoding: .utf8))
            guard !cues.isEmpty else { throw WorkError("No subtitles found in “\(url.lastPathComponent)”") }
            let out = FileOps.sibling(url, ext: format.rawValue)
            try render(cues, as: format).write(to: out, atomically: true, encoding: .utf8)
            outputs.append(out)
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) files"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    static func parse(_ s: String) -> [Cue] {
        let blocks = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let parts = lines[i].components(separatedBy: "-->")
            guard parts.count == 2, let a = time(parts[0]), let b = time(parts[1].split(separator: " ").first.map(String.init) ?? "")
            else { return nil }
            let text = lines[(i + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Cue(start: a, end: b, text: text)
        }
    }

    private static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = t.split(separator: ":").compactMap { Double($0) }
        guard parts.count >= 2 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private static func stamp(_ t: Double, comma: Bool) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, comma ? "," : ".", ms % 1000)
    }

    static func render(_ cues: [Cue], as format: SubtitleFormat) -> String {
        switch format {
        case .srt:
            return cues.enumerated().map { i, c in
                "\(i + 1)\n\(stamp(c.start, comma: true)) --> \(stamp(c.end, comma: true))\n\(c.text)"
            }.joined(separator: "\n\n") + "\n"
        case .vtt:
            return "WEBVTT\n\n" + cues.map { c in
                "\(stamp(c.start, comma: false)) --> \(stamp(c.end, comma: false))\n\(c.text)"
            }.joined(separator: "\n\n") + "\n"
        case .txt:
            let stripTags = { (s: String) in s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) }
            return cues.map { stripTags($0.text) }.joined(separator: "\n") + "\n"
        }
    }
}

// MARK: - Archives

enum ArchiveFormat: String, CaseIterable {
    case zip, tar, gzip
    var label: String { rawValue.uppercased() }
    var ext: String { self == .gzip ? "tar.gz" : rawValue }

    init?(url: URL) {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".zip") { self = .zip }
        else if name.hasSuffix(".tar") { self = .tar }
        else if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz") { self = .gzip }
        else { return nil }
    }
}

enum ArchiveWorker {
    static let extensions: Set<String> = ["zip", "tar", "tgz", "gz", "tbz", "tbz2", "bz2", "txz", "xz", "7z", "rar"]

    /// "photos.tar.gz" → "photos"
    static func baseName(_ url: URL) -> String {
        var name = url.lastPathComponent
        for suffix in [".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".tbz", ".txz", ".zip", ".tar", ".gz", ".bz2", ".xz", ".7z", ".rar"]
        where name.lowercased().hasSuffix(suffix) {
            name.removeLast(suffix.count); break
        }
        return name
    }

    static func extract(_ files: [URL]) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files {
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            try unpack(url, into: tmp)
            let items = try contents(of: tmp)
            guard !items.isEmpty else { throw WorkError("“\(url.lastPathComponent)” is empty") }
            let dir = url.deletingLastPathComponent()
            if items.count == 1 {
                // A single top-level item goes right next to the archive (no extra wrapper folder).
                let out = FileOps.unique(dir.appendingPathComponent(items[0].lastPathComponent))
                try FileManager.default.moveItem(at: items[0], to: out)
                outputs.append(out)
            } else {
                let out = FileOps.unique(dir.appendingPathComponent(baseName(url)))
                try FileManager.default.moveItem(at: tmp, to: out)
                try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) // for the defer
                outputs.append(out)
            }
        }
        let what = files.count == 1 ? "“\(files[0].lastPathComponent)”" : "\(files.count) archives"
        return WorkResult(message: "Extracted \(what)", outputs: outputs)
    }

    static func convert(_ files: [URL], to format: ArchiveFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files where ArchiveFormat(url: url) != format {
            let tmp = FileOps.tempDir()
            defer { try? FileManager.default.removeItem(at: tmp) }
            try unpack(url, into: tmp)
            let names = try contents(of: tmp).map(\.lastPathComponent)
            guard !names.isEmpty else { throw WorkError("“\(url.lastPathComponent)” is empty") }
            let out = FileOps.unique(url.deletingLastPathComponent()
                .appendingPathComponent("\(baseName(url)).\(format.ext)"))
            switch format {
            case .zip:
                // Plain zip: no __MACOSX/._ files, so it unpacks cleanly on Windows too.
                try Shell.run("/usr/bin/zip", ["-r", "-y", "-X", "-q", out.path] + names, cwd: tmp)
            case .tar:  try Shell.run("/usr/bin/tar", ["-cf", out.path, "-C", tmp.path] + names)
            case .gzip: try Shell.run("/usr/bin/tar", ["-czf", out.path, "-C", tmp.path] + names)
            }
            outputs.append(out)
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) archives"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    private static func unpack(_ url: URL, into dir: URL) throws {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".zip") {
            try Shell.run("/usr/bin/ditto", ["-x", "-k", url.path, dir.path])
        } else if (name.hasSuffix(".gz") || name.hasSuffix(".bz2") || name.hasSuffix(".xz")) && !name.contains(".tar.") {
            // Could be a compressed tarball or a single compressed file.
            do { try Shell.run("/usr/bin/tar", ["-xf", url.path, "-C", dir.path]) }
            catch {
                let tool = name.hasSuffix(".gz") ? "/usr/bin/gunzip" : name.hasSuffix(".bz2") ? "/usr/bin/bunzip2" : "/usr/bin/xz"
                let out = dir.appendingPathComponent(baseName(url))
                try Shell.run(tool, ["-c", url.path], stdout: out)
            }
        } else {
            try Shell.run("/usr/bin/tar", ["-xf", url.path, "-C", dir.path]) // bsdtar: tar, tgz, bz2, xz, 7z, rar…
        }
    }

    private static func contents(of dir: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { !["__MACOSX", ".DS_Store"].contains($0.lastPathComponent) }
    }
}
