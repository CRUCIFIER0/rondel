import AppKit
import SwiftUI

final class ToastModel: ObservableObject {
    @Published var text = ""
    @Published var symbol: String? = nil
    @Published var tint: Color = .accentColor
    @Published var working = false
    @Published var visible = false
}

struct ToastView: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        HStack(spacing: 10) {
            if model.working {
                ProgressView().controlSize(.small)
            } else if let symbol = model.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(model.tint)
                    .transition(.scale.combined(with: .opacity))
            }
            Text(model.text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .scaleEffect(model.visible ? 1 : 0.7)
        .opacity(model.visible ? 1 : 0)
        .animation(.spring(response: 0.35, dampingFraction: 0.72), value: model.visible)
        .animation(.easeInOut(duration: 0.2), value: model.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small liquid-glass HUD shown where the menu was. Click it to reveal the output in Finder.
final class Toast {
    static let shared = Toast()

    private let model = ToastModel()
    private var panel: OrbitPanel?
    private var hideWork: DispatchWorkItem?
    private var reveal: [URL] = []
    private let size = CGSize(width: 460, height: 80)

    func showWorking(_ text: String, at cgPoint: CGPoint) {
        present(at: cgPoint)
        model.working = true
        model.symbol = nil
        model.text = text
        reveal = []
        hideWork?.cancel()
    }

    func finish(_ result: WorkResult, tint: Color) {
        model.working = false
        model.symbol = result.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        model.tint = result.isError ? .orange : tint
        model.text = result.message
        reveal = result.outputs
        scheduleHide(after: result.isError ? 3.5 : 3.0)
    }

    func flash(_ text: String, symbol: String, tint: Color, at cgPoint: CGPoint) {
        present(at: cgPoint)
        model.working = false
        model.symbol = symbol
        model.tint = tint
        model.text = text
        reveal = []
        scheduleHide(after: 3.5)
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
        catcher.onMouseDown = { [weak self] in
            guard let self else { return }
            if !self.reveal.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(self.reveal) }
            self.hide()
        }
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
