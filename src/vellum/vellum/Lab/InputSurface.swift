import Interaction
import SwiftUI

/// Catches one-finger drags, two-finger pans, pinches and taps, and their pointer and trackpad equivalents.
struct InputSurface {
    var onEvent: (CanvasEvent) -> Void
}

#if os(macOS)
extension InputSurface: NSViewRepresentable {
    final class Surface: NSView {
        var onEvent: (CanvasEvent) -> Void = { _ in }
        private var last = CGPoint.zero
        private var isDragging = false
        private var isPanning = false
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func place(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(self)
            last = place(e)
            isDragging = false
            isPanning = e.modifierFlags.contains(.option)
            if isPanning { onEvent(.panBegan) }
        }
        override func mouseDragged(with e: NSEvent) {
            let p = place(e), d = CGSize(width: p.x - last.x, height: p.y - last.y)
            if isPanning { onEvent(.panned(d)); last = p; return }
            if !isDragging {
                guard hypot(d.width, d.height) > 3 else { return }
                isDragging = true
                onEvent(.dragBegan(last))
            }
            onEvent(.dragMoved(p, d))
            last = p
        }
        override func mouseUp(with e: NSEvent) {
            onEvent(isPanning ? .panEnded : isDragging ? .dragEnded : .tap(place(e)))
            isDragging = false
            isPanning = false
        }
        override func rightMouseDown(with e: NSEvent) { last = place(e); onEvent(.panBegan) }
        override func rightMouseDragged(with e: NSEvent) {
            let p = place(e)
            onEvent(.panned(CGSize(width: p.x - last.x, height: p.y - last.y)))
            last = p
        }
        override func rightMouseUp(with e: NSEvent) { onEvent(.panEnded) }
        override func scrollWheel(with e: NSEvent) {
            if e.hasPreciseScrollingDeltas {
                onEvent(.panned(CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY)))
            } else {
                onEvent(.pinched(exp(e.scrollingDeltaY * 0.04)))
            }
        }
        override func magnify(with e: NSEvent) {
            if e.phase == .began { onEvent(.pinchBegan) }
            onEvent(.pinched(max(0.5, 1 + e.magnification)))
            if e.phase == .ended || e.phase == .cancelled { onEvent(.pinchEnded) }
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ v: Surface, context: Context) { v.onEvent = onEvent }
}
#else
extension InputSurface: UIViewRepresentable {
    final class Surface: UIView, UIGestureRecognizerDelegate {
        var onEvent: (CanvasEvent) -> Void = { _ in }

        init() {
            super.init(frame: .zero)
            isMultipleTouchEnabled = true
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            drag.maximumNumberOfTouches = 1
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.allowedScrollTypesMask = .all
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            pan.delegate = self
            pinch.delegate = self
            for g in [drag, pan, pinch, tap] { addGestureRecognizer(g) }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            !(a is UITapGestureRecognizer) && !(b is UITapGestureRecognizer)
        }
        @objc private func dragged(_ g: UIPanGestureRecognizer) {
            let p = g.location(in: self), t = g.translation(in: self)
            switch g.state {
            case .began: onEvent(.dragBegan(CGPoint(x: p.x - t.x, y: p.y - t.y)))
            case .changed: onEvent(.dragMoved(p, CGSize(width: t.x, height: t.y)))
            case .ended, .cancelled, .failed: onEvent(.dragEnded)
            default: break
            }
            g.setTranslation(.zero, in: self)
        }
        @objc private func panned(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: self)
            switch g.state {
            case .began: onEvent(.panBegan)
            case .changed: onEvent(.panned(CGSize(width: t.x, height: t.y)))
            case .ended, .cancelled, .failed: onEvent(.panEnded)
            default: break
            }
            g.setTranslation(.zero, in: self)
        }
        @objc private func pinched(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began: onEvent(.pinchBegan)
            case .changed: onEvent(.pinched(g.scale))
            case .ended, .cancelled, .failed: onEvent(.pinchEnded)
            default: break
            }
            g.scale = 1
        }
        @objc private func tapped(_ g: UITapGestureRecognizer) { onEvent(.tap(g.location(in: self))) }
    }
    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ v: Surface, context: Context) { v.onEvent = onEvent }
}
#endif
