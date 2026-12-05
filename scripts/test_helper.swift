// Helper for scripts/run_tests.py.
//   test_helper fixtures <dir>   → sample PDFs and images
//   test_helper pdfinfo <file>   → JSON {pages, locked, encrypted, text, width, height, rotation}
import AppKit
import PDFKit

func sRGB() -> CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB)! }

/// Draws text pages into a PDF with Core Graphics (real, selectable text).
func textPDF(_ url: URL, pages: [[String]], heading: String) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    for (i, lines) in pages.enumerated() {
        ctx.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("\(heading) — page \(i + 1)" as NSString).draw(at: NSPoint(x: 56, y: 720),
                                                         withAttributes: [.font: NSFont.boldSystemFont(ofSize: 20)])
        for (j, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 56, y: 680 - CGFloat(j) * 18),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
}

func bitmap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    return ctx.makeImage()!
}

func savePNG(_ img: CGImage, _ url: URL) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: url)
}

func fixtures(_ dir: URL) {
    let fm = FileManager.default
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

    let prose = [
        "Rondel converts and edits files from a ring menu in Finder.",
        "The quarterly revenue grew by 18 percent compared with last year.",
        "Most of the growth came from new customers in Europe and Asia.",
        "Operating costs stayed flat, so the margin improved to 24 percent.",
        "The team plans to hire twelve engineers before the end of March.",
        "Customer satisfaction scores reached a record high of 92 points.",
        "A new data centre in Frankfurt will open in the second quarter.",
        "The board approved a budget of 4.2 million for research next year.",
    ]
    textPDF(dir.appendingPathComponent("report.pdf"), pages: Array(repeating: prose, count: 3), heading: "Quarterly Report")
    textPDF(dir.appendingPathComponent("appendix.pdf"), pages: [prose, prose], heading: "Appendix")

    // Table PDF: a grid with text in columns, for PDF → XLSX.
    do {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(dir.appendingPathComponent("table.pdf") as CFURL, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let rows = [["Region", "Product", "Units", "Revenue"], ["Europe", "Widget", "1200", "54000"],
                    ["Asia", "Gadget", "860", "43000"], ["Americas", "Widget", "1500", "67500"], ["Africa", "Gizmo", "300", "9000"]]
        let xs: [CGFloat] = [60, 200, 340, 450]
        for (r, row) in rows.enumerated() {
            for (c, cell) in row.enumerated() {
                (cell as NSString).draw(at: NSPoint(x: xs[c], y: 700 - CGFloat(r) * 24),
                                        withAttributes: [.font: r == 0 ? NSFont.boldSystemFont(ofSize: 12) : NSFont.systemFont(ofSize: 12)])
            }
        }
        ctx.endPDFPage(); ctx.closePDF()
    }

    // Image-heavy PDF (for compression) — a noisy gradient that compresses well as JPEG.
    let noisy = bitmap(2000, 1400) { ctx in
        let g = CGGradient(colorsSpace: sRGB(), colors: [CGColor(srgbRed: 1, green: 0.5, blue: 0.2, alpha: 1),
                                                         CGColor(srgbRed: 0.2, green: 0.3, blue: 0.9, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 2000, y: 1400), options: [])
        for _ in 0..<4000 {
            ctx.setFillColor(CGColor(srgbRed: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 0.5))
            ctx.fill(CGRect(x: .random(in: 0...2000), y: .random(in: 0...1400), width: 6, height: 6))
        }
    }
    do {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(dir.appendingPathComponent("photos.pdf") as CFURL, mediaBox: &box, nil)!
        for i in 0..<2 {
            ctx.beginPDFPage(nil)
            ctx.draw(noisy, in: CGRect(x: 56, y: 300, width: 500, height: 350))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            ("Photo page \(i + 1)" as NSString).draw(at: NSPoint(x: 56, y: 700), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    // Scanned PDF: text rendered into an image, no text layer (needs OCR).
    let scan = bitmap(1700, 2200) { ctx in
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: 1700, height: 2200))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("INVOICE 4821\nTotal due: $1,250.00\nThank you for your business" as NSString)
            .draw(at: NSPoint(x: 150, y: 1700), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 72), .foregroundColor: NSColor.black])
    }
    let scanDoc = PDFDocument()
    scanDoc.insert(PDFPage(image: NSImage(cgImage: scan, size: NSSize(width: 612, height: 792)))!, at: 0)
    scanDoc.write(to: dir.appendingPathComponent("scanned.pdf"))

    // Password-protected PDF (password: rondel).
    PDFDocument(url: dir.appendingPathComponent("appendix.pdf"))!
        .write(to: dir.appendingPathComponent("locked.pdf"), withOptions: [.userPasswordOption: "rondel", .ownerPasswordOption: "rondel"])

    // Images: transparent text PNG (for OCR / alpha handling) and a big PNG (for resize/compress).
    savePNG(bitmap(1200, 400) { ctx in
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("Invoice 4821\nTotal due: $1,250.00" as NSString).draw(at: NSPoint(x: 40, y: 100),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: NSColor.black])
    }, dir.appendingPathComponent("text.png"))
    savePNG(noisy, dir.appendingPathComponent("big.png"))
    print("fixtures ok")
}

func pdfinfo(_ url: URL) {
    var out: [String: Any] = ["pages": 0, "locked": false, "encrypted": false, "text": ""]
    if let d = PDFDocument(url: url) {
        out["pages"] = d.pageCount
        out["locked"] = d.isLocked
        out["encrypted"] = d.isEncrypted
        out["text"] = String((d.string ?? "").prefix(4000))
        if let p = d.page(at: 0) {
            let b = p.bounds(for: .mediaBox)
            out["width"] = Int(b.width); out["height"] = Int(b.height); out["rotation"] = p.rotation
        }
        out["attributes"] = (d.documentAttributes ?? [:]).keys.map { "\($0)" }.sorted()
    } else {
        out["error"] = "unreadable"
    }
    let data = try! JSONSerialization.data(withJSONObject: out)
    print(String(decoding: data, as: UTF8.self))
}

let args = CommandLine.arguments
switch args.count > 2 ? args[1] : "" {
case "fixtures": fixtures(URL(fileURLWithPath: args[2]))
case "pdfinfo": pdfinfo(URL(fileURLWithPath: args[2]))
default: print("usage: test_helper fixtures <dir> | pdfinfo <file>"); exit(2)
}
