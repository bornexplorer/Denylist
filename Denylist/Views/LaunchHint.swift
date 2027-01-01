import AppKit
import Observation
import SwiftUI

/// Rounded bubble with a small arrow on top. `arrowOffset` moves the arrow sideways from the
/// center (only needed when the bubble had to be nudged to stay on screen).
private struct BubbleShape: Shape {
    static let arrowHeight: CGFloat = 7
    static let arrowWidth: CGFloat = 16
    var cornerRadius: CGFloat = 11
    var arrowOffset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY + Self.arrowHeight,
                          width: rect.width, height: rect.height - Self.arrowHeight)
        var path = Path(roundedRect: body, cornerRadius: cornerRadius, style: .continuous)
        // Keep the arrow clear of the rounded corners.
        let limit = body.width / 2 - cornerRadius - Self.arrowWidth / 2
        let centerX = rect.midX + min(max(arrowOffset, -limit), limit)
        path.addLines([
            CGPoint(x: centerX - Self.arrowWidth / 2, y: body.minY),
            CGPoint(x: centerX, y: rect.minY),
            CGPoint(x: centerX + Self.arrowWidth / 2, y: body.minY),
        ])
        return path
    }
}

/// Drives the bubble's animation: `isShown` pops it in and out.
@MainActor
@Observable
final class LaunchHintModel {
    var isShown = false
}

private struct LaunchHintView: View {
    let arrowOffset: CGFloat
    /// Total width of the bubble, so the pop animation can grow out of the arrow tip.
    let width: CGFloat
    let model: LaunchHintModel

    /// The arrow tip, as a unit point inside the bubble: the bubble grows out of here.
    private var anchor: UnitPoint {
        UnitPoint(x: 0.5 + (width > 0 ? arrowOffset / width : 0), y: 0)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.tint)
            Text("Denylist is running")
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.top, 9 + BubbleShape.arrowHeight)
        .padding(.bottom, 9)
        .background(.regularMaterial, in: BubbleShape(arrowOffset: arrowOffset))
        .overlay(BubbleShape(arrowOffset: arrowOffset).stroke(.separator, lineWidth: 0.5))
        .fixedSize()
        // The whole bubble springs out of the icon with a little overshoot, and tucks back in on exit.
        .scaleEffect(model.isShown ? 1 : 0.4, anchor: anchor)
        .offset(y: model.isShown ? 0 : -8)
        .opacity(model.isShown ? 1 : 0)
        .animation(model.isShown ? .spring(response: 0.5, dampingFraction: 0.55) : .easeIn(duration: 0.22),
                   value: model.isShown)
    }
}

#Preview("Centered arrow") {
    LaunchHintView(arrowOffset: 0, width: 170, model: { let m = LaunchHintModel(); m.isShown = true; return m }())
        .padding(30)
}

#Preview("Nudged near the screen edge") {
    LaunchHintView(arrowOffset: 40, width: 170, model: { let m = LaunchHintModel(); m.isShown = true; return m }())
        .padding(30)
}

/// A small non-interactive bubble placed under a status item button, with its arrow at the top center.
/// It is a plain borderless panel, so it never takes focus and doesn't get repositioned or have its
/// arrow moved by the system the way a popover does near the screen edge.
@MainActor
final class LaunchHint {
    private let panel: NSPanel
    private let model: LaunchHintModel
    private var isDismissed = false

    init?(below button: NSStatusBarButton) {
        guard let window = button.window else { return nil }
        let buttonRect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let model = LaunchHintModel()

        // Size the bubble first, centered under the icon.
        let size = NSHostingView(rootView: LaunchHintView(arrowOffset: 0, width: 0, model: model)).fittingSize
        var originX = buttonRect.midX - size.width / 2

        // If centering would push it off the screen, nudge the bubble but keep the arrow on the icon.
        if let screen = window.screen {
            let bounds = screen.visibleFrame
            originX = min(max(originX, bounds.minX + 6), bounds.maxX - size.width - 6)
        }
        let arrowOffset = buttonRect.midX - (originX + size.width / 2)

        let hosting = NSHostingView(rootView: LaunchHintView(arrowOffset: arrowOffset, width: size.width, model: model))
        hosting.frame = NSRect(origin: .zero, size: size)

        let panel = NSPanel(contentRect: NSRect(x: originX, y: buttonRect.minY - size.height - 2,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the bubble animates its own size; a window shadow would not follow it
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]

        self.panel = panel
        self.model = model
    }

    /// Pops the bubble out of the icon.
    func show() {
        panel.orderFrontRegardless()
        Task { @MainActor [model] in
            // Let the hidden first frame render so the change below animates instead of appearing.
            try? await Task.sleep(for: .milliseconds(60))
            model.isShown = true
        }
    }

    /// Tucks the bubble back toward the icon, then removes the window.
    func dismiss() {
        guard !isDismissed else { return }
        isDismissed = true
        model.isShown = false
        Task { @MainActor [panel] in
            try? await Task.sleep(for: .milliseconds(350))
            panel.orderOut(nil)
        }
    }
}
