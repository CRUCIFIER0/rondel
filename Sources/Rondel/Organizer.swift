import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

/// One page in the organizer, pointing back at its source document.
struct OrganizerPage: Identifiable, Equatable {
    let id = UUID()
    let doc: PDFDocument
    let index: Int
    let sourceName: String
    var extraRotation = 0          // added on top of the page's own rotation
    var thumbnail: NSImage?

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.extraRotation == b.extraRotation && (a.thumbnail == nil) == (b.thumbnail == nil)
    }
}

final class OrganizerModel: ObservableObject {
    @Published var pages: [OrganizerPage] = []
    @Published var selection: Set<UUID> = []
    @Published var dragging: UUID?
    let sources: [URL]

    init(sources: [URL]) throws {
        self.sources = sources
        for url in sources {
            guard let doc = PDFDocument(url: url) else { throw WorkError("Couldn't open “\(url.lastPathComponent)”") }
            if doc.isLocked { throw WorkError("“\(url.lastPathComponent)” is locked — Unlock it first") }
            let name = url.deletingPathExtension().lastPathComponent
            pages += (0..<doc.pageCount).map { OrganizerPage(doc: doc, index: $0, sourceName: name) }
        }
        loadThumbnails()
    }

    private func loadThumbnails() {
        let snapshot = pages
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for page in snapshot {
                let thumb = page.doc.page(at: page.index)?.thumbnail(of: NSSize(width: 280, height: 360), for: .cropBox)
                DispatchQueue.main.async {
                    guard let self, let i = self.pages.firstIndex(where: { $0.id == page.id }) else { return }
                    self.pages[i].thumbnail = thumb
                }
            }
        }
    }

    var hasSelection: Bool { !selection.isEmpty }

    func rotateSelected(by degrees: Int) {
        for i in pages.indices where selection.contains(pages[i].id) {
            pages[i].extraRotation = (pages[i].extraRotation + degrees + 360) % 360
        }
    }

    func deleteSelected() {
        pages.removeAll { selection.contains($0.id) }
        selection = []
    }

    func duplicateSelected() {
        var result: [OrganizerPage] = []
        for page in pages {
            result.append(page)
            if selection.contains(page.id) {
                var copy = OrganizerPage(doc: page.doc, index: page.index, sourceName: page.sourceName)
                copy.extraRotation = page.extraRotation
                copy.thumbnail = page.thumbnail
                result.append(copy)
            }
        }
        pages = result
    }

    func reverse() { pages.reverse() }

    func move(_ id: UUID, before target: UUID) {
        guard id != target, let from = pages.firstIndex(where: { $0.id == id }),
              let to = pages.firstIndex(where: { $0.id == target }) else { return }
        let page = pages.remove(at: from)
        pages.insert(page, at: to)
    }

    func click(_ id: UUID, extend: Bool) {
        if extend {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = [id]
        }
    }

    /// Writes the pages in their current order and rotation to a new PDF next to the first source.
    func save() throws -> URL {
        guard !pages.isEmpty else { throw WorkError("There are no pages left to save") }
        let out = PDFDocument()
        for p in pages {
            guard let page = p.doc.page(at: p.index)?.copy() as? PDFPage else { continue }
            page.rotation = (page.rotation + p.extraRotation) % 360
            out.insert(page, at: out.pageCount)
        }
        let first = sources[0]
        let name = sources.count == 1 ? "\(first.deletingPathExtension().lastPathComponent) (organized).pdf" : "Organized.pdf"
        let url = FileOps.unique(OutputSettings.directory(for: first).appendingPathComponent(name))
        guard out.write(to: url) else { throw WorkError("Couldn't save the PDF") }
        return url
    }
}

// MARK: - View

struct OrganizerView: View {
    @ObservedObject var model: OrganizerModel
    var onSave: () -> Void
    var onCancel: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 18)]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ScrollView {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(Array(model.pages.enumerated()), id: \.element.id) { number, page in
                        tile(page, number: number + 1)
                    }
                }
                .padding(22)
                .animation(.spring(duration: 0.3, bounce: 0.15), value: model.pages)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .contentShape(Rectangle())
            .onTapGesture { model.selection = [] }
            Divider()
            footer
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Group {
                Button { model.rotateSelected(by: -90) } label: { Label("Rotate Left", systemImage: "rotate.left") }
                Button { model.rotateSelected(by: 90) } label: { Label("Rotate Right", systemImage: "rotate.right") }
                Button { model.duplicateSelected() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { model.deleteSelected() } label: { Label("Delete", systemImage: "trash") }
                    .keyboardShortcut(.delete, modifiers: [])
            }
            .disabled(!model.hasSelection)
            Divider().frame(height: 18)
            Button { model.reverse() } label: { Label("Reverse Order", systemImage: "arrow.up.arrow.down") }
            Spacer()
            Text(model.hasSelection ? "\(model.selection.count) selected" : "Drag pages to reorder · ⌘-click to select several")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.glass)
        .labelStyle(.iconOnly)
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack {
            Text("\(model.pages.count) page\(model.pages.count == 1 ? "" : "s")")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
            Button("Save as New PDF", action: onSave)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .tint(OrbitCommand.accent)
                .disabled(model.pages.isEmpty)
        }
        .controlSize(.large)
        .padding(14)
    }

    private func tile(_ page: OrganizerPage, number: Int) -> some View {
        let selected = model.selection.contains(page.id)
        return VStack(spacing: 8) {
            ZStack {
                if let thumb = page.thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .background(.white)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .rotationEffect(.degrees(Double(page.extraRotation)))
                        .animation(.spring(duration: 0.3), value: page.extraRotation)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 140, height: 170)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12)
                .fill(selected ? OrbitCommand.accent.opacity(0.16) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? OrbitCommand.accent : .clear, lineWidth: 2.5))
            .opacity(model.dragging == page.id ? 0.35 : 1)

            Text(model.sources.count > 1 ? "\(number) · \(page.sourceName)" : "\(number)")
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(selected ? OrbitCommand.accent : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.click(page.id, extend: NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift))
        }
        .onDrag {
            model.dragging = page.id
            return NSItemProvider(object: page.id.uuidString as NSString)
        }
        .onDrop(of: [.text], delegate: PageDropDelegate(target: page.id, model: model))
    }
}

/// Live reordering: pages slide out of the way as a dragged page passes over them.
struct PageDropDelegate: DropDelegate {
    let target: UUID
    let model: OrganizerModel

    func dropEntered(info: DropInfo) {
        guard let dragging = model.dragging else { return }
        withAnimation(.spring(duration: 0.3, bounce: 0.15)) { model.move(dragging, before: target) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { model.dragging = nil; return true }
}

// MARK: - Window

final class OrganizerWindow: NSObject, NSWindowDelegate {
    private static var open: [OrganizerWindow] = []   // keep windows alive while shown
    private var window: NSWindow?

    static func show(_ urls: [URL]) throws {
        let model = try OrganizerModel(sources: urls)
        let controller = OrganizerWindow()
        let title = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) PDFs"

        let view = OrganizerView(model: model, onSave: { [weak controller] in
            do {
                let url = try model.save()
                NSSound(named: "Pop")?.play()
                NSWorkspace.shared.activateFileViewerSelecting([url])
                controller?.close()
            } catch {
                let alert = NSAlert()
                alert.messageText = error.localizedDescription
                alert.runModal()
            }
        }, onCancel: { [weak controller] in controller?.close() })

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Organize — \(title)"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = controller
        controller.window = window
        open.append(controller)

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}
