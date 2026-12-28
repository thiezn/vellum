import Figure
import Geometry
import Foundation
import simd

/// The single source of truth for a study scene. Rendering, stages, snapshots, AR and export are functions of it.
public struct SceneSpec: Codable, Hashable, Sendable {
    public var version = 1
    public var seed: UInt64
    public var camera: CameraSpec
    public var forms: [FormSpec]
    public var lights: [LightSpec]
    public var environment: EnvironmentSpec

    public init(seed: UInt64 = 0, camera: CameraSpec = CameraSpec(), forms: [FormSpec] = [], lights: [LightSpec] = [], environment: EnvironmentSpec = EnvironmentSpec()) {
        self.seed = seed
        self.camera = camera
        self.forms = forms
        self.lights = lights
        self.environment = environment
    }

    public var nextFormID: Int { (forms.map(\.id).max() ?? 0) + 1 }
    public var nextLightID: Int { (lights.map(\.id).max() ?? 0) + 1 }

    public subscript(form id: Int) -> FormSpec? {
        get { forms.first { $0.id == id } }
        set {
            guard let i = forms.firstIndex(where: { $0.id == id }) else { return }
            if let newValue { forms[i] = newValue } else { forms.remove(at: i) }
        }
    }

    public subscript(light id: Int) -> LightSpec? {
        get { lights.first { $0.id == id } }
        set {
            guard let i = lights.firstIndex(where: { $0.id == id }) else { return }
            if let newValue { lights[i] = newValue } else { lights.remove(at: i) }
        }
    }
}

// MARK: - Forms

/// A point on the outline of a turned form: distance from the axis and height.
public struct ProfilePoint: Codable, Hashable, Sendable {
    public var radius: Double
    public var height: Double
    /// A hard ring edge at this height, rather than a smooth turn.
    public var isCorner: Bool
    public init(_ radius: Double, _ height: Double, corner: Bool = false) {
        self.radius = radius
        self.height = height
        self.isCorner = corner
    }
}

/// Geometry in metres, centred on the local origin with the main axis along Y.
public enum FormShape: Codable, Hashable, Sendable {
    case box(size: V3)
    case sphere(radius: Double)
    case ellipsoid(radii: V3)
    case cylinder(radius: Double, height: Double)
    /// `topRadius` 0 is a true cone; anything larger is a truncated one.
    case cone(radius: Double, topRadius: Double, height: Double)
    case bevelledBox(size: V3, bevel: Double)
    /// A right-angled ramp: full height at the back, zero at the front.
    case wedge(size: V3)
    case bentBox(size: V3, degrees: Double)
    case bentCylinder(radius: Double, height: Double, degrees: Double)
    case torus(radius: Double, tube: Double, degrees: Double)
    case lathe(profile: [ProfilePoint])
    /// An everyday object at its real size.
    case prop(PropKind)
    /// A person, or a hand or head of one.
    case figure(FigureSpec)
    /// One construction form of a figure, by its name: "ribcage", "thigh.L".
    case mass(FigureSpec, String)
    /// All construction forms of a figure joined to one simple body.
    case blendedFigure(FigureSpec)
    /// A doll with the proportions of an age.
    case mannequin(Mannequin)
    /// A cloth that has come to rest.
    case cloth(ClothSpec)
}

public struct FormSpec: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var shape: FormShape
    public var transform: Transform
    public var material: MaterialSpec
    public var cuts: [CutPlane]

    public init(id: Int, name: String, shape: FormShape, transform: Transform = Transform(), material: MaterialSpec = .plaster, cuts: [CutPlane] = []) {
        self.id = id
        self.name = name
        self.shape = shape
        self.transform = transform
        self.material = material
        self.cuts = cuts
    }
}

// MARK: - Materials, lights, environment

/// Diffuse reflectance in linear Rec. 709, with an optional glossy coat.
public struct MaterialSpec: Codable, Hashable, Sendable {
    public var name: String
    public var albedo: V3
    /// GGX roughness of the glossy coat.
    public var roughness: Double
    /// Strength of the glossy coat: 0 is perfectly matte, 1 is a full dielectric coat with 4% reflectance head on.
    public var gloss: Double

    public init(name: String, albedo: V3, roughness: Double = 0.6, gloss: Double = 0) {
        self.name = name
        self.albedo = albedo
        self.roughness = roughness
        self.gloss = gloss
    }

    public static let plaster = MaterialSpec(name: "Plaster", albedo: V3(0.72, 0.70, 0.67))
    public static let paper = MaterialSpec(name: "Paper", albedo: V3(0.80, 0.79, 0.76))
    public static let terracotta = MaterialSpec(name: "Terracotta", albedo: V3(0.55, 0.19, 0.09))
    public static let ochre = MaterialSpec(name: "Ochre", albedo: V3(0.60, 0.38, 0.08))
    public static let sage = MaterialSpec(name: "Sage", albedo: V3(0.20, 0.32, 0.16))
    public static let cobalt = MaterialSpec(name: "Cobalt", albedo: V3(0.05, 0.13, 0.45))
    public static let slate = MaterialSpec(name: "Slate", albedo: V3(0.12, 0.13, 0.15))
    public static let glazed = MaterialSpec(name: "Glazed white", albedo: V3(0.72, 0.71, 0.69), roughness: 0.12, gloss: 1)
    public static let glazedCobalt = MaterialSpec(name: "Glazed cobalt", albedo: V3(0.05, 0.13, 0.45), roughness: 0.12, gloss: 1)
    public static let wine = MaterialSpec(name: "Wine", albedo: V3(0.30, 0.035, 0.06))
    public static let rose = MaterialSpec(name: "Rose", albedo: V3(0.66, 0.33, 0.30))
    public static let sky = MaterialSpec(name: "Sky blue", albedo: V3(0.24, 0.42, 0.58))
    /// Colours of cloth, in the order in which a scene gets them.
    public static let cloths: [MaterialSpec] = [.paper, .terracotta, .cobalt, .ochre, .sage, .wine, .sky, .rose, .slate]
    public static let presets: [MaterialSpec] = [.plaster, .paper, .terracotta, .ochre, .sage, .cobalt, .slate, .glazed, .glazedCobalt]
}

public struct LightSpec: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: Codable, Hashable, Sendable {
        /// A glowing sphere. Its radius sets how soft the shadows are; its power is in lumens.
        case lamp(position: V3, radius: Double, lumens: Double)
        /// The sun. Direction follows from the time and place; `angularDiameter` is in degrees (0.53 for a clear sky).
        case sun(time: SunTime, angularDiameter: Double, lux: Double)
    }

    public var id: Int
    public var name: String
    public var kind: Kind
    /// Correlated colour temperature in kelvin.
    public var kelvin: Double
    public var isOn: Bool

    public init(id: Int, name: String, kind: Kind, kelvin: Double, isOn: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.kelvin = kelvin
        self.isOn = isOn
    }
}

/// Solar time and place. The scene's -Z axis points north and +X points east.
public struct SunTime: Codable, Hashable, Sendable {
    /// Solar time in hours, 0 to 24. The sun is highest at 12.
    public var hour: Double
    public var dayOfYear: Int
    public var latitude: Double

    public init(hour: Double, dayOfYear: Int = 172, latitude: Double = 52) {
        self.hour = hour
        self.dayOfYear = dayOfYear
        self.latitude = latitude
    }

    /// Unit vector from the scene towards the sun.
    public var direction: V3 {
        let declination = -23.44.radians * cos(2 * .pi / 365 * (Double(dayOfYear) + 10))
        let hourAngle = ((hour - 12) * 15).radians
        let lat = latitude.radians
        let up = sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(hourAngle)
        let east = -cos(declination) * sin(hourAngle)
        let north = cos(lat) * sin(declination) - sin(lat) * cos(declination) * cos(hourAngle)
        return normalize(V3(east, up, -north))
    }

    public var altitudeDegrees: Double { asin(direction.y.clamped(-1, 1)).degrees }
}

public struct EnvironmentSpec: Codable, Hashable, Sendable {
    public var hasGround: Bool
    public var ground: MaterialSpec
    /// Even light from all around, in lux on an upward-facing surface.
    public var ambientLux: Double
    public var ambientKelvin: Double
    /// Exposure compensation in stops on top of the metered exposure.
    public var exposure: Double

    public init(hasGround: Bool = true, ground: MaterialSpec = .paper, ambientLux: Double = 4, ambientKelvin: Double = 4300, exposure: Double = 0) {
        self.hasGround = hasGround
        self.ground = ground
        self.ambientLux = ambientLux
        self.ambientKelvin = ambientKelvin
        self.exposure = exposure
    }
}
