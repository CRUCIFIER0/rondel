import AppKit
import SwiftUI

final class ToastModel: ObservableObject {
    @Published var text = ""
    @Published var detail = ""
    @Published var symbol: String? = nil
    @Published var tint: Color = .accentColor
    @Published var working = false
    @Published var progress: Double? = nil     // nil → indeterminate spinner
    @Published var cancellable = false
    @Published var hovering = false
    @Published var visible = false
}

struct ToastView: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        HStack(spacing: 11) {
            leading
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.text)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if !model.detail.isEmpty {
                    Text(model.detail)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .glassEffect(.regular.interactive(), in: .capsule)
        .scaleEffect(model.visible ? 1 : 0.7)
        .opacity(model.visible ? 1 : 0)
        .animation(.spring(response: 0.35, dampingFraction: 0.72), value: model.visible)
        .animation(.easeInOut(duration: 0.2), value: model.text)
        .animation(.easeInOut(duration: 0.2), value: model.hovering)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var leading: some View {
        if model.working {
            ZStack {
                if let p = model.progress {
                    Circle().stroke(.secondary.opacity(0.25), lineWidth: 2.6)
                    Circle()
                        .trim(from: 0, to: p)
                        .stroke(model.tint, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: p)
                } else {
                    ProgressView().controlSize(.small)
                }
                if model.cancellable && (model.hovering || model.progress != nil) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(model.hovering ? AnyShapeStyle(model.tint) : AnyShapeStyle(.secondary))
                }
            }
        } else if let symbol = model.symbol {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(model.tint)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

/// Small liquid-glass HUD shown where the ring was.
/// While working: progress ring + percentage, click to cancel. When done: click to reveal outputs,
/// or to open History when some files failed.
final class Toast {
    static let shared = Toast()

    private let model = ToastModel()
    private var panel: OrbitPanel?
    private var hideWork: DispatchWorkItem?
    private var reveal: [URL] = []
    private var historyID: UUID?
    private weak var job: Job?
    private let size = CGSize(width: 480, height: 86)

    func showWorking(_ text: String, at cgPoint: CGPoint, job: Job? = nil) {
        present(at: cgPoint)
        self.job = job
        model.working = true
        model.symbol = nil
        model.text = text
        model.detail = job == nil ? "" : "Click to cancel"
        model.progress = nil
        model.cancellable = job != nil
        reveal = []
        historyID = nil
        hideWork?.cancel()
        job?.onProgress = { [weak self] p in self?.update(progress: p) }
    }

    private func update(progress p: Double) {
        guard model.working else { return }
        if p > 0.001 && p < 0.999 {
            model.progress = p
            let pct = Int(p * 100)
            if let job, job.files.count > 1 {
                model.detail = "\(pct)% · \(job.files.count) files · click to cancel"
            } else {
                model.detail = "\(pct)% · click to cancel"
            }
        }
    }

    func finish(_ result: WorkResult, tint: Color, historyID: UUID? = nil, failures: Int = 0) {
        job = nil
        model.working = false
        model.cancellable = false
        model.progress = nil
        model.symbol = result.isError ? (result.message.hasPrefix("Cancelled") ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                                      : (failures > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
        model.tint = result.isError || failures > 0 ? .orange : tint
        model.text = result.message
        model.detail = failures > 0 ? "Click for details" : (result.outputs.isEmpty ? "" : "Click to show in Finder")
        reveal = result.outputs
        self.historyID = failures > 0 ? historyID : nil
        scheduleHide(after: result.isError || failures > 0 ? 4.5 : 3.0)
    }

    func flash(_ text: String, symbol: String, tint: Color, at cgPoint: CGPoint, detail: String = "") {
        present(at: cgPoint)
        job = nil
        model.working = false
        model.cancellable = false
        model.symbol = symbol
        model.tint = tint
        model.text = text
        model.detail = detail
        reveal = []
        historyID = nil
        scheduleHide(after: 3.5)
    }

    private func clicked() {
        if model.working {
            guard let job, model.cancellable else { return }
            job.cancel()
            model.cancellable = false
            model.text = "Cancelling…"
            model.detail = ""
            return
        }
        if let historyID { HistoryWindow.show(selecting: historyID) }
        else if !reveal.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(reveal) }
        hide()
    }

    private func present(at cgPoint: CGPoint) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let p = RadialMenuController.appKitPoint(fromCG: cgPoint)
        var origin = CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2)
        if let vf = (NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, vf.minX), vf.maxX - size.width)
            origin.y = min(max(origin.y, vf.minY), vf.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        if !model.visible { DispatchQueue.main.async { self.model.visible = true } }
    }

    private func makePanel() -> OrbitPanel {
        let panel = OrbitPanel(size: size)
        panel.level = .statusBar
        let catcher = InputCatcherView(frame: CGRect(origin: .zero, size: size))
        let host = NSHostingView(rootView: ToastView(model: model))
        host.sizingOptions = []
        host.frame = catcher.bounds
        host.autoresizingMask = [.width, .height]
        catcher.addSubview(host)
        catcher.onMouseDown = { [weak self] in self?.clicked() }
        catcher.onHover = { [weak self] inside in self?.model.hovering = inside }
        panel.contentView = catcher
        return panel
    }

    private func scheduleHide(after seconds: Double) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func hide() {
        hideWork?.cancel()
        model.visible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.model.visible else { return }
            self.panel?.orderOut(nil)
        }
    }
}
