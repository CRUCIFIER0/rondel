import AppKit
import SwiftUI

// MARK: - Model

final class RadialMenuModel: ObservableObject {
    let menu: OrbitMenu
    @Published var hovered: Int?
    @Published var expanded = false

    init(menu: OrbitMenu) { self.menu = menu }

    var items: [OrbitItem] { menu.items }

    var hubTitle: String {
        if let hovered {
            let item = items[hovered]
            return item.enabled ? item.title : item.disabledHint
        }
        return menu.hubTitle
    }
}

enum RadialGeometry {
    static let panelSize: CGFloat = 360
    static let innerRadius: CGFloat = 66
    static let outerRadius: CGFloat = 150
    static let hotGrowth: CGFloat = 8         // hovered slice pushes outward
    static let gap: CGFloat = 5               // straight gap between neighbouring slices
    static let corner: CGFloat = 14           // rounded slice corners
    static let hubRadius: CGFloat = 56
    /// Pointer distances (from centre) that count as hovering the ring.
    static let hoverInner: CGFloat = 50
    static let hoverOuter: CGFloat = 190

    /// Centre angle of slice `index`, starting at 12 o'clock and going clockwise (SwiftUI y-down space).
    static func angle(for index: Int, count: Int) -> Double {
        -Double.pi / 2 + Double(index) * 2 * .pi / Double(count)
    }
}

// MARK: - Slice shape

/// A rounded annular sector ("donut slice") with parallel-sided gaps, drawn in the full panel's coordinates.
struct SliceShape: Shape {
    var centerAngle: Double
    var span: Double
    var inner: CGFloat
    var outer: CGFloat
    var gap: CGFloat = RadialGeometry.gap
    var corner: CGFloat = RadialGeometry.corner

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(inner, outer) }
        set { inner = newValue.first; outer = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        // Shrink by the corner radius, then grow back with a round-joined stroke → evenly rounded corners.
        let r = min(corner, max(0, (outer - inner) / 2 - 0.5))
        let ri = inner + r, ro = outer - r
        guard ro > ri + 0.5 else { return Path() }
        let d = gap / 2 + r // distance of each straight side from the dividing radial line

        func cornerPoint(_ radius: CGFloat, edgeAngle: Double, sign: Double) -> (CGPoint, Double) {
            let dd = min(d, radius * 0.95)
            let t = sqrt(max(0, radius * radius - dd * dd))
            let u = CGPoint(x: cos(edgeAngle), y: sin(edgeAngle))
            let n = CGPoint(x: -u.y * sign, y: u.x * sign) // perpendicular, pointing into the slice
            let p = CGPoint(x: c.x + u.x * t + n.x * dd, y: c.y + u.y * t + n.y * dd)
            return (p, atan2(p.y - c.y, p.x - c.x))
        }

        let a0 = centerAngle - span / 2, a1 = centerAngle + span / 2
        let (is0, ai0) = cornerPoint(ri, edgeAngle: a0, sign: 1)
        let (os0, ao0) = cornerPoint(ro, edgeAngle: a0, sign: 1)
        let (_, ao1) = cornerPoint(ro, edgeAngle: a1, sign: -1)
        let (ie1, ai1) = cornerPoint(ri, edgeAngle: a1, sign: -1)

        var core = Path()
        core.move(to: is0)
        core.addLine(to: os0)
        core.addArc(center: c, radius: ro, startAngle: .radians(ao0), endAngle: .radians(ao1), clockwise: false)
        core.addLine(to: ie1)
        core.addArc(center: c, radius: ri, startAngle: .radians(ai1), endAngle: .radians(ai0), clockwise: true)
        core.closeSubpath()

        guard r > 0 else { return core }
        let rim = core.strokedPath(StrokeStyle(lineWidth: r * 2, lineCap: .round, lineJoin: .round))
        return core.union(rim)
    }
}

// MARK: - View

struct RadialMenuView: View {
    @ObservedObject var model: RadialMenuModel
    @Namespace private var glass

    private let size = RadialGeometry.panelSize
    private let hoverAnimation = Animation.smooth(duration: 0.18)

    /// Open: a gentle overshooting spring. Close is driven by the controller (quick ease-in).
    static let openAnimation = Animation.spring(duration: 0.46, bounce: 0.22)
    static let closeAnimation = Animation.smooth(duration: 0.17)

    var body: some View {
        // The slice shapes stay fixed; the whole ring scales, twists, fades and un-blurs as one layer.
        // Morphing eight glass paths frame-by-frame is what made the old animation stutter.
        GlassEffectContainer(spacing: 2) {
            ZStack {
                ForEach(model.items) { slice($0) }
                hub
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .scaleEffect(model.expanded ? 1 : 0.72)
        .rotationEffect(.degrees(model.expanded ? 0 : -12))
        .blur(radius: model.expanded ? 0 : 7)
        .opacity(model.expanded ? 1 : 0)
        .ignoresSafeArea()
        .onAppear {
            // Runs after the first (collapsed) frame is on screen, so the bloom always plays from the start.
            withAnimation(Self.openAnimation) { model.expanded = true }
        }
    }

    private func slice(_ item: OrbitItem) -> some View {
        let n = model.items.count
        let angle = RadialGeometry.angle(for: item.id, count: n)
        let span = 2 * Double.pi / Double(n)
        let hot = model.hovered == item.id && item.enabled
        let shape = SliceShape(centerAngle: angle, span: span, inner: RadialGeometry.innerRadius,
                               outer: RadialGeometry.outerRadius + (hot ? RadialGeometry.hotGrowth : 0))
        let mid = (RadialGeometry.innerRadius + RadialGeometry.outerRadius) / 2 + (hot ? RadialGeometry.hotGrowth / 2 : 0)

        return ZStack {
            shape.fill(item.tint.gradient).opacity(hot ? 0.95 : 0)
            label(item, hot: hot)
                .position(x: size / 2 + cos(angle) * mid, y: size / 2 + sin(angle) * mid)
                // Labels fade in with a slight clockwise cascade; on close they all go at once.
                .opacity(model.expanded ? 1 : 0)
                .animation(model.expanded ? .easeOut(duration: 0.24).delay(0.06 + Double(item.id) * 0.018)
                                          : .easeIn(duration: 0.1),
                           value: model.expanded)
        }
        .frame(width: size, height: size)
        .glassEffect(.regular.interactive(), in: shape)
        .glassEffectID(item.id, in: glass)
        .animation(hoverAnimation, value: hot)
    }

    @ViewBuilder
    private func label(_ item: OrbitItem, hot: Bool) -> some View {
        let color: AnyShapeStyle = hot ? AnyShapeStyle(.white) : AnyShapeStyle(item.enabled ? .primary : .tertiary)
        if let symbol = item.symbol {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(item.caption)
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .tracking(0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(width: 70)
        } else {
            Text(item.caption)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
        }
    }

    private var hub: some View {
        let d = RadialGeometry.hubRadius * 2
        return VStack(spacing: 6) {
            Image(systemName: model.menu.hubSymbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(hoveredTint ?? .secondary)
            Text(model.hubTitle)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.background.opacity(0.75), in: Capsule())
                .frame(maxWidth: d - 12)
        }
        .frame(width: d, height: d)
        .glassEffect(.regular, in: .circle)
        .glassEffectID(-1, in: glass)
        .position(x: size / 2, y: size / 2)
        .animation(hoverAnimation, value: model.hovered)
    }

    private var hoveredTint: Color? {
        guard let h = model.hovered, model.items[h].enabled else { return nil }
        return model.items[h].tint
    }
}

// MARK: - Window plumbing

final class OrbitPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    convenience init(size: CGSize) {
        self.init(contentRect: CGRect(origin: .zero, size: size),
                  styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
    }
}

/// Swallows every mouse event in the panel and reports it, so SwiftUI is display-only.
final class InputCatcherView: NSView {
    var onMouseDown: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Void)?
    var onHover: ((Bool) -> Void)? {
        didSet {
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func mouseDown(with event: NSEvent) { onMouseDown?() }
    override func rightMouseDown(with event: NSEvent) { onMouseDown?() }
    override func keyDown(with event: NSEvent) { onKeyDown?(event) }
}

// MARK: - Controller

final class RadialMenuController {
    static let shared = RadialMenuController()

    var onCommand: ((OrbitCommand, [URL], CGPoint) -> Void)?

    private var panel: OrbitPanel?
    private var model: RadialMenuModel?
    private var center: CGPoint = .zero          // AppKit global coords (bottom-left origin)
    private var shownAt = Date.distantPast
    private var hoverTimer: Timer?
    private var globalMonitor: Any?
    private var isClosing = false

    var isVisible: Bool { panel != nil }

    func show(_ menu: OrbitMenu, atCG cgPoint: CGPoint) {
        dismiss(animated: false)
        isClosing = false

        let model = RadialMenuModel(menu: menu)
        let size = RadialGeometry.panelSize
        let panel = OrbitPanel(size: CGSize(width: size, height: size))

        let catcher = InputCatcherView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        let host = NSHostingView(rootView: RadialMenuView(model: model))
        host.sizingOptions = []
        host.frame = catcher.bounds
        host.autoresizingMask = [.width, .height]
        catcher.addSubview(host)
        catcher.onMouseDown = { [weak self] in self?.commit() }
        catcher.onKeyDown = { [weak self] e in self?.handleKey(e) }
        panel.contentView = catcher

        // Position, nudged so the whole ring stays on screen.
        var c = Self.appKitPoint(fromCG: cgPoint)
        let screen = NSScreen.screens.first { $0.frame.contains(c) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let m = RadialGeometry.outerRadius + RadialGeometry.hotGrowth + 8
            c.x = min(max(c.x, vf.minX + m), vf.maxX - m)
            c.y = min(max(c.y, vf.minY + m), vf.maxY - m)
        }
        center = c
        panel.setFrameOrigin(CGPoint(x: c.x - size / 2, y: c.y - size / 2))
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(catcher)

        self.panel = panel
        self.model = model
        shownAt = Date()

        HoverSound.shared.warmUp()

        hoverTimer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.updateHover() }
        RunLoop.main.add(hoverTimer!, forMode: .common)

        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            if event.type == .keyDown { self?.handleKey(event) } else { self?.dismiss(animated: true) }
        }
    }

    /// Right button released after the triggering press: classic "drag to slice and release" pie gesture.
    func triggerReleased() {
        guard isVisible, Date().timeIntervalSince(shownAt) > 0.18, model?.hovered != nil else { return }
        commit()
    }

    func dismiss(animated: Bool) {
        hoverTimer?.invalidate(); hoverTimer = nil
        HoverSound.shared.coolDown()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
        guard let panel, !isClosing else { return }

        if animated, let model {
            isClosing = true
            model.hovered = nil
            // Remove the window only once the close animation has actually finished.
            withAnimation(RadialMenuView.closeAnimation, completionCriteria: .logicallyComplete) {
                model.expanded = false
            } completion: { [weak self] in
                panel.orderOut(nil)
                if self?.panel === panel { self?.panel = nil; self?.model = nil }
                self?.isClosing = false
            }
        } else {
            panel.orderOut(nil)
            self.panel = nil
            self.model = nil
        }
    }

    // MARK: Interaction

    private func updateHover() {
        guard let model, !isClosing else { return }
        let p = NSEvent.mouseLocation
        let dx = p.x - center.x
        let dy = center.y - p.y // flip to y-down to match SwiftUI angles
        let dist = hypot(dx, dy)
        var index: Int?
        if dist >= RadialGeometry.hoverInner && dist <= RadialGeometry.hoverOuter {
            let n = model.items.count
            let step = 2 * Double.pi / Double(n)
            var a = atan2(Double(dy), Double(dx)) + .pi / 2
            if a < 0 { a += 2 * .pi }
            index = Int((a / step).rounded()) % n
        }
        if index != model.hovered {
            model.hovered = index
            if let index {
                let enabled = model.items[index].enabled
                HoverSound.shared.play(enabled: enabled)
                if enabled { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
        }
    }

    private func commit() {
        guard let model else { return }
        guard let h = model.hovered else { dismiss(animated: true); return }
        let item = model.items[h]
        guard item.enabled else { NSSound.beep(); return }
        let files = model.menu.files
        let where_ = Self.cgPoint(fromAppKit: center)
        dismiss(animated: true)
        onCommand?(item.command, files, where_)
    }

    private func handleKey(_ event: NSEvent) {
        guard let model else { return }
        if event.keyCode == 53 { dismiss(animated: true); return }             // Esc
        if event.keyCode == 36 || event.keyCode == 76 { commit(); return }      // Return / Enter
        if let ch = event.charactersIgnoringModifiers, let n = Int(ch), (1...model.items.count).contains(n) {
            model.hovered = n - 1
            commit()
        }
    }

    // MARK: Coordinates

    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    static func appKitPoint(fromCG p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }
    static func cgPoint(fromAppKit p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }
}
