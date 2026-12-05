import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Formats (Shift menu)

enum ImageFormat: Int, CaseIterable {
    case png, jpeg, webp, heic, avif, tiff, bmp, pdf

    init(url: URL) {
        switch url.pathExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "webp": self = .webp
        case "heic", "heif": self = .heic
        case "avif": self = .avif
        case "tif", "tiff": self = .tiff
        case "bmp": self = .bmp
        case "pdf": self = .pdf
        default: self = .png // anything else is never "already" a ring format
        }
    }

    var label: String {
        switch self {
        case .png: "PNG"; case .jpeg: "JPG"; case .webp: "WEBP"; case .heic: "HEIC"
        case .avif: "AVIF"; case .tiff: "TIFF"; case .bmp: "BMP"; case .pdf: "PDF"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"; case .jpeg: "jpg"; case .webp: "webp"; case .heic: "heic"
        case .avif: "avif"; case .tiff: "tiff"; case .bmp: "bmp"; case .pdf: "pdf"
        }
    }

    /// ImageIO type identifier (WebP and PDF are written another way).
    var utType: UTType? {
        switch self {
        case .png: .png; case .jpeg: .jpeg; case .heic: .heic; case .tiff: .tiff; case .bmp: .bmp
        case .avif: UTType("public.avif")
        case .webp, .pdf: nil
        }
    }

    var isLossy: Bool { [.jpeg, .webp, .heic, .avif].contains(self) }
    var supportsAlpha: Bool { ![.jpeg, .bmp].contains(self) }

    var isAvailable: Bool { self == .webp ? ImageWorker.cwebpPath != nil : true }
    var unavailableHint: String { "brew install webp" }
}

// MARK: - Tools (Cmd menu)

enum ImageTool: Int, CaseIterable {
    case compress, resize, removeBackground, rotate, grayscale, blurFaces, copyText, stripMetadata

    var title: String {
        switch self {
        case .compress:         "Compress"
        case .resize:           "Resize to 50%"
        case .removeBackground: "Remove Background"
        case .rotate:           "Rotate 90°"
        case .grayscale:        "Black & White"
        case .blurFaces:        "Blur Faces"
        case .copyText:         "Copy Text (OCR)"
        case .stripMetadata:    "Strip Metadata"
        }
    }

    var caption: String {
        switch self {
        case .compress:         "COMPRESS"
        case .resize:           "RESIZE ½"
        case .removeBackground: "REMOVE BG"
        case .rotate:           "ROTATE"
        case .grayscale:        "B & W"
        case .blurFaces:        "BLUR FACES"
        case .copyText:         "COPY TEXT"
        case .stripMetadata:    "METADATA"
        }
    }

    var symbol: String {
        switch self {
        case .compress:         "arrow.down.right.and.arrow.up.left"
        case .resize:           "aspectratio"
        case .removeBackground: "person.and.background.dotted"
        case .rotate:           "rotate.right"
        case .grayscale:        "circle.lefthalf.filled"
        case .blurFaces:        "eye.slash"
        case .copyText:         "text.viewfinder"
        case .stripMetadata:    "tag.slash"
        }
    }

    var tint: Color {
        switch self {
        case .compress:         Color(red: 1.0, green: 0.30, blue: 0.16)
        case .resize:           .blue
        case .removeBackground: .purple
        case .rotate:           .teal
        case .grayscale:        .gray
        case .blurFaces:        .indigo
        case .copyText:         .green
        case .stripMetadata:    .pink
        }
    }
}

// MARK: - Worker

enum ImageWorker {
    enum Failure: LocalizedError {
        case unreadable(String), writeFailed(String), noSubject, noFaces, tool(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let n):  "Couldn't read “\(n)”"
            case .writeFailed(let n): "Couldn't save “\(n)”"
            case .noSubject:          "No clear subject found"
            case .noFaces:            "No faces found"
            case .tool(let m):        m
            }
        }
    }

    static let cwebpPath: String? = ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    private static let ci = CIContext(options: [.useSoftwareRenderer: false])

    static func progressText(_ command: OrbitCommand, count: Int) -> String {
        let noun = count == 1 ? "image" : "\(count) images"
        switch command {
        case .convert(let f): return "Converting \(noun) to \(f.label)…"
        case .image(let t):
            switch t {
            case .removeBackground: return "Removing background…"
            case .copyText:         return "Reading text…"
            case .blurFaces:        return "Finding faces…"
            default:                return "\(t.title)…"
            }
        default: return "Working…"
        }
    }

    // MARK: Convert

    static func convert(_ files: [URL], to format: ImageFormat) throws -> WorkResult {
        if format == .pdf { return try imagesToPDF(files) }
        var outputs: [URL] = []
        for url in files where ImageFormat(url: url) != format || FileKind(url) != .image {
            let image = try load(url)
            let out = uniqueURL(url.deletingPathExtension().appendingPathExtension(format.fileExtension))
            try write(image, to: out, format: format, quality: Prefs.imageQuality, metadataFrom: url)
            outputs.append(out)
        }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) images"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    private static func imagesToPDF(_ files: [URL]) throws -> WorkResult {
        let doc = PDFDocument()
        for url in files {
            let cg = try load(url)
            let nsImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            guard let page = PDFPage(image: nsImage) else { throw Failure.unreadable(url.lastPathComponent) }
            doc.insert(page, at: doc.pageCount)
        }
        let name = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "Images"
        let out = uniqueURL(files[0].deletingLastPathComponent().appendingPathComponent("\(name).pdf"))
        guard doc.write(to: out) else { throw Failure.writeFailed(out.lastPathComponent) }
        let msg = files.count == 1 ? "Saved “\(out.lastPathComponent)”" : "Combined \(files.count) images into a PDF"
        return WorkResult(message: msg, outputs: [out])
    }

    // MARK: Tools

    static func run(_ tool: ImageTool, files: [URL]) throws -> WorkResult {
        switch tool {
        case .compress:      return try compress(files)
        case .copyText:      return try copyText(files)
        case .stripMetadata: return try perFile(files, verb: "Removed metadata from") { try stripMetadata($0) }
        case .resize:
            return try perFile(files, verb: "Resized") { url in
                let img = try load(url)
                let out = try transformed(img, width: max(1, img.width / 2), height: max(1, img.height / 2)) { ctx, w, h in
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
                return try save(out, like: url, suffix: "50%")
            }
        case .rotate:
            return try perFile(files, verb: "Rotated") { url in
                let img = try load(url)
                let out = try transformed(img, width: img.height, height: img.width) { ctx, w, h in
                    // 90° clockwise
                    ctx.translateBy(x: 0, y: CGFloat(h))
                    ctx.rotate(by: -.pi / 2)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                }
                return try save(out, like: url, suffix: "rotated")
            }
        case .grayscale:
            return try perFile(files, verb: "Made black & white:") { url in
                let input = CIImage(cgImage: try load(url))
                let f = CIFilter.photoEffectNoir()
                f.inputImage = input
                guard let result = f.outputImage, let cg = ci.createCGImage(result, from: input.extent)
                else { throw Failure.tool("Filter failed") }
                return try save(cg, like: url, suffix: "b&w")
            }
        case .blurFaces:
            return try perFile(files, verb: "Blurred faces in") { try blurFaces($0) }
        case .removeBackground:
            return try perFile(files, verb: "Cut out") { try removeBackground($0) }
        }
    }

    private static func compress(_ files: [URL]) throws -> WorkResult {
        var before: Int64 = 0, after: Int64 = 0
        var outputs: [URL] = []
        var formatNote: String?
        for url in files {
            var img = try load(url)
            var format = ImageFormat(url: url)
            if FileKind(url) != .image || format == .pdf { format = .jpeg }
            // Lossless formats can only shrink by shrinking pixels: cap the long edge at 2560.
            let strength = Prefs.imageCompression
            if !format.isLossy, max(img.width, img.height) > strength.imageMaxEdge {
                let s = Double(strength.imageMaxEdge) / Double(max(img.width, img.height))
                let w = Int(Double(img.width) * s), h = Int(Double(img.height) * s)
                let src = img
                img = try transformed(img, width: w, height: h) { ctx, w, h in
                    ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            // PNG/TIFF/BMP can't get much smaller as themselves, so save opaque images as JPEG and
            // transparent ones as WebP (which keeps the transparency).
            if !format.isLossy {
                format = hasTransparency(img) ? (ImageFormat.webp.isAvailable ? .webp : .png) : .jpeg
                if format != ImageFormat(url: url) { formatNote = format.label }
            }
            let out = uniqueURL(url, suffix: "compressed", ext: format.fileExtension)
            try write(img, to: out, format: format, quality: strength.imageQuality, metadataFrom: url)
            let b = fileSize(url), a = fileSize(out)
            if a >= b { try? FileManager.default.removeItem(at: out); continue }
            before += b; after += a; outputs.append(out)
        }
        guard !outputs.isEmpty else {
            return WorkResult(message: "Already as small as it gets")
        }
        let fmt = ByteCountFormatter()
        let pct = Int((1 - Double(after) / Double(max(before, 1))) * 100)
        let note = formatNote.map { " · saved as \($0)" } ?? ""
        return WorkResult(message: "\(fmt.string(fromByteCount: before)) → \(fmt.string(fromByteCount: after))  (−\(pct)%)\(note)",
                          outputs: outputs)
    }

    /// True if any pixel is actually see-through (an alpha channel alone doesn't mean transparency).
    static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let w = min(image.width, 512), h = max(1, image.height * w / max(image.width, 1))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return true }
        for i in Swift.stride(from: 3, to: w * h * 4, by: 4) where data[i] < 250 { return true }
        return false
    }

    private static func stripMetadata(_ url: URL) throws -> URL {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(src)
        else { throw Failure.unreadable(url.lastPathComponent) }
        let out = uniqueURL(url, suffix: "no metadata", ext: url.pathExtension)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type, 1, nil)
        else { throw Failure.writeFailed(out.lastPathComponent) }
        // Lossless copy of the pixels with an empty metadata block (drops EXIF, GPS, XMP, IPTC).
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: true,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        if !CGImageDestinationCopyImageSource(dest, src, options as CFDictionary, nil) {
            // Some formats can't be copied losslessly; fall back to re-encoding without properties.
            try? FileManager.default.removeItem(at: out)
            let img = try load(url)
            try write(img, to: out, format: ImageFormat(url: url), quality: 0.95, metadataFrom: nil)
        }
        return out
    }

    private static func copyText(_ files: [URL]) throws -> WorkResult {
        var chunks: [String] = []
        for url in files {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            // Transparent pixels read as black to Vision, so put the image on white first.
            try VNImageRequestHandler(cgImage: flattened(try load(url))).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            chunks.append(lines.joined(separator: "\n"))
        }
        let text = chunks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return WorkResult(message: "No text found", isError: true) }
        let copy = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        if Thread.isMainThread { copy() } else { DispatchQueue.main.sync(execute: copy) }
        let words = text.split { $0.isWhitespace || $0.isNewline }.count
        return WorkResult(message: "Copied \(words) words")
    }

    private static func removeBackground(_ url: URL) throws -> URL {
        let cg = try load(url)
        let handler = VNImageRequestHandler(cgImage: cg)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure.noSubject }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                    croppedToInstancesExtent: false)
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let masked = ci.createCGImage(ciImage, from: ciImage.extent) else { throw Failure.tool("Masking failed") }
        let out = uniqueURL(url, suffix: "no background", ext: "png") // needs transparency
        try write(masked, to: out, format: .png, quality: 1, metadataFrom: nil)
        return out
    }

    private static func blurFaces(_ url: URL) throws -> URL {
        let cg = try load(url)
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: cg).perform([request])
        let faces = request.results ?? []
        guard !faces.isEmpty else { throw Failure.noFaces }

        let input = CIImage(cgImage: cg)
        let boxes = faces.map { VNImageRectForNormalizedRect($0.boundingBox, cg.width, cg.height) }
        guard let result = ci.createCGImage(pixelate(input, regions: boxes), from: input.extent)
        else { throw Failure.tool("Blur failed") }
        return try save(result, like: url, suffix: "faces blurred")
    }

    /// Pixelates soft-edged ovals around `regions` (pixel rects, CI coordinates: origin bottom-left).
    /// Shared by photo and video face redaction.
    static func pixelate(_ input: CIImage, regions: [CGRect]) -> CIImage {
        guard !regions.isEmpty else { return input }
        let extent = input.extent
        let pixellate = CIFilter.pixellate()
        pixellate.inputImage = input.clampedToExtent()
        pixellate.scale = Float(max(extent.width, extent.height) / 40) // chunky at any resolution
        guard let pixelated = pixellate.outputImage?.cropped(to: extent) else { return input }

        var mask = CIImage(color: .black).cropped(to: extent)
        for region in regions {
            let box = region.insetBy(dx: -region.width * 0.25, dy: -region.height * 0.3)
            let g = CIFilter.radialGradient()
            g.center = CGPoint(x: box.midX, y: box.midY)
            g.radius0 = Float(max(box.width, box.height) * 0.42)
            g.radius1 = Float(max(box.width, box.height) * 0.6)
            g.color0 = CIColor.white
            g.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let spot = g.outputImage?.cropped(to: extent) { mask = spot.composited(over: mask) }
        }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = pixelated
        blend.backgroundImage = input
        blend.maskImage = mask
        return blend.outputImage ?? input
    }

    // MARK: Helpers

    private static func perFile(_ files: [URL], verb: String, _ body: (URL) throws -> URL) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files { outputs.append(try body(url)) }
        let what = files.count == 1 ? "“\(files[0].deletingPathExtension().lastPathComponent)”" : "\(files.count) images"
        return WorkResult(message: "\(verb) \(what)", outputs: outputs)
    }

    /// Full-resolution image with EXIF orientation applied.
    static func load(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        else { throw Failure.unreadable(url.lastPathComponent) }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { throw Failure.unreadable(url.lastPathComponent) }
        return img
    }

    private static func transformed(_ image: CGImage, width: Int, height: Int,
                                    draw: (CGContext, Int, Int) -> Void) throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ?? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.tool("Out of memory") }
        ctx.interpolationQuality = .high
        draw(ctx, width, height)
        guard let out = ctx.makeImage() else { throw Failure.tool("Render failed") }
        return out
    }

    /// Saves in the original's format (JPEG for anything ImageIO can't write back).
    private static func save(_ image: CGImage, like url: URL, suffix: String) throws -> URL {
        var format = ImageFormat(url: url)
        if format == .pdf || !format.isAvailable || FileKind(url) != .image { format = .png }
        let out = uniqueURL(url, suffix: suffix, ext: format.fileExtension)
        try write(image, to: out, format: format, quality: 0.9, metadataFrom: url)
        return out
    }

    static func write(_ image: CGImage, to out: URL, format: ImageFormat, quality: Double, metadataFrom source: URL?) throws {
        let image = format.supportsAlpha ? image : flattened(image)

        if format == .webp {
            guard let cwebp = cwebpPath else { throw Failure.tool("WebP needs: brew install webp") }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try write(image, to: tmp, format: .png, quality: 1, metadataFrom: nil)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cwebp)
            p.arguments = ["-quiet", "-q", String(Int(quality * 100)), "-alpha_q", "100", tmp.path, "-o", out.path]
            try p.run(); p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw Failure.writeFailed(out.lastPathComponent) }
            return
        }

        guard let type = format.utType,
              let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil)
        else { throw Failure.writeFailed(out.lastPathComponent) }

        var props: [CFString: Any] = [:]
        if let source, let src = CGImageSourceCreateWithURL(source as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            props = p
            props[kCGImagePropertyOrientation] = 1 // pixels are already upright
            props.removeValue(forKey: kCGImagePropertyPixelWidth)
            props.removeValue(forKey: kCGImagePropertyPixelHeight)
            if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
        }
        if format.isLossy { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.writeFailed(out.lastPathComponent) }
    }

    /// Composites onto white for formats without transparency.
    private static func flattened(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(.white); ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage() ?? image
    }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
    }

    private static func uniqueURL(_ url: URL, suffix: String, ext: String) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        return uniqueURL(url.deletingLastPathComponent().appendingPathComponent("\(base) (\(suffix)).\(ext)"))
    }

    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent(), ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
