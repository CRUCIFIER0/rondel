import AppIntents
import Foundation
import UniformTypeIdentifiers

// Shortcuts / Siri actions. Each one runs the same job runner as the ring, so batches, History
// and failure reporting behave identically. Outputs are returned as files for the next action.

enum RondelFormat: String, AppEnum {
    case png, jpg, webp, heic, avif, tiff, gif, pdf
    case mp4, mov, mkv, webm, mp3, m4a, wav, flac, ogg, opus, aiff
    case docx, txt, md, html, epub, xlsx, pptx, csv, tsv, ods, srt, vtt
    case zip, tar, gzip

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"
    static let caseDisplayRepresentations: [RondelFormat: DisplayRepresentation] = [
        .png: "PNG", .jpg: "JPG", .webp: "WEBP", .heic: "HEIC", .avif: "AVIF", .tiff: "TIFF", .gif: "GIF", .pdf: "PDF",
        .mp4: "MP4", .mov: "MOV", .mkv: "MKV", .webm: "WEBM", .mp3: "MP3", .m4a: "M4A", .wav: "WAV", .flac: "FLAC",
        .ogg: "OGG", .opus: "OPUS", .aiff: "AIFF",
        .docx: "Word (DOCX)", .txt: "Plain Text", .md: "Markdown", .html: "HTML", .epub: "EPUB", .xlsx: "Excel (XLSX)",
        .pptx: "PowerPoint (PPTX)", .csv: "CSV", .tsv: "TSV", .ods: "ODS", .srt: "SRT Subtitles", .vtt: "VTT Subtitles",
        .zip: "ZIP", .tar: "TAR", .gzip: "TAR.GZ",
    ]
}

enum RondelTool: String, AppEnum {
    case compress, stripMetadata, rotate, resizeHalf, blackAndWhite, removeBackground, extractText
    case removeAudio, normalizeAudio, extract, zip

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"
    static let caseDisplayRepresentations: [RondelTool: DisplayRepresentation] = [
        .compress: "Compress",
        .stripMetadata: "Strip Metadata",
        .rotate: "Rotate 90°",
        .resizeHalf: "Resize to 50%",
        .blackAndWhite: "Black & White",
        .removeBackground: "Remove Background",
        .extractText: "Extract Text (OCR)",
        .removeAudio: "Remove Audio",
        .normalizeAudio: "Normalize Loudness",
        .extract: "Extract Archive",
        .zip: "Compress to ZIP",
    ]

    /// The ring command for this tool on a file of `kind`, if it applies.
    func command(for kind: FileKind) -> OrbitCommand? {
        switch (self, kind) {
        case (.compress, .pdf): .pdf(.compress)
        case (.compress, .image): .image(.compress)
        case (.compress, .video): .video(.compress)
        case (.compress, .audio): .audio(.compress)
        case (.stripMetadata, .pdf): .pdf(.metadata)
        case (.stripMetadata, .image): .image(.stripMetadata)
        case (.stripMetadata, .video): .video(.metadata)
        case (.stripMetadata, .audio): .audio(.metadata)
        case (.rotate, .pdf): .pdf(.rotate)
        case (.rotate, .image): .image(.rotate)
        case (.resizeHalf, .image): .image(.resize)
        case (.blackAndWhite, .image): .image(.grayscale)
        case (.removeBackground, .image): .image(.removeBackground)
        case (.extractText, .pdf): .pdfConvert(.txt)
        case (.extractText, .image): .image(.copyText)
        case (.removeAudio, .video): .video(.mute)
        case (.normalizeAudio, .audio): .audio(.normalize)
        case (.extract, .archive): .extract
        case (.zip, _): .file(.zip)
        default: nil
        }
    }
}

private enum IntentFiles {
    /// Real file URLs for the inputs; files handed over as data are written to a temp folder first.
    static func urls(_ files: [IntentFile]) throws -> [URL] {
        try files.map { file in
            if let url = file.fileURL { return url }
            let dir = FileOps.tempDir()
            let url = dir.appendingPathComponent(file.filename.isEmpty ? "File" : file.filename)
            try file.data.write(to: url)
            return url
        }
    }

    /// Runs one command per file kind and returns every output, or throws the first failure.
    static func run(_ groups: [(OrbitCommand, [URL])]) async throws -> [IntentFile] {
        var outputs: [IntentFile] = []
        for (command, files) in groups {
            let outcome = await JobRunner.runAndWait(command, files: files)
            if outcome.result.isError && outcome.result.outputs.isEmpty { throw WorkError(outcome.result.message) }
            outputs += outcome.result.outputs.map { IntentFile(fileURL: $0, filename: $0.lastPathComponent) }
        }
        return outputs
    }
}

struct ConvertFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Files"
    static let description = IntentDescription("Converts files to another format with Rondel. Results are saved next to the originals.",
                                               categoryName: "Convert")

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Format")
    var format: RondelFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$files) to \(\.$format)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let urls = try IntentFiles.urls(files)
        var groups: [(OrbitCommand, [URL])] = []
        for (kind, group) in Dictionary(grouping: urls, by: FileKind.init) {
            guard let command = FormatResolver.command(for: kind, to: format.rawValue) else {
                throw WorkError("Rondel can't convert \(group[0].pathExtension.uppercased()) files to \(format.rawValue.uppercased())")
            }
            groups.append((command, group))
        }
        return .result(value: try await IntentFiles.run(groups))
    }
}

struct ProcessFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Process Files"
    static let description = IntentDescription("Compresses, cleans, rotates, resizes or otherwise processes files with Rondel.",
                                               categoryName: "Tools")

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Tool")
    var tool: RondelTool

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$tool) \(\.$files)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let urls = try IntentFiles.urls(files)
        if tool == .zip { return .result(value: try await IntentFiles.run([(.file(.zip), urls)])) }
        var groups: [(OrbitCommand, [URL])] = []
        for (kind, group) in Dictionary(grouping: urls, by: FileKind.init) {
            guard let command = tool.command(for: kind) else {
                throw WorkError("That tool doesn't work on \(group[0].pathExtension.uppercased()) files")
            }
            groups.append((command, group))
        }
        return .result(value: try await IntentFiles.run(groups))
    }
}

struct SummarizeFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Summarize File"
    static let description = IntentDescription("Summarizes a PDF, document, book, subtitle file or recording. Uses Apple Intelligence when available.",
                                               categoryName: "Tools")

    @Parameter(title: "File", supportedContentTypes: [.item])
    var file: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Summarize \(\.$file)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = try IntentFiles.urls([file])[0]
        let summary: Summarizer.Summary = try await withCheckedThrowingContinuation { continuation in
            AppQueues.work.async {
                continuation.resume(with: Result { try Summarizer.summarize(url) })
            }
        }
        return .result(value: summary.text, dialog: "\(summary.text)")
    }
}

struct RondelShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SummarizeFileIntent(),
                    phrases: ["Summarize a file with \(.applicationName)", "\(.applicationName) summarize"],
                    shortTitle: "Summarize File", systemImageName: "text.append")
        AppShortcut(intent: ConvertFilesIntent(),
                    phrases: ["Convert files with \(.applicationName)"],
                    shortTitle: "Convert Files", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: ProcessFilesIntent(),
                    phrases: ["Process files with \(.applicationName)"],
                    shortTitle: "Process Files", systemImageName: "wand.and.stars")
    }
}
