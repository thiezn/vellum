import Foundation
import Geometry
import SceneCore
import simd

/// A way of building tone. Each has its own effect: see `effect`.
public enum HatchStyle: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    /// Lines that wrap around the form.
    case form
    /// Straight lines in one direction over everything, closer together where it is darker.
    case parallel
    /// Straight lines, crossed by a second and a third set where it is darker.
    case crossed
    /// Dots, closer together where it is darker.
    case dots
    public var id: Self { self }

    public var title: String {
        switch self {
        case .form: "Around the form"
        case .parallel: "One direction"
        case .crossed: "Crossed"
        case .dots: "Dots"
        }
    }
    public var symbol: String {
        switch self {
        case .form: "rotate.3d"
        case .parallel: "line.diagonal"
        case .crossed: "number"
        case .dots: "circle.dotted"
        }
    }
    public var effect: String {
        switch self {
        case .form: "Curved lines turn with the surface, so they describe volume and value at once."
        case .parallel: "Every line runs the same way. The picture stays calm and full of light, and the values do all the work."
        case .crossed: "Each darker value adds a set of lines at another angle. Slow, but deep and easy to control."
        case .dots: "No direction at all, only density. Soft transitions, no accents, and a lot of patience."
        }
    }
}

/// Builds tone from lines or dots.
public struct Hatcher: Sendable {
    public struct Layer: Sendable {
        /// Degrees away from the direction that wraps around the form.
        public var turn: Double
        /// Distance between lines, in plate heights.
        public var spacing: Double
        /// Darkness (0 to 1) where the layer starts, and where it reaches full pressure.
        public var from: Double
        public var to: Double
        /// Lightest pressure used.
        public var touch: Double
        /// Direction on the sheet in degrees, for straight lines that ignore the form.
        public var sheet: Double?
        /// Spacing at full darkness, as a share of `spacing`.
        public var tight: Double
        /// Dots instead of lines.
        public var isDots: Bool
        public init(turn: Double = 0, spacing: Double, from: Double, to: Double, touch: Double = 0.3, sheet: Double? = nil, tight: Double = 1, isDots: Bool = false) {
            self.sheet = sheet
            self.tight = tight
            self.isDots = isDots
            self.turn = turn
            self.spacing = spacing
            self.from = from
            self.to = to
            self.touch = touch
        }
    }

    /// Three layers that together span the values from half-light to the deepest shadow.
    public static let fullValue = [
        Layer(turn: 0, spacing: 0.0095, from: 0.24, to: 0.6, touch: 0.4),
        Layer(turn: 38, spacing: 0.0105, from: 0.44, to: 0.76, touch: 0.4),
        Layer(turn: -34, spacing: 0.0115, from: 0.62, to: 0.9, touch: 0.4),
    ]

    public static func layers(_ style: HatchStyle) -> [Layer] {
        switch style {
        case .form: fullValue
        case .parallel: [Layer(spacing: 0.0135, from: 0.2, to: 0.76, touch: 0.45, sheet: -52, tight: 0.3)]
        case .crossed: [
            Layer(spacing: 0.0105, from: 0.22, to: 0.6, touch: 0.45, sheet: -45),
            Layer(spacing: 0.0105, from: 0.4, to: 0.72, touch: 0.45, sheet: 45),
            Layer(spacing: 0.0105, from: 0.56, to: 0.84, touch: 0.45, sheet: 0),
            Layer(spacing: 0.0105, from: 0.72, to: 0.95, touch: 0.45, sheet: 90),
        ]
        case .dots: [Layer(spacing: 0.0145, from: 0.2, to: 0.8, touch: 0.65, tight: 0.25, isDots: true)]
        }
    }

    let scene: ResolvedScene
    let field: LightField
    /// The direction around which lines wrap, per form index and place.
    let axis: @Sendable (Int, F3) -> F3
    let projector: Projector

    public init(_ scene: ResolvedScene, _ field: LightField, axis: (@Sendable (Int, F3) -> F3)? = nil) {
        self.scene = scene
        self.field = field
        projector = scene.projector
        let main = scene.forms.map { f -> F3 in f.spec.map { $0.transform.axes[1].float } ?? F3(0, 1, 0) }
        self.axis = axis ?? { i, _ in main[i] }
    }

    /// Darkness at a pixel: 0 for paper white, 1 for black.
    private func darkness(_ i: Int) -> Double {
        let d = 1 - Double(field.lightness[i]) / 100
        // Leave lit ground as bare paper: only shadows on it are drawn.
        guard scene.forms[Int(field.form[i])].id == ResolvedScene.groundID else { return d }
        return d * Double((1 - field.visibility[i]) * 1.6).clamped(0, 1)
    }

    private func darkness(at p: V2, like i: Int) -> Double {
        // Bilinear, but only between pixels of the same form.
        let x = p.x * Double(field.height) - 0.5, y = p.y * Double(field.height) - 0.5
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down)), fx = x - Double(x0), fy = y - Double(y0)
        var sum = 0.0, total = 0.0
        for (dx, dy, w) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
            let xx = x0 + dx, yy = y0 + dy
            guard xx >= 0, yy >= 0, xx < field.width, yy < field.height else { continue }
            let j = field.index(xx, yy)
            guard field.form[j] == field.form[i] else { continue }
            sum += darkness(j) * w
            total += w
        }
        return total > 1e-6 ? sum / total : darkness(i)
    }

    /// The hatching direction in the picture at a pixel.
    private func direction(_ i: Int, turn: Double) -> V2? {
        let f = Int(field.form[i]), n = field.normal[i], p = field.position[i]
        var t: F3
        if scene.forms[f].id == ResolvedScene.groundID {
            // On level ground, lines run across the picture.
            t = projector.right.float
            t -= n * dot(t, n)
        } else {
            let a = axis(f, p)
            t = cross(a, n)
            if length(t) < 0.25 {
                // The end of a form: carry on with another of its directions.
                t = anyPerpendicular(to: a.double).float
                if let s = scene.forms[f].spec { t = s.transform.axes[0].float }
                t -= n * dot(t, n)
            }
        }
        guard length(t) > 1e-4 else { return nil }
        t = normalize(t)
        if turn != 0 {
            let r = Float(turn.radians)
            t = t * cos(r) + cross(n, t) * sin(r)
        }
        let step = 0.01 * projector.worldHeight(atDepth: Double(field.depth[i]))
        guard let (a, b) = projector.project(p.double - t.double * step, p.double + t.double * step) else { return nil }
        let d = b - a
        return simd.length(d) > 1e-6 ? normalize(d) : nil
    }

    /// Full tone in several layers. Lines are ordered form by form, light layers first.
    public func strokes(_ style: HatchStyle = .form, seed: UInt64 = 1) -> [Stroke] { strokes(Self.layers(style), seed: seed) }

    /// White chalk where the light falls fullest, for drawings on toned paper. The ground stays bare.
    public func lights(seed: UInt64 = 5) -> [Stroke] {
        let own = field.form.indices.filter { field.form[$0] >= 0 && scene.forms[Int(field.form[$0])].id != ResolvedScene.groundID }.map { Double(field.lightness[$0]) }.sorted()
        guard let most = own.last, own.count > 50 else { return [] }
        // Only the lightest part of what is there, so that a dark object gets a small highlight and no white coat.
        let start = max(own[own.count * 7 / 10], most * 0.72, 42), full = max(most, start + 4)
        return lines(Layer(turn: 0, spacing: 0.0075, from: 0.02, to: 1, touch: 0.25), seed: seed) { i, p in
            guard scene.forms[Int(field.form[i])].id != ResolvedScene.groundID else { return 0 }
            return ((1 - darkness(at: p, like: i)) * 100 - start) / (full - start)
        }
    }

    public func strokes(_ layers: [Layer], seed: UInt64 = 1) -> [Stroke] {
        layers.enumerated().flatMap { k, l in lines(l, seed: seed &+ UInt64(k)) { darkness(at: $1, like: $0) } }
    }

    /// An even tone over everything that the key light does not reach.
    public func flatShadow(spacing: Double = 0.009, seed: UInt64 = 1) -> [Stroke] {
        lines(Layer(turn: 0, spacing: spacing, from: 0.5, to: 1, touch: 0.55), seed: seed) { i, _ in field.isShaded(i) ? 0.62 : 0 }
    }

    /// An even tone wherever the lightness passes a test.
    public func flat(spacing: Double, turn: Double, seed: UInt64 = 1, only accepts: (Int) -> Bool = { _ in true }, where isDark: (Double) -> Bool) -> [Stroke] {
        lines(Layer(turn: turn, spacing: spacing, from: 0.5, to: 1, touch: 0.5), seed: seed) { i, _ in accepts(i) && isDark(Double(field.lightness[i])) ? 0.6 : 0 }
    }

    /// Evenly spaced lines through a direction field (after Jobard and Lefer, 1997).
    private func lines(_ layer: Layer, seed: UInt64, tone: (Int, V2) -> Double) -> [Stroke] {
        let scale = FrameSpec.markScale(aspect: field.aspect)
        guard !layer.isDots else { return dots(layer, seed: seed, tone: tone) }
        let straight = layer.sheet.map { V2(cos($0.radians), sin($0.radians)) }
        let cell = layer.spacing * scale, columns = Int(field.aspect / cell) + 2, rows = Int(1 / cell) + 2
        var grid = [[(V2, Int)]](repeating: [], count: columns * rows)
        func isFree(_ p: V2, _ distance: Double, form: Int, line: Int) -> Bool {
            let cx = Int(p.x / cell), cy = Int(p.y / cell)
            for y in max(cy - 1, 0)...min(cy + 1, rows - 1) {
                for x in max(cx - 1, 0)...min(cx + 1, columns - 1) {
                    for (q, id) in grid[y * columns + x] where id != line && distance_squared(p, q) < distance * distance {
                        if let j = field.index(at: q), Int(field.form[j]) == form { return false }
                    }
                }
            }
            return true
        }
        let step = 0.0032 * scale
        var rng = SeededRandom(seed: seed), out: [(Int, Stroke)] = [], line = 0

        /// Room that a line keeps here: less where it is darker.
        func gap(_ d: Double) -> Double { cell * (1 - (1 - layer.tight) * ((d - layer.from) / (layer.to - layer.from)).clamped(0, 1)) }

        func trace(from start: V2, _ first: Int, sign: Double, limit: Double) -> [StrokePoint] {
            var p = start, i = first, points: [StrokePoint] = [], last: V2?, walked = 0.0
            while walked < limit {
                guard let j = field.index(at: p), field.form[j] == field.form[first], straight != nil || dot(field.normal[i], field.normal[j]) > 0.8 else { break }
                i = j
                let d = tone(i, p)
                guard d > layer.from, var v = straight ?? direction(i, turn: layer.turn) else { break }
                if let last { if dot(v, last) < 0 { v = -v } } else { v *= sign }
                if let last, dot(v, last) < 0.5 { break }
                guard isFree(p, gap(d) * (straight == nil ? 0.55 : 0.8), form: Int(field.form[first]), line: line) else { break }
                let strength = ((d - layer.from) / (layer.to - layer.from)).clamped(0, 1)
                points.append(StrokePoint(p, layer.touch + (1 - layer.touch) * strength))
                last = v
                p += v * step
                walked += step
            }
            return points
        }

        // Start lines all over the picture, in a scan with a little scatter so that no pattern shows. Where the tone
        // asks for closer lines the scan is finer too.
        let fine = cell * layer.tight, across = Int(field.aspect / fine) + 2
        for row in 0..<(Int(1 / fine) + 2) {
            for column in 0..<across {
                let p = V2((Double(column) + rng.unit()) * fine, (Double(row) + rng.unit()) * fine)
                guard let i = field.index(at: p), field.form[i] >= 0 else { continue }
                let d = tone(i, p)
                guard d > layer.from, isFree(p, gap(d) * 0.92, form: Int(field.form[i]), line: -1) else { continue }
                line += 1
                let reach = (straight == nil ? rng.value(0.09...0.19) : rng.value(0.12...0.26)) * scale
                let ahead = trace(from: p, i, sign: 1, limit: reach), back = trace(from: p, i, sign: -1, limit: reach)
                var points = Array(back.dropFirst().reversed()) + ahead
                guard points.count > 3 else { continue }
                for q in points { grid[min(Int(q.position.y / cell), rows - 1) * columns + min(Int(q.position.x / cell), columns - 1)].append((q.position, line)) }
                // The hand lands softly and lifts off.
                let n = points.count
                for k in points.indices { points[k].pressure *= min(1, 0.35 + 0.65 * Double(min(k, n - 1 - k)) / 5) }
                out.append((Int(field.form[i]), Stroke(points, role: .hatch, formID: scene.forms[Int(field.form[i])].id)))
            }
        }
        return out.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
    }

    /// Dots that keep a distance which shrinks as the tone darkens.
    private func dots(_ layer: Layer, seed: UInt64, tone: (Int, V2) -> Double) -> [Stroke] {
        let scale = FrameSpec.markScale(aspect: field.aspect), most = layer.spacing * scale, least = most * layer.tight
        let columns = Int(field.aspect / least) + 2, rows = Int(1 / least) + 2
        var grid = [V2?](repeating: nil, count: columns * rows), rng = SeededRandom(seed: seed), out: [(Int, Stroke)] = []
        // A coarse to fine order would show rings, so places are tried in a shuffled order instead.
        var tries = Array(0..<(columns * rows * 2))
        tries.shuffle(using: &rng)
        for t in tries {
            let k = t % (columns * rows), p = V2((Double(k % columns) + rng.unit()) * least, (Double(k / columns) + rng.unit()) * least)
            guard let i = field.index(at: p), field.form[i] >= 0 else { continue }
            let d = tone(i, p)
            guard d > layer.from else { continue }
            let dark = ((d - layer.from) / (layer.to - layer.from)).clamped(0, 1), room = most * pow(layer.tight, dark), reach = Int((room / least).rounded(.up)), cx = Int(p.x / least), cy = Int(p.y / least)
            var isFree = true
            search: for y in max(cy - reach, 0)...min(cy + reach, rows - 1) {
                for x in max(cx - reach, 0)...min(cx + reach, columns - 1) {
                    if let q = grid[y * columns + x], distance_squared(p, q) < room * room { isFree = false; break search }
                }
            }
            guard isFree, cx < columns, cy < rows else { continue }
            grid[cy * columns + cx] = p
            let press = layer.touch + (1 - layer.touch) * dark, r = StrokeRole.hatch.width * 0.85 * press * scale, lean = V2(0.8, -0.6)
            // Pressure that swells and fades makes a short touch round.
            out.append((Int(field.form[i]), Stroke([(-1.0, 0.25), (-0.6, 0.8), (0, 1), (0.6, 0.8), (1, 0.25)].map { StrokePoint(p + lean * (r * $0.0), $0.1 * press) }, role: .hatch, weight: 1.75, strength: 1.2, formID: scene.forms[Int(field.form[i])].id)))
        }
        return out.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
    }
}
