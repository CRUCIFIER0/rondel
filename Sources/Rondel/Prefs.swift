import Foundation

/// All user preferences, backed by UserDefaults. The Settings window binds to the same keys with @AppStorage.
enum Prefs {
    enum Key {
        static let triggerShift = "triggerShift"
        static let triggerCommand = "triggerCommand"
        static let triggerOption = "triggerOption"
        static let revealWhenDone = "revealWhenDone"
        static let playDoneSound = "playDoneSound"
        static let imageQuality = "imageQuality"
        static let imageCompression = "imageCompression"
        static let videoCompression = "videoCompression"
        static let videoMaxEdge = "videoMaxEdge"
        static let audioBitrate = "audioBitrate"
        static let pdfCompression = "pdfCompression"
        static let historyLimit = "historyLimit"
    }

    /// Call once at launch so every key has a default.
    static func register() {
        UserDefaults.standard.register(defaults: factoryDefaults)
    }

    /// Ignore the user's saved settings for this process (used by automated test runs).
    static func useFactoryDefaults() {
        UserDefaults.standard.setVolatileDomain(factoryDefaults.merging(["outputUseFolder": false]) { $1 },
                                                forName: UserDefaults.argumentDomain)
    }

    static let factoryDefaults: [String: Any] = [
            Key.triggerShift: true, Key.triggerCommand: true, Key.triggerOption: true,
            Key.revealWhenDone: false, Key.playDoneSound: true,
            Key.imageQuality: 85.0,
            Key.imageCompression: Strength.balanced.rawValue,
            Key.videoCompression: Strength.balanced.rawValue,
            Key.videoMaxEdge: 1920,
            Key.audioBitrate: 96,
            Key.pdfCompression: Strength.balanced.rawValue,
            Key.historyLimit: 500,
            "hoverSoundsEnabled": true, "hoverSoundStyle": "wood", "hoverSoundVolume": "medium",
    ]

    private static var d: UserDefaults { .standard }

    /// How hard "Compress" squeezes. Each kind of file maps this to its own numbers.
    enum Strength: String, CaseIterable, Identifiable {
        case light, balanced, strong
        var id: String { rawValue }
        var title: String { rawValue.capitalized }

        var imageQuality: Double { [0.82, 0.62, 0.42][index] }
        var imageMaxEdge: Int { [3840, 2560, 1600][index] }   // lossless formats can only shrink by resizing
        var videoCRF: Int { [23, 28, 33][index] }
        var pdfQuality: Double { [0.8, 0.65, 0.45][index] }
        var pdfDPI: Int { [220, 150, 110][index] }
        private var index: Int { Self.allCases.firstIndex(of: self)! }
    }

    static func trigger(_ kind: TriggerKind) -> Bool {
        switch kind {
        case .shift: d.bool(forKey: Key.triggerShift)
        case .command: d.bool(forKey: Key.triggerCommand)
        case .option: d.bool(forKey: Key.triggerOption)
        }
    }

    static var revealWhenDone: Bool { d.bool(forKey: Key.revealWhenDone) }
    static var playDoneSound: Bool { d.bool(forKey: Key.playDoneSound) }
    /// Quality for converting to JPG/HEIC/AVIF/WEBP, 0…1.
    static var imageQuality: Double { min(max(d.double(forKey: Key.imageQuality), 40), 100) / 100 }
    static var imageCompression: Strength { Strength(rawValue: d.string(forKey: Key.imageCompression) ?? "") ?? .balanced }
    static var videoCompression: Strength { Strength(rawValue: d.string(forKey: Key.videoCompression) ?? "") ?? .balanced }
    /// Longest side when compressing video; 0 keeps the original size.
    static var videoMaxEdge: Int { d.integer(forKey: Key.videoMaxEdge) }
    static var audioBitrate: Int { max(d.integer(forKey: Key.audioBitrate), 32) }
    static var pdfCompression: Strength { Strength(rawValue: d.string(forKey: Key.pdfCompression) ?? "") ?? .balanced }
    static var historyLimit: Int { max(d.integer(forKey: Key.historyLimit), 50) }
}
