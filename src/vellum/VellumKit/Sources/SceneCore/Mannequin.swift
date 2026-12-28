import Foundation
import Geometry
import simd

/// A simple jointless doll for teaching how proportions change with age. Children are only ever shown like this: a head
/// unit, an egg for the ribs, a block for the pelvis and tapered limbs. The detailed body is for adults.
public struct Mannequin: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Height in heads, crown to chin.
    public var heads: Double
    /// Height in metres.
    public var height: Double
    /// Crotch above the ground, as a share of the height.
    public var legs: Double
    /// Width over the shoulders in heads.
    public var shoulders: Double
    /// Width of the head over its height.
    public var skull: Double

    public var head: Double { height / heads }

    /// Average proportions as drawing lessons give them. Children of one age differ a lot; the order never does.
    public static let all: [Mannequin] = [
        Mannequin(id: "one", name: "One year", heads: 4, height: 0.75, legs: 0.36, shoulders: 1.2, skull: 0.84),
        Mannequin(id: "four", name: "Four years", heads: 5, height: 1.03, legs: 0.42, shoulders: 1.32, skull: 0.8),
        Mannequin(id: "eight", name: "Eight years", heads: 6, height: 1.28, legs: 0.455, shoulders: 1.5, skull: 0.76),
        Mannequin(id: "twelve", name: "Twelve years", heads: 6.75, height: 1.5, legs: 0.475, shoulders: 1.68, skull: 0.73),
        Mannequin(id: "adult", name: "Adult", heads: 7.5, height: 1.73, legs: 0.485, shoulders: 1.95, skull: 0.7),
    ]
    public static func age(_ id: String) -> Mannequin { all.first { $0.id == id } ?? all[all.count - 1] }

    /// Standing with its feet at the origin, facing +Z.
    func mesh(detail: Int) -> Mesh {
        var out = Mesh()
        let h = head, crotch = height * legs, chin = height - h
        func add(_ s: FormShape, _ at: V3, _ turn: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)) { out.append(s.mesh(detail: detail).transformed(by: Transform(position: at, rotation: turn))) }
        /// A limb from one joint to the next, with a ball at its start.
        func limb(_ a: V3, _ b: V3, _ r: Double, _ s: Double) {
            add(.cone(radius: s, topRadius: r, height: distance(a, b)), (a + b) / 2, simd_quatd(from: .yAxis, to: normalize(a - b)))
            add(.sphere(radius: r * 1.02), a)
        }
        add(.ellipsoid(radii: V3(h * skull / 2, h / 2, h * 0.44)), V3(0, height - h / 2, 0))
        // The neck is almost absent at one year and grows with the heads.
        let shoulder = chin - h * (0.1 + 0.055 * (heads - 4)), wide = shoulders * h / 2, limbs = height / 1.73
        add(.cylinder(radius: h * 0.17, height: chin - shoulder + h * 0.35), V3(0, (chin + shoulder) / 2 + h * 0.03, -h * 0.03))
        let trunk = shoulder - crotch
        add(.ellipsoid(radii: V3(wide * 0.78, trunk * 0.36, h * 0.42)), V3(0, shoulder - trunk * 0.3, 0))
        add(.ellipsoid(radii: V3(wide * (0.78 - 0.02 * heads), trunk * 0.27, h * 0.38)), V3(0, crotch + trunk * 0.22, 0))
        let stout = 1 + 0.06 * (7.5 - heads)
        for x in [-1.0, 1] {
            let hip = V3(x * wide * 0.36, crotch + h * 0.12, 0), knee = V3(x * wide * 0.36, crotch * 0.54, 0.01 * limbs), ankle = V3(x * wide * 0.36, height * 0.04, -0.01 * limbs)
            limb(hip, knee, 0.082 * limbs * stout, 0.055 * limbs * stout)
            limb(knee, ankle, 0.054 * limbs * stout, 0.034 * limbs * stout)
            add(.ellipsoid(radii: V3(0.045 * limbs * stout, height * 0.022, height * 0.074)), V3(ankle.x, height * 0.022, height * 0.028))
            let top = V3(x * (wide - 0.045 * limbs), shoulder - h * 0.12, 0), wrist = V3(x * (wide + h * 0.2), crotch + h * 0.02, 0.03 * limbs), elbow = (top + wrist) / 2 + V3(x * 0.012, 0, -0.02) * limbs
            limb(top, elbow, 0.05 * limbs * stout, 0.037 * limbs * stout)
            limb(elbow, wrist, 0.037 * limbs * stout, 0.024 * limbs * stout)
            add(.ellipsoid(radii: V3(h * 0.09, h * 0.33, h * 0.16)), wrist - V3(-x * h * 0.03, h * 0.28, 0))
        }
        return out
    }
}
