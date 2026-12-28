import Foundation
import simd

public typealias V2 = SIMD2<Double>
public typealias V3 = SIMD3<Double>
public typealias F3 = SIMD3<Float>

extension SIMD3 where Scalar == Double {
    public static var xAxis: V3 { V3(1, 0, 0) }
    public static var yAxis: V3 { V3(0, 1, 0) }
    public static var zAxis: V3 { V3(0, 0, 1) }
    public var float: F3 { F3(Float(x), Float(y), Float(z)) }
}

extension SIMD3 where Scalar == Float {
    public var double: V3 { V3(Double(x), Double(y), Double(z)) }
}

extension Double {
    public var radians: Double { self * .pi / 180 }
    public var degrees: Double { self * 180 / .pi }
    public func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}

extension Int {
    public func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}

extension Float {
    public func clamped(_ lo: Float, _ hi: Float) -> Float { Swift.min(Swift.max(self, lo), hi) }
}

/// 2D cross product: twice the signed area spanned by `a` and `b`.
public func cross2(_ a: V2, _ b: V2) -> Double { a.x * b.y - a.y * b.x }

/// A vector perpendicular to `n`, of unit length.
public func anyPerpendicular(to n: V3) -> V3 {
    let a: V3 = abs(n.y) < 0.9 ? .yAxis : .xAxis
    return normalize(cross(a, n))
}

/// Position, rotation and scale. Rotation is stored as a quaternion (x, y, z, w).
public struct Transform: Codable, Hashable, Sendable {
    public var position: V3
    public var rotation: SIMD4<Double>
    public var scale: V3

    public init(position: V3 = .zero, rotation: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), scale: V3 = V3(1, 1, 1)) {
        self.position = position
        self.rotation = rotation.vector
        self.scale = scale
    }

    public var quaternion: simd_quatd {
        get { simd_quatd(vector: rotation) }
        set { rotation = newValue.normalized.vector }
    }

    public func point(_ p: V3) -> V3 { position + quaternion.act(p * scale) }
    public func direction(_ d: V3) -> V3 { quaternion.act(d) }
    public func normal(_ n: V3) -> V3 { normalize(quaternion.act(n / scale)) }
    public func inversePoint(_ p: V3) -> V3 { quaternion.inverse.act(p - position) / scale }

    /// The local X, Y and Z directions in world space.
    public var axes: [V3] { [direction(.xAxis), direction(.yAxis), direction(.zAxis)] }

    public static func yaw(_ degrees: Double) -> simd_quatd { simd_quatd(angle: degrees.radians, axis: .yAxis) }
}

/// SplitMix64: tiny, fast and identical on every platform, so a seed always gives the same scene.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    public mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
    public mutating func value(_ range: ClosedRange<Double>) -> Double { range.lowerBound + unit() * (range.upperBound - range.lowerBound) }
    public mutating func integer(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(unit() * Double(range.count)) }
    public mutating func pick<T>(_ items: [T]) -> T { items[integer(0...(items.count - 1))] }
    public mutating func chance(_ p: Double) -> Bool { unit() < p }
}
