import SwiftUI

enum PDFAction: Int, CaseIterable, Identifiable {
    case compress, merge, split, rotate, images, text, protect, unlock, metadata, organize

    /// ⌘ ring order: Compress at 12 o'clock, Metadata at 3, Split at 6, Organize at 9 (as designed),
    /// with the remaining tools in between.
    static let toolsRing: [PDFAction] = [.compress, .merge, .metadata, .rotate, .split, .protect, .organize, .unlock]

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .compress: "Compress"
        case .merge:    "Merge"
        case .split:    "Split Pages"
        case .rotate:   "Rotate 90°"
        case .images:   "To Images"
        case .text:     "Extract Text"
        case .protect:  "Protect"
        case .unlock:   "Unlock"
        case .metadata: "Strip Metadata"
        case .organize: "Organize Pages"
        }
    }

    /// Short label drawn inside the ring slice.
    var caption: String {
        switch self {
        case .compress: "COMPRESS"
        case .merge:    "MERGE"
        case .split:    "SPLIT"
        case .rotate:   "ROTATE"
        case .images:   "TO IMAGES"
        case .text:     "TEXT"
        case .protect:  "PROTECT"
        case .unlock:   "UNLOCK"
        case .metadata: "METADATA"
        case .organize: "ORGANIZE"
        }
    }

    var symbol: String {
        switch self {
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .merge:    "square.stack.3d.down.right.fill"
        case .split:    "scissors"
        case .rotate:   "rotate.right.fill"
        case .images:   "photo.on.rectangle.angled"
        case .text:     "text.viewfinder"
        case .protect:  "lock.fill"
        case .unlock:   "lock.open.fill"
        case .metadata: "tag.slash"
        case .organize: "square.grid.2x2"
        }
    }

    var tint: Color {
        switch self {
        case .compress: .orange
        case .merge:    .pink
        case .split:    .purple
        case .rotate:   .blue
        case .images:   .teal
        case .text:     .green
        case .protect:  .red
        case .unlock:   .yellow
        case .metadata: .pink
        case .organize: .indigo
        }
    }

    var minimumFiles: Int { self == .merge ? 2 : 1 }

    func isEnabled(fileCount: Int) -> Bool { fileCount >= minimumFiles }

    var disabledHint: String { "Select 2+ PDFs" }
}
