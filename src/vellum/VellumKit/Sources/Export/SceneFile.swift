import Foundation
import Geometry
import SceneCore
import simd

/// Writes a scene as USDZ, which RealityKit, Quick Look, Reality Composer Pro and Blender open: forms, materials, lights and the
/// camera that the drawing was made with, in metres.
public enum SceneFile {
    public static func usdz(_ spec: SceneSpec, title: String) -> Data { Archive.stored([("scene.usda", Data(usda(spec, title: title).utf8))]) }

    /// The scene as readable USD text.
    public static func usda(_ spec: SceneSpec, title: String) -> String {
        var out = """
        #usda 1.0
        (
            defaultPrim = "Scene"
            doc = "\(quoted(title)). Made with Vellum."
            metersPerUnit = 1
            upAxis = "Y"
        )

        def Xform "Scene" (
            kind = "component"
        )
        {

        """
        var names = Set<String>()
        func name(_ s: String) -> String {
            var n = String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" })
            if n.first?.isLetter != true { n = "Form_" + n }
            var k = 2, one = n
            while !names.insert(one).inserted { one = "\(n)_\(k)"; k += 1 }
            return one
        }

        var materials: [MaterialSpec] = []
        func material(_ m: MaterialSpec) -> Int { if let i = materials.firstIndex(of: m) { return i }; materials.append(m); return materials.count - 1 }

        var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
        for f in spec.forms {
            let m = f.localMesh(detail: 96), b = m.transformed(by: f.transform).bounds
            guard m.triangleCount > 0 else { continue }
            lo = simd_min(lo, b.min.double)
            hi = simd_max(hi, b.max.double)
            out += mesh(name(f.name), m, f.transform, material(f.material))
        }
        if spec.environment.hasGround, lo.x.isFinite {
            let c = (lo + hi) / 2, s = max((hi - lo).max() * 1.5, 0.5)
            var g = Mesh()
            g.addPolygon([V3(-s, 0, s), V3(s, 0, s), V3(s, 0, -s), V3(-s, 0, -s)], normal: .yAxis)
            out += mesh(name("Ground"), g, Transform(position: V3(c.x, 0, c.z)), material(spec.environment.ground))
        }
        for l in spec.lights where l.isOn { out += light(name(l.name), l) }
        if spec.environment.ambientLux > 0 {
            // Even light of luminance L gives π L on a surface that faces up.
            out += """
                def DomeLight "\(name("Surroundings"))"
                {
                    color3f inputs:color = \(tuple(Colour.blackBody(kelvin: spec.environment.ambientKelvin)))
                    float inputs:intensity = \(number(spec.environment.ambientLux / .pi))
                }

            """
        }
        out += camera(name("Viewpoint"), spec.camera)
        out += "    def Scope \"Materials\"\n    {\n"
        for (i, m) in materials.enumerated() {
            out += """
                    def Material "M\(i)" (
                        displayName = "\(quoted(m.name))"
                    )
                    {
                        token outputs:surface.connect = </Scene/Materials/M\(i)/Surface.outputs:surface>
                        def Shader "Surface"
                        {
                            uniform token info:id = "UsdPreviewSurface"
                            color3f inputs:diffuseColor = \(tuple(m.albedo))
                            float inputs:roughness = \(number(1 + (m.roughness - 1) * m.gloss))
                            float inputs:metallic = 0
                            token outputs:surface
                        }
                    }

            """
        }
        return out + "    }\n}\n"
    }

    private static func quoted(_ s: String) -> String { s.replacing("\\", with: "").replacing("\"", with: "'").replacing("\n", with: " ") }

    /// Five decimals: a hundredth of a millimetre.
    static func number(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let n = (abs(v) * 100_000).rounded()
        guard n < 9e15 else { return "\(v)" }
        let whole = Int(n), a = whole / 100_000, b = whole % 100_000, sign = v < 0 && whole > 0 ? "-" : ""
        if b == 0 { return "\(sign)\(a)" }
        let digits = String(b)
        return "\(sign)\(a).\(String(repeating: "0", count: 5 - digits.count))\(digits)"
    }
    private static func tuple(_ v: V3) -> String { "(\(number(v.x)), \(number(v.y)), \(number(v.z)))" }

    private static func place(_ t: Transform) -> String {
        let q = t.quaternion
        return """
                double3 xformOp:translate = \(tuple(t.position))
                quatf xformOp:orient = (\(q.real), \(q.imag.x), \(q.imag.y), \(q.imag.z))
                float3 xformOp:scale = \(tuple(t.scale))
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:orient", "xformOp:scale"]

        """
    }

    private static func mesh(_ name: String, _ m: Mesh, _ t: Transform, _ material: Int) -> String {
        let b = m.bounds
        var out = """
            def Mesh "\(name)" (
                prepend apiSchemas = ["MaterialBindingAPI"]
            )
            {
                uniform token subdivisionScheme = "none"
                rel material:binding = </Scene/Materials/M\(material)>
                float3[] extent = [\(tuple(b.min.double)), \(tuple(b.max.double))]

        """
        out += place(t)
        out += "        int[] faceVertexCounts = [" + [String](repeating: "3", count: m.triangleCount).joined(separator: ",") + "]\n"
        out += "        int[] faceVertexIndices = [" + m.indices.map(String.init).joined(separator: ",") + "]\n"
        out += "        point3f[] points = [" + m.positions.map { tuple($0.double) }.joined(separator: ",") + "]\n"
        out += "        normal3f[] normals = [" + m.normals.map { tuple($0.double) }.joined(separator: ",") + "] (\n            interpolation = \"vertex\"\n        )\n    }\n\n"
        return out
    }

    private static func light(_ name: String, _ l: LightSpec) -> String {
        let colour = "        color3f inputs:color = \(tuple(Colour.blackBody(kelvin: l.kelvin)))\n"
        switch l.kind {
        case .lamp(let p, let radius, let lumens):
            // A glowing sphere of luminance L sends out π L over its whole surface.
            let r = max(radius, 0.002), nits = lumens / (4 * .pi * .pi * r * r)
            return "    def SphereLight \"\(name)\"\n    {\n\(colour)        float inputs:intensity = \(number(nits))\n        float inputs:radius = \(number(r))\n\(place(Transform(position: p)))    }\n\n"
        case .sun(let time, let diameter, let lux):
            // Shines along its own -Z.
            let turn = simd_quatd(from: .zAxis, to: time.direction)
            return "    def DistantLight \"\(name)\"\n    {\n\(colour)        float inputs:intensity = \(number(lux))\n        bool inputs:normalize = 1\n        float inputs:angle = \(number(diameter))\n\(place(Transform(rotation: turn)))    }\n\n"
        }
    }

    /// The same view as the drawing: lens, picture plane and crop included. Lens distortion has no place in USD.
    private static func camera(_ name: String, _ c: CameraSpec) -> String {
        let p = Projector(c), film = CameraSpec.filmDiagonal / (1 + p.aspect * p.aspect).squareRoot()
        // An orthographic picture plane is measured in the scene, in tenths of a unit.
        let k = p.isOrthographic ? 10 / p.scale : film, shift = V2(p.frame.offset.x, -p.frame.offset.y) + p.shift
        let turn = simd_quatd(simd_double3x3(p.right, p.up, -p.forward))
        return """
            def Camera "\(name)"
            {
                token projection = "\(p.isOrthographic ? "orthographic" : "perspective")"
                float focalLength = \(number(c.focalLength))
                float horizontalAperture = \(number(p.aspect * p.frame.scale * k))
                float verticalAperture = \(number(p.frame.scale * k))
                float horizontalApertureOffset = \(number(shift.x * k))
                float verticalApertureOffset = \(number(shift.y * k))
                float2 clippingRange = (0.01, 1000)
        \(place(Transform(position: p.origin, rotation: turn)))    }


        """
    }
}

/// A zip without compression, with every file on a 64-byte boundary, as USDZ asks for.
enum Archive {
    static func stored(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), index = Data()
        func two(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 255)); d.append(UInt8(v >> 8 & 255)) }
        func four(_ v: Int, _ d: inout Data) { two(v & 0xffff, &d); two(v >> 16 & 0xffff, &d) }
        for f in files {
            let at = out.count, name = Data(f.name.utf8), sum = Int(crc(f.data)), size = f.data.count
            // An extra field of its own fills up to the boundary; it takes at least its four bytes of header.
            var fill = 64 - (at + 30 + name.count) % 64
            if fill < 4 { fill += 64 }
            func common(_ d: inout Data) { two(0, &d); two(0, &d); two(0, &d); two(0x21, &d); four(sum, &d); four(size, &d); four(size, &d); two(name.count, &d) }
            four(0x04034b50, &out); two(10, &out)
            common(&out)
            two(fill, &out)
            out += name
            two(0x1986, &out); two(fill - 4, &out)
            out += Data(count: fill - 4)
            out += f.data
            four(0x02014b50, &index); two(10, &index); two(10, &index)
            common(&index)
            two(0, &index); two(0, &index); two(0, &index); two(0, &index); four(0, &index); four(at, &index)
            index += name
        }
        let at = out.count
        out += index
        four(0x06054b50, &out); two(0, &out); two(0, &out); two(files.count, &out); two(files.count, &out); four(index.count, &out); four(at, &out); two(0, &out)
        return out
    }

    static func crc(_ d: Data) -> UInt32 {
        let table = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1 } }
        return ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) }
    }
}
