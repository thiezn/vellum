import Foundation
import Geometry
import SceneCore
import simd

/// A moment inside a step where something is complete: a line with a name, one form, one kind of line. Playback rests
/// here, and the scrubber holds on to it.
public struct Beat: Hashable, Sendable {
    /// How much of the step is drawn, 0 to 1.
    public var at: Double
    public var title: String
    /// Names that appear now, as indices into the step's callouts.
    public var callouts: [Int]
    public init(at: Double, title: String, callouts: [Int]) {
        self.at = at
        self.title = title
        self.callouts = callouts
    }
}

extension StrokeRole {
    /// What a run of these lines is called while it is drawn.
    var phase: String {
        switch self {
        case .horizon: "Horizon"
        case .convergence: "Lines that converge"
        case .envelope: "Envelope"
        case .axis: "Axes"
        case .primitive, .hidden: "Main lines"
        case .crossContour: "Slices"
        case .contour, .crease, .intersection: "Outline"
        case .shadowEdge: "Edge of the shadow"
        case .hatch: "Tone"
        case .measure: "Measuring lines"
        }
    }
}

extension Stage {
    /// The moments of this step in order. The last one is always its end. `names` gives forms their names.
    public func beats(_ names: [Int: String] = [:], most: Int = 7) -> [Beat] {
        let lengths = strokes.map(\.length), total = lengths.reduce(0, +)
        guard total > 1e-9 else { return [Beat(at: 1, title: title, callouts: Array(callouts.indices))] }
        var ends: [Double] = [], sum = 0.0
        for l in lengths { sum += l; ends.append(sum / total) }

        var found: [Beat] = []
        // A name belongs to the line it points at, and appears when that line is drawn.
        for (k, c) in callouts.enumerated() {
            var best = (gap: 0.06, at: 1.0)
            for (i, s) in strokes.enumerated() where lengths[i] > 0 {
                let gap = zip(s.points, s.points.dropFirst()).lazy.map { a, b in
                    let d = b.position - a.position, t = (dot(c.anchor - a.position, d) / max(length_squared(d), 1e-12)).clamped(0, 1)
                    return distance(a.position + d * t, c.anchor)
                }.min() ?? .infinity
                if gap < best.gap - 1e-3 { best = (gap, ends[i]) }
            }
            found.append(Beat(at: best.at, title: c.text, callouts: [k]))
        }
        // The end of every run of lines of one kind on one form.
        let isSingle = Set(strokes.compactMap(\.formID)).count < 2, isPlain = Set(strokes.map(\.role.phase)).count == 1
        func run(_ s: Stroke) -> String {
            guard !isSingle, let name = s.formID.flatMap({ names[$0] }) else { return isPlain ? title : s.role.phase }
            return isPlain ? name : "\(name): \(s.role.phase.lowercased())"
        }
        for i in strokes.indices.dropLast() where strokes[i].formID != strokes[i + 1].formID || strokes[i].role.phase != strokes[i + 1].role.phase {
            found.append(Beat(at: ends[i], title: run(strokes[i]), callouts: []))
        }
        found.sort { $0.at < $1.at }

        // Moments that are close together become one. Those with names lead.
        func joined(_ a: Beat, _ b: Beat) -> Beat {
            let title = a.callouts.isEmpty ? b.title : b.callouts.isEmpty || a.callouts.count > 2 ? a.title : "\(a.title), \(b.title)"
            return Beat(at: b.at, title: title, callouts: a.callouts + b.callouts)
        }
        var out: [Beat] = []
        for b in found {
            if let a = out.last, b.at - a.at < 0.05 { out[out.count - 1] = joined(a, b) } else { out.append(b) }
        }
        if let last = out.last, last.at > 0.95 { out[out.count - 1].at = 1 } else { out.append(Beat(at: 1, title: strokes.last.map(run) ?? title, callouts: [])) }
        while out.count > most {
            // Join the pair that is closest, sooner without names than with.
            let i = out.indices.dropLast().min { a, b in
                func cost(_ i: Int) -> Double { (out[i + 1].at - out[i].at) * (out[i].callouts.isEmpty ? 1 : 3) }
                return cost(a) < cost(b)
            }!
            out[i + 1] = joined(out[i], out[i + 1])
            out.remove(at: i)
        }
        // Too long a title says nothing.
        for i in out.indices where out[i].callouts.count > 3 { out[i].title = "\(callouts[out[i].callouts[0]].text) and \(out[i].callouts.count - 1) more" }
        return out
    }
}
