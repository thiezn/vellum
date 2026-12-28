#if DEBUG && os(macOS)
import AppKit
import Geometry
import Interaction
import SceneCore
import SwiftUI

/// Acts out short scenes for the App Store preview: `-demo perspective`, see `Tools/app-preview`. Every change goes through the same
/// code as a hand on the trackpad, and a soft disc shows where that hand would be. Not part of the app that is shipped.
@Observable @MainActor final class Demo {
    static let shared = Demo()
    let name = UserDefaults.standard.string(forKey: "demo")
    /// How many times slower than in the finished film.
    let pace = max(UserDefaults.standard.double(forKey: "demoPace"), 1)
    var pointer: CGPoint?
    var isDown = false
    /// Places on the screen that the scenes point at, in the window.
    @ObservationIgnored var places: [String: CGRect] = [:]
    @ObservationIgnored private let launched = Date.now

    func plays(_ n: String) -> Bool { name == n }

    /// Everything is loaded before the scene begins at a fixed moment. The recorder finds that moment in the log.
    func begin() async {
        let wait = max(UserDefaults.standard.double(forKey: "demoAfter"), 1) - Date.now.timeIntervalSince(launched)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) } else { FileHandle.standardError.write(Data("demo late \(-wait)\n".utf8)) }
        FileHandle.standardError.write(Data("demo begins \(Date.now.timeIntervalSince1970)\n".utf8))
    }
    func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds * pace)) }

    /// Runs from 0 to 1 with a soft beginning and end.
    func glide(_ seconds: Double, _ step: (Double) -> Void) async {
        let start = ContinuousClock.now
        while !Task.isCancelled {
            let t = min((ContinuousClock.now - start) / .seconds(seconds * pace), 1)
            step(t * t * t * (t * (6 * t - 15) + 10))
            if t >= 1 { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
    func point(at p: CGPoint, in seconds: Double) async {
        let from = pointer ?? CGPoint(x: p.x + 90, y: p.y + 120)
        await glide(seconds) { t in pointer = CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t) }
    }
    func press(_ change: () -> Void) async {
        isDown = true
        await rest(0.13)
        change()
        await rest(0.12)
        isDown = false
    }

    fileprivate func setStage(_ w: NSWindow) {
        NSApp.appearance = NSAppearance(named: .aqua)
        w.setFrame(NSRect(x: 160, y: 160, width: 1280, height: 720), display: true)
        // On the Space that is in front now, also beside an app that fills the screen.
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }
}

private struct Stage: ViewModifier {
    private let demo = Demo.shared

    func body(content: Content) -> some View {
        content
            .overlay {
                if let p = demo.pointer {
                    Circle().fill(Theme.sanguine.opacity(demo.isDown ? 0.5 : 0.28)).stroke(.white.opacity(0.95), lineWidth: 2)
                        .frame(width: 30, height: 30).scaleEffect(demo.isDown ? 0.78 : 1).shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .animation(.snappy(duration: 0.16), value: demo.isDown)
                        .position(p).ignoresSafeArea().allowsHitTesting(false)
                }
            }
            .task {
                guard demo.name != nil else { return }
                while NSApp.windows.first(where: \.isVisible) == nil { await demo.rest(0.05) }
                if let w = NSApp.windows.first(where: \.isVisible) { demo.setStage(w) }
                if demo.plays("studio") { await demo.begin() }
            }
    }
}

extension View {
    func demoStage() -> some View { modifier(Stage()) }
    /// Remembers where something is, for a scene to point at.
    func demoPlace(_ name: String) -> some View { onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Demo.shared.places[name] = $0 } }
}
#else
import SwiftUI
extension View {
    func demoStage() -> some View { self }
    func demoPlace(_ name: String) -> some View { self }
}
#endif
