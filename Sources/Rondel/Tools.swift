import AppKit

/// A user-facing failure; `message` is shown in the toast.
struct WorkError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// External command-line tools. Apps launched from Finder get a minimal PATH, so we look in fixed places.
enum ExternalTool: String {
    case ffmpeg, ffprobe, pandoc, soffice, cwebp

    /// Tools bundled inside Rondel.app come first, so the app works without Homebrew.
    private static let searchDirs = [Bundle.main.resourceURL?.appendingPathComponent("bin").path].compactMap { $0 } + [
        "/opt/homebrew/bin", "/usr/local/bin",
        "/Applications/LibreOffice.app/Contents/MacOS",
    ]
    private static var cache: [ExternalTool: String?] = [:]
    private static let lock = NSLock()

    var path: String? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        if let hit = Self.cache[self] { return hit }
        let found = Self.searchDirs.map { "\($0)/\(rawValue)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        Self.cache[self] = found
        return found
    }

    var isAvailable: Bool { path != nil }

    var installHint: String {
        switch self {
        case .ffmpeg, .ffprobe: "brew install ffmpeg"
        case .pandoc:           "brew install pandoc"
        case .soffice:          "Needs LibreOffice"
        case .cwebp:            "brew install webp"
        }
    }

    func require() throws -> String {
        guard let path else { throw WorkError(installHint) }
        return path
    }
}

/// True when running headless (`--cli`), so actions skip windows and panels.
enum AppMode {
    nonisolated(unsafe) static var isCLI = false
}

enum AppCheck {
    static func installed(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
    static var pages: Bool { installed("com.apple.iWork.Pages") }
    static var keynote: Bool { installed("com.apple.iWork.Keynote") }
}

enum Shell {
    /// Runs a program to completion. Output goes through temp files so big stderr streams (ffmpeg) can't deadlock.
    /// Runs a program to completion. Output goes through temp files so big stderr streams (ffmpeg) can't deadlock.
    /// `onLine` streams stdout line by line instead (used for ffmpeg progress).
    /// The process is attached to the current Job, so Cancel terminates it.
    @discardableResult
    static func run(_ executable: String, _ args: [String], cwd: URL? = nil, stdout: URL? = nil,
                    onLine: ((String) -> Void)? = nil) throws -> String {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let outURL = stdout ?? tmp.appendingPathComponent("out")
        let errURL = tmp.appendingPathComponent("err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.standardInput = FileHandle.nullDevice
        var pipe: Pipe?
        if let onLine {
            let pp = Pipe()
            var buffer = Data()
            pp.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    onLine(line)
                }
            }
            p.standardOutput = pp
            pipe = pp
        } else {
            p.standardOutput = try FileHandle(forWritingTo: outURL)
        }
        p.standardError = try FileHandle(forWritingTo: errURL)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        try Job.checkCancelled()
        try p.run()
        Job.current?.attach(p)
        p.waitUntilExit()
        Job.current?.attach(nil)
        pipe?.fileHandleForReading.readabilityHandler = nil
        if Job.current?.isCancelled == true { throw CancelledError() }

        let out = stdout == nil && onLine == nil ? ((try? String(contentsOf: outURL, encoding: .utf8)) ?? "") : ""
        if p.terminationStatus != 0 {
            let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            let line = err.split(separator: "\n").last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            Log.write("command failed: \(executable) \(args.joined(separator: " "))\n\(err.suffix(1500))")
            throw WorkError(line.map { String($0.prefix(140)) } ?? "\(URL(fileURLWithPath: executable).lastPathComponent) failed")
        }
        return out
    }

    /// Like `run` but returns stderr too (ffmpeg writes analysis results there).
    static func runCapturingStderr(_ executable: String, _ args: [String]) throws -> String {
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let errURL = tmp.appendingPathComponent("err")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = try FileHandle(forWritingTo: errURL)
        try p.run(); p.waitUntilExit()
        return (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    }

    /// Runs AppleScript on the main thread (NSAppleScript isn't thread-safe).
    static func appleScript(_ source: String) throws {
        var failure: String?
        let work = {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error { failure = error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed" }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
        if let failure { throw WorkError(failure) }
    }
}

enum FileOps {
    static func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Rondel-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// "a.mp4" → "a 2.mp4", "a 3.mp4"… if taken.
    static func unique(_ url: URL) -> URL {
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

    /// Sibling of `url` with a new extension: "talk.mov" → "talk.mp4".
    static func sibling(_ url: URL, ext: String) -> URL {
        unique(url.deletingPathExtension().appendingPathExtension(ext))
    }

    /// Sibling with a suffix: "talk.mov" + "muted" → "talk (muted).mov".
    static func sibling(_ url: URL, suffix: String, ext: String? = nil) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let e = ext ?? url.pathExtension
        return unique(url.deletingLastPathComponent().appendingPathComponent("\(base) (\(suffix)).\(e)"))
    }

    /// New folder next to `url`: "talk.mov" + "Frames" → "talk – Frames/".
    static func siblingFolder(_ url: URL, _ name: String) throws -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let folder = unique(url.deletingLastPathComponent().appendingPathComponent("\(base) – \(name)"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func size(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
    }

    static func onMain<T>(_ body: () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try body() }
        return try DispatchQueue.main.sync(execute: body)
    }
}

// MARK: - Option prompts (main thread)

/// Extra input some actions need, collected before the work starts.
enum ActionOptions {
    case none
    case password(String)
    case choice(Int)
    case range(start: Double, end: Double)
    case text(String)
}

enum Prompt {
    /// Pop-up list of choices. Returns the chosen index, or nil if cancelled.
    static func choose(_ title: String, _ message: String, options: [String], defaultIndex: Int = 0) -> Int? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let popup = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        popup.addItems(withTitles: options)
        popup.selectItem(at: defaultIndex)
        alert.accessoryView = popup
        return alert.runModal() == .alertFirstButtonReturn ? popup.indexOfSelectedItem : nil
    }

    /// Start/end times like "1:05" or "65.5". Returns seconds, or nil if cancelled.
    static func timeRange(_ title: String, duration: Double) -> (Double, Double)? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Length: \(format(duration)). Use m:ss or seconds."
        alert.addButton(withTitle: "Trim")
        alert.addButton(withTitle: "Cancel")

        let box = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 56))
        func row(_ label: String, _ value: String, y: CGFloat) -> NSTextField {
            let l = NSTextField(labelWithString: label)
            l.frame = CGRect(x: 0, y: y + 3, width: 50, height: 20)
            let f = NSTextField(frame: CGRect(x: 56, y: y, width: 140, height: 24))
            f.stringValue = value
            box.addSubview(l); box.addSubview(f)
            return f
        }
        let start = row("Start", "0:00", y: 30)
        let end = row("End", format(duration), y: 0)
        start.nextKeyView = end
        alert.accessoryView = box
        alert.window.initialFirstResponder = start

        while true {
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            if let s = parse(start.stringValue), let e = parse(end.stringValue), s >= 0, e > s, s < duration {
                return (s, min(e, duration))
            }
            alert.informativeText = "End must be after start, within \(format(duration))."
        }
    }

    static func format(_ seconds: Double) -> String {
        let s = max(0, seconds)
        let h = Int(s) / 3600, m = (Int(s) % 3600) / 60
        let sec = s - Double(h * 3600 + m * 60)
        let secText = sec.truncatingRemainder(dividingBy: 1) < 0.05 ? String(format: "%02d", Int(sec)) : String(format: "%04.1f", sec)
        return h > 0 ? "\(h):\(String(format: "%02d", m)):\(secText)" : "\(m):\(secText)"
    }

    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }

    static func inform(_ title: String, _ message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    static func password(title: String, info: String, confirm: Bool) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.icon = NSImage(systemSymbolName: "lock.doc.fill", accessibilityDescription: nil)
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(frame: CGRect(x: 0, y: confirm ? 30 : 0, width: 240, height: 24))
        field.placeholderString = "Password"
        let again = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        again.placeholderString = "Confirm password"
        let stack = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: confirm ? 54 : 24))
        stack.addSubview(field)
        if confirm { stack.addSubview(again); field.nextKeyView = again }
        alert.accessoryView = stack
        alert.window.initialFirstResponder = field

        while true {
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let pw = field.stringValue
            if pw.isEmpty { continue }
            if confirm && pw != again.stringValue {
                alert.informativeText = "Passwords didn't match — try again."
                again.stringValue = ""
                continue
            }
            return pw
        }
    }
}
