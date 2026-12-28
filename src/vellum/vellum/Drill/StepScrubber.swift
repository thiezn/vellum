import Geometry
import StageEngine
import SwiftUI

/// Plays the steps of a drawing and moves through them. Dots on the track are moments where something is complete: the
/// finger holds on to them, the arrows go from one to the next, and playback rests there.
struct StepScrubber: View {
    let model: DrillModel
    let isNarrow: Bool
    @State private var holds = 0
    @State private var isHolding = false
    @AppStorage("drawSpeed") private var speed = 1.0

    private var stage: Stage? { model.stages.indices.contains(model.index) ? model.stages[model.index] : nil }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if model.mode == .steps, let stage {
                    Text("\(model.index + 1). \(stage.title)").fontWeight(.semibold)
                    if let b = model.beat, b.title != stage.title { Text(b.title).foregroundStyle(Theme.quiet).contentTransition(.opacity) }
                } else { Text(model.stages.isEmpty ? "Working out the steps" : "Play to see it drawn, step by step").foregroundStyle(Theme.quiet) }
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .lineLimit(1)
            .frame(height: 16)
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                Button("Back", systemImage: "chevron.left") { model.move(-1) }
                    .disabled(model.place <= 0.001)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help("To the moment before. With the shift key, to the step before.")
                Button(model.isPlaying ? "Pause" : "Draw", systemImage: model.isPlaying ? "pause.fill" : "play.fill") { if model.isPlaying { model.stop() } else { model.mode = .steps; model.play() } }
                    .keyboardShortcut(.space, modifiers: [])
                track
                Button("On", systemImage: "chevron.right") { model.move(1) }
                    .disabled(!model.stages.isEmpty && model.place >= Double(model.stages.count) - 0.001)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help("To the next moment. With the shift key, to the next step.")
                Menu(speed == 1 ? "1×" : speed < 1 ? "½×" : "2×") {
                    Picker("Pace", selection: $speed) { Text("Half as fast").tag(0.5); Text("Normal").tag(1.0); Text("Twice as fast").tag(2.0) }.pickerStyle(.inline)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().font(.footnote.weight(.semibold)).monospacedDigit()
                .accessibilityLabel("Pace")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
        }
        .background {
            // The same with the shift key, for whole steps.
            Group {
                Button("Step before") { model.show(step: model.fraction > 0.99 || model.index == 0 ? model.index - 1 : model.index - 1) }.keyboardShortcut(.leftArrow, modifiers: .shift)
                Button("Next step") { model.show(step: model.fraction > 0.99 ? model.index + 1 : model.index) }.keyboardShortcut(.rightArrow, modifiers: .shift)
            }
            .opacity(0).accessibilityHidden(true)
        }
        .disabled(model.stages.isEmpty)
        .sensoryFeedback(.alignment, trigger: holds)
        .onChange(of: speed, initial: true) { model.speed = speed }
    }

    private var track: some View {
        GeometryReader { g in
            let n = Double(max(model.stages.count, 1)), w = g.size.width, isOn = model.mode == .steps
            HStack(spacing: 4) {
                ForEach(model.stages.indices, id: \.self) { i in
                    let filled = isOn ? (model.place - Double(i)).clamped(0, 1) : 0
                    GeometryReader { c in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.ink.opacity(0.13))
                            Capsule().fill(Theme.sanguine).frame(width: max(c.size.width * filled, 0))
                            ForEach(Array((model.beats.indices.contains(i) ? model.beats[i] : []).dropLast().enumerated()), id: \.offset) { _, b in
                                Circle().fill(filled >= b.at - 0.004 ? Theme.paper : b.callouts.isEmpty ? Theme.ink.opacity(0.4) : Theme.ink)
                                    .frame(width: b.callouts.isEmpty ? 3 : 5, height: b.callouts.isEmpty ? 3 : 5)
                                    .position(x: c.size.width * b.at, y: c.size.height / 2)
                            }
                        }
                        .clipShape(.capsule)
                    }
                }
            }
            .frame(height: 10)
            .overlay(alignment: .topLeading) {
                // The knob swells while it holds on to a moment.
                if isOn, !model.stages.isEmpty {
                    Circle().fill(Theme.sanguine).stroke(Theme.paper, lineWidth: 2).frame(width: isHolding ? 18 : 14, height: isHolding ? 18 : 14)
                        .position(x: min(model.place / n, 1) * w, y: 5)
                        .animation(.snappy(duration: 0.15), value: isHolding)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let before = model.place, isHeld = model.scrub(to: Double(v.location.x / w) * n, reach: 9 / w * n)
                if isHeld, before != model.place || !isHolding { holds += 1 }
                isHolding = isHeld
            }.onEnded { _ in isHolding = false })
        }
        .frame(height: 30)
        .demoPlace("track")
        .accessibilityElement()
        .accessibilityLabel("Steps")
        .accessibilityValue("\(model.index + 1) of \(model.stages.count), \(stage?.title ?? "")\(model.beat.map { ", \($0.title)" } ?? "")")
        .accessibilityAdjustableAction { model.move($0 == .increment ? 1 : -1) }
    }
}
