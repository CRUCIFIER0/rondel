import AppKit
import FoundationModels
import NaturalLanguage
import PDFKit
import SwiftUI

/// Summaries of PDFs, documents, books, subtitles and recordings.
/// Uses Apple Intelligence (on-device) when it's ready; otherwise a built-in extractive summary.
enum Summarizer {
    struct Summary {
        var title: String
        var text: String          // markdown bullets
        var usedAI: Bool
        var wordCount: Int
        var transcript: URL?      // saved transcript for audio/video
    }

    // MARK: Ring action

    static func run(_ files: [URL]) throws -> WorkResult {
        guard let url = files.first else { throw WorkError("Nothing selected") }
        let summary = try summarize(url)
        // Written straight to its final place so the summary panel's "Open File" points at the right file.
        let out = FileOps.unique(OutputSettings.directory(for: url)
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) (summary).md"))
        let body = "# \(summary.title)\n\n\(summary.text)\n\n---\n*Summary of \(url.lastPathComponent) · \(summary.wordCount.formatted()) words · \(summary.usedAI ? "Apple Intelligence" : "Rondel quick summary")*\n"
        try body.write(to: out, atomically: true, encoding: .utf8)
        FileOps.onMain {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(summary.text, forType: .string)
            if !AppMode.isCLI { SummaryWindow.show(summary, source: url, file: out) }
        }
        var outputs = [out]
        if let t = summary.transcript { outputs.append(t) }
        return WorkResult(message: "Summary copied · \(summary.usedAI ? "Apple Intelligence" : "quick summary")", outputs: outputs)
    }

    /// Shared with Shortcuts.
    static func summarize(_ url: URL) throws -> Summary {
        var transcript: URL?
        let text = try extractText(url, transcript: &transcript)
        let words = text.split { $0.isWhitespace || $0.isNewline }.count
        guard words >= 8 else { throw WorkError("Not enough text to summarize") }
        try Job.checkCancelled()
        let title = url.deletingPathExtension().lastPathComponent
        if let ai = try? aiSummary(text), !ai.isEmpty {
            return Summary(title: title, text: ai, usedAI: true, wordCount: words, transcript: transcript)
        }
        return Summary(title: title, text: extractive(text), usedAI: false, wordCount: words, transcript: transcript)
    }

    // MARK: Text extraction

    static func extractText(_ url: URL, transcript: inout URL?) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch FileKind(url) {
        case .pdf:
            guard let doc = PDFDocument(url: url) else { throw WorkError("Couldn't open “\(url.lastPathComponent)”") }
            if doc.isLocked { throw WorkError("“\(url.lastPathComponent)” is locked — Unlock it first") }
            return PDFConvert.pageTexts(doc).0.joined(separator: "\n\n")
        case .subtitle:
            return SubtitleWorker.parse(try String(contentsOf: url, encoding: .utf8)).map(\.text)
                .joined(separator: " ").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        case .epub:
            return try viaPandoc(url)
        case .document:
            if ["txt", "text", "md", "markdown"].contains(ext) { return try String(contentsOf: url, encoding: .utf8) }
            return try Shell.run("/usr/bin/textutil", ["-convert", "txt", "-stdout", url.path])
        case .audio, .video:
            let segments = try MediaWorker.transcribe(url)
            let text = segments.map(\.substring).joined(separator: " ")
            let out = FileOps.sibling(url, suffix: "transcript", ext: "txt")
            try text.write(to: out, atomically: true, encoding: .utf8)
            transcript = out
            return text
        default:
            throw WorkError("Can't read text from “\(url.lastPathComponent)”")
        }
    }

    private static func viaPandoc(_ url: URL) throws -> String {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("text.txt")
        try DocWorker.pandoc(url, to: "plain", out: out, extra: ["--wrap=none"])
        return try String(contentsOf: out, encoding: .utf8)
    }

    // MARK: Apple Intelligence

    static var aiAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Map-reduce over ~6k-character chunks so long documents fit the on-device context window.
    private static func aiSummary(_ text: String) throws -> String? {
        guard aiAvailable else { return nil }
        let instructions = "You summarize documents for a busy reader. Reply with 3 to 6 concise markdown bullet points that capture the key facts, decisions and numbers. No preamble, no closing remarks."
        let chunks = chunk(text, size: 6_000)
        if chunks.count == 1 { return try ask(instructions, "Summarize this:\n\n\(chunks[0])") }

        var partials: [String] = []
        for (i, c) in chunks.prefix(16).enumerated() {
            try Job.checkCancelled()
            Job.current?.report(Double(i) / Double(min(chunks.count, 16) + 1))
            partials.append(try ask(instructions, "Summarize this part of a longer document in 2 to 3 bullets:\n\n\(c)"))
        }
        return try ask(instructions, "These are summaries of consecutive parts of one document. Merge them into one summary:\n\n" + partials.joined(separator: "\n"))
    }

    private static func ask(_ instructions: String, _ prompt: String) throws -> String {
        var result: Result<String, Error> = .failure(WorkError("No answer"))
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let session = LanguageModelSession(instructions: instructions)
                result = .success(try await session.respond(to: prompt).content)
            } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result.get().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func chunk(_ text: String, size: Int) -> [String] {
        var chunks: [String] = [], current = ""
        for para in text.components(separatedBy: "\n") {
            if current.count + para.count > size, !current.isEmpty { chunks.append(current); current = "" }
            current += para + "\n"
            while current.count > size {
                chunks.append(String(current.prefix(size)))
                current = String(current.dropFirst(size))
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: Built-in extractive summary

    private static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "of", "to", "in", "on", "at", "for", "with", "by", "from", "as",
        "is", "are", "was", "were", "be", "been", "being", "it", "its", "this", "that", "these", "those", "i", "you",
        "he", "she", "we", "they", "them", "his", "her", "our", "their", "my", "your", "not", "no", "so", "than",
        "then", "there", "here", "have", "has", "had", "do", "does", "did", "will", "would", "can", "could", "should",
        "may", "might", "must", "also", "just", "about", "into", "over", "more", "most", "some", "such", "which",
        "who", "what", "when", "where", "how", "all", "any", "each", "other", "up", "out", "very", "one", "two",
    ]

    /// Scores sentences by how many frequent content words they contain, then keeps the best few in order.
    static func extractive(_ text: String) -> String {
        // Paragraphs first (keeps headings and list items apart even without full stops), then sentences.
        let tokenizer = NLTokenizer(unit: .sentence)
        var sentences: [String] = []
        var seen = Set<String>()
        // Re-join hard-wrapped lines: a line continues the previous one if that didn't end a sentence
        // and this one starts in lowercase.
        var paragraphs: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { paragraphs.append(""); continue }
            if let last = paragraphs.last, !last.isEmpty, let lastChar = last.last, !".!?:;".contains(lastChar),
               let first = line.first, first.isLowercase {
                paragraphs[paragraphs.count - 1] += " " + line
            } else {
                paragraphs.append(line)
            }
        }
        for para in paragraphs {
            let p = para.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            tokenizer.string = p
            tokenizer.enumerateTokens(in: p.startIndex..<p.endIndex) { range, _ in
                var s = p[range].trimmingCharacters(in: .whitespaces)
                if s.count > 320 { s = String(s.prefix(300)) + "…" }
                let wordCount = s.split(separator: " ").count
                if wordCount >= 6, seen.insert(s.lowercased()).inserted { sentences.append(s) }
                return true
            }
        }
        guard !sentences.isEmpty else {
            let flat = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            return "- " + String(flat.prefix(300)) + (flat.count > 300 ? "…" : "")
        }

        func words(_ s: String) -> [String] {
            s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                .filter { $0.count > 2 && !stopwords.contains($0) }
        }
        var freq: [String: Double] = [:]
        for s in sentences { for w in words(s) { freq[w, default: 0] += 1 } }
        let top = freq.values.max() ?? 1

        let scored = sentences.enumerated().map { i, s -> (Int, Double) in
            let ws = words(s)
            guard !ws.isEmpty else { return (i, 0) }
            var score = ws.reduce(0) { $0 + (freq[$1] ?? 0) / top } / sqrt(Double(ws.count))
            if i < 3 { score *= 1.25 }                                  // openings tend to carry the point
            if s.rangeOfCharacter(from: .decimalDigits) != nil { score *= 1.1 } // numbers matter
            return (i, score)
        }
        let keep = min(6, max(3, sentences.count / 12))
        let chosen = scored.sorted { $0.1 > $1.1 }.prefix(keep).map(\.0).sorted()
        return chosen.map { "- " + sentences[$0] }.joined(separator: "\n")
    }
}

// MARK: - Summary panel

struct SummaryView: View {
    let summary: Summarizer.Summary
    let source: URL
    let file: URL
    var close: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: summary.usedAI ? "apple.intelligence" : "text.append")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(OrbitCommand.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.title).font(.headline).lineLimit(1)
                    Text("\(summary.wordCount.formatted()) words · \(summary.usedAI ? "Apple Intelligence" : "Quick summary")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.glass).controlSize(.small)
            }
            ScrollView {
                Text((try? AttributedString(markdown: summary.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                     ?? AttributedString(summary.text))
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
            HStack {
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary.text, forType: .string)
                    copied = true
                }
                Button("Open File", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(file) }
                Spacer()
                if !summary.usedAI {
                    Text("Turn on Apple Intelligence for AI summaries").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.glass)
        }
        .padding(18)
        .frame(width: 460)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

enum SummaryWindow {
    private static var panels: [NSPanel] = []

    static func show(_ summary: Summarizer.Summary, source: URL, file: URL) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SummaryView(summary: summary, source: source, file: file) { [weak panel] in
            panel?.orderOut(nil)
            panels.removeAll { $0 === panel }
        })
        host.sizingOptions = [.preferredContentSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 24, y: screen.maxY - panel.frame.height - 24))
        }
        panels.append(panel)
        panel.orderFrontRegardless()
    }
}
