import AppKit

/// Where finished files go: next to the original (default) or one folder the user picked.
enum OutputSettings {
    private static let useFolderKey = "outputUseFolder"
    private static let folderKey = "outputFolderPath"

    static var useFolder: Bool {
        get { UserDefaults.standard.bool(forKey: useFolderKey) && folder != nil }
        set { UserDefaults.standard.set(newValue, forKey: useFolderKey) }
    }

    static var folder: URL? {
        get { UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { UserDefaults.standard.set(newValue?.path, forKey: folderKey) }
    }

    /// The folder results should land in, or nil for "next to the original".
    static var destination: URL? {
        guard useFolder, let folder else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Directory for a result made from `source` (used by actions that show the file right away).
    static func directory(for source: URL) -> URL {
        destination ?? source.deletingLastPathComponent()
    }

    /// Actions whose "outputs" are the originals themselves, so they must never be moved.
    static func keepsInPlace(_ command: OrbitCommand) -> Bool {
        switch command {
        case .file(.rename), .folder(.rename): true
        default: false
        }
    }

    /// Moves finished outputs into the chosen folder (unique names). Anything that fails to move stays put.
    static func relocate(_ outputs: [URL], for command: OrbitCommand) -> [URL] {
        guard let dest = destination, !keepsInPlace(command) else { return outputs }
        let fm = FileManager.default
        return outputs.map { url in
            if url.deletingLastPathComponent().standardizedFileURL == dest.standardizedFileURL { return url }
            guard fm.fileExists(atPath: url.path) else { return url }
            let target = FileOps.unique(dest.appendingPathComponent(url.lastPathComponent))
            do { try fm.moveItem(at: url, to: target); return target }
            catch { Log.write("couldn't move \(url.path) to \(dest.path): \(error.localizedDescription)"); return url }
        }
    }

    /// Asks for a folder. Returns true if one was chosen.
    @discardableResult
    static func chooseFolder() -> Bool {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Choose where Rondel saves results"
        panel.prompt = "Use This Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        folder = url
        useFolder = true
        return true
    }
}
