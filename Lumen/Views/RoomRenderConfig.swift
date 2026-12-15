import CoreGraphics
import SceneKit

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

// MARK: - Room lighting & rendering
//
// Everything here maps 1:1 onto built-in SceneKit options (SCNCamera
// HDR/bloom/grain/SSAO, SCNLight, SCNScene.lightingEnvironment,
// SCNView.antialiasingMode). No custom shaders, no SCNTechnique.
//
// Cost stays near zero at rest because the view renders on demand
// (`rendersContinuously = false`): post-processing is only paid for
// frames drawn during preset moves and drags. The rig is two
// directionals + one IBL sample per fragment, exactly one of them
// casting shadows, plus one shadowless omni per emissive bulb.
//
// `useCustomLighting` is the DEBUG master switch: on = this rig;
// off = SceneKit's own default lighting (`autoenablesDefaultLighting`)
// with every custom light removed from the graph and all camera
// post-processing neutralised. All values below are the tuned look;
// the time-of-day blend simply lerps between the five moods.

enum RoomAntialiasing: String, CaseIterable {
    case off = "Off"
    case msaa2 = "2× MSAA"
    case msaa4 = "4× MSAA"

    var scnMode: SCNAntialiasingMode {
        switch self {
        case .off: return .none
        case .msaa2: return .multisampling2X
        case .msaa4: return .multisampling4X
        }
    }
}

// MARK: - Moods

enum RoomLightMood: String, CaseIterable {
    case night = "Nighttime"
    case cool = "Cool"
    case neutral = "Neutral"
    case slightlyWarm = "Slightly Warm"
    case warm = "Warm"

    var values: RoomLightMoodValues {
        switch self {
        case .night:
            RoomLightMoodValues(
                exposureOffset: 0.50,
                keyIntensity: 1500, keyColor: (0.45, 0.58, 0.95),
                fillIntensity: 800, fillColor: (0.22, 0.32, 0.72),
                environmentIntensity: 0.80,
                contrast: 0.40, saturation: 1.00,
                vignettingIntensity: 0.90, vignettingPower: 1.80,
                whiteBalanceTemperature: -0.30,
                bloomIntensity: 1.00, grainIntensity: 0.16
            )
        case .cool:
            RoomLightMoodValues(
                exposureOffset: 1.00,
                keyIntensity: 400, keyColor: (0.62, 0.74, 1.0),
                fillIntensity: 200, fillColor: (0.45, 0.58, 0.95),
                environmentIntensity: 0.15,
                contrast: 0.40, saturation: 1.00,
                vignettingIntensity: 0.50, vignettingPower: 1.25,
                whiteBalanceTemperature: 0,
                bloomIntensity: 0.60, grainIntensity: 0.13
            )
        case .neutral:
            RoomLightMoodValues(
                exposureOffset: 1.00,
                keyIntensity: 1500, keyColor: (1.0, 0.97, 0.92),
                fillIntensity: 800, fillColor: (0.82, 0.88, 1.0),
                environmentIntensity: 0.35,
                contrast: 0.40, saturation: 1.00,
                vignettingIntensity: 0.25, vignettingPower: 1.00,
                whiteBalanceTemperature: 0.30,
                bloomIntensity: 0.50, grainIntensity: 0.06
            )
        case .slightlyWarm:
            RoomLightMoodValues(
                exposureOffset: 0.75,
                keyIntensity: 1500, keyColor: (1.0, 0.90, 0.74),
                fillIntensity: 800, fillColor: (0.65, 0.76, 1.0),
                environmentIntensity: 0.25,
                contrast: 0.40, saturation: 1.00,
                vignettingIntensity: 0.50, vignettingPower: 1.50,
                whiteBalanceTemperature: 0.30,
                bloomIntensity: 0.75, grainIntensity: 0.09
            )
        case .warm:
            RoomLightMoodValues(
                exposureOffset: 1.80,
                keyIntensity: 400, keyColor: (1.0, 0.74, 0.42),
                fillIntensity: 0, fillColor: (0.42, 0.58, 0.95),
                environmentIntensity: 0.25,
                contrast: 0.40, saturation: 1.00,
                vignettingIntensity: 0.60, vignettingPower: 1.25,
                whiteBalanceTemperature: 0.30,
                bloomIntensity: 1.00, grainIntensity: 0.12
            )
        }
    }

    /// Palette for the painted IBL gradient (see RoomEnvironment).
    var palette: RoomEnvironmentPalette {
        switch self {
        case .night:
            RoomEnvironmentPalette(
                top: (0.05, 0.08, 0.18, 1), upper: (0.08, 0.12, 0.26, 1),
                lower: (0.04, 0.06, 0.12, 1), floor: (0.01, 0.015, 0.03, 1),
                mainBlob: (0.40, 0.55, 0.95, 1), mainRadius: 0.08,
                secondaryBlob: (0.30, 0.42, 0.80, 0.4), secondaryRadius: 0.06
            )
        case .cool:
            RoomEnvironmentPalette(
                top: (0.35, 0.48, 0.68, 1), upper: (0.48, 0.60, 0.82, 1),
                lower: (0.22, 0.30, 0.45, 1), floor: (0.07, 0.09, 0.14, 1),
                mainBlob: (0.70, 0.82, 1.0, 1), mainRadius: 0.13,
                secondaryBlob: (0.55, 0.68, 0.95, 0.55), secondaryRadius: 0.09
            )
        case .neutral:
            RoomEnvironmentPalette(
                top: (0.68, 0.76, 0.88, 1), upper: (0.72, 0.78, 0.88, 1),
                lower: (0.42, 0.40, 0.36, 1), floor: (0.14, 0.12, 0.10, 1),
                mainBlob: (1.0, 0.98, 0.94, 1), mainRadius: 0.16,
                secondaryBlob: (0.78, 0.84, 1.0, 0.8), secondaryRadius: 0.11
            )
        case .slightlyWarm:
            RoomEnvironmentPalette(
                top: (0.55, 0.62, 0.74, 1), upper: (0.62, 0.64, 0.68, 1),
                lower: (0.34, 0.30, 0.24, 1), floor: (0.11, 0.09, 0.07, 1),
                mainBlob: (1.0, 0.90, 0.70, 1), mainRadius: 0.15,
                secondaryBlob: (0.60, 0.72, 0.98, 0.75), secondaryRadius: 0.10
            )
        case .warm:
            RoomEnvironmentPalette(
                top: (0.30, 0.28, 0.38, 1), upper: (0.55, 0.38, 0.26, 1),
                lower: (0.24, 0.16, 0.10, 1), floor: (0.05, 0.035, 0.025, 1),
                mainBlob: (1.0, 0.72, 0.38, 1), mainRadius: 0.13,
                secondaryBlob: (0.45, 0.55, 0.92, 0.5), secondaryRadius: 0.09
            )
        }
    }
}

struct RoomLightMoodValues {
    var exposureOffset: CGFloat
    var keyIntensity: CGFloat
    var keyColor: (red: CGFloat, green: CGFloat, blue: CGFloat)
    var fillIntensity: CGFloat
    var fillColor: (red: CGFloat, green: CGFloat, blue: CGFloat)
    var environmentIntensity: CGFloat
    var contrast: CGFloat
    var saturation: CGFloat
    var vignettingIntensity: CGFloat
    var vignettingPower: CGFloat
    var whiteBalanceTemperature: CGFloat
    var bloomIntensity: CGFloat
    var grainIntensity: CGFloat

    func lerped(towards other: RoomLightMoodValues, by t: CGFloat) -> RoomLightMoodValues {
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        func lerpColor(
            _ a: (red: CGFloat, green: CGFloat, blue: CGFloat),
            _ b: (red: CGFloat, green: CGFloat, blue: CGFloat)
        ) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
            (lerp(a.red, b.red), lerp(a.green, b.green), lerp(a.blue, b.blue))
        }
        return RoomLightMoodValues(
            exposureOffset: lerp(exposureOffset, other.exposureOffset),
            keyIntensity: lerp(keyIntensity, other.keyIntensity),
            keyColor: lerpColor(keyColor, other.keyColor),
            fillIntensity: lerp(fillIntensity, other.fillIntensity),
            fillColor: lerpColor(fillColor, other.fillColor),
            environmentIntensity: lerp(environmentIntensity, other.environmentIntensity),
            contrast: lerp(contrast, other.contrast),
            saturation: lerp(saturation, other.saturation),
            vignettingIntensity: lerp(vignettingIntensity, other.vignettingIntensity),
            vignettingPower: lerp(vignettingPower, other.vignettingPower),
            whiteBalanceTemperature: lerp(whiteBalanceTemperature, other.whiteBalanceTemperature),
            bloomIntensity: lerp(bloomIntensity, other.bloomIntensity),
            grainIntensity: lerp(grainIntensity, other.grainIntensity)
        )
    }
}

// MARK: - Environment palettes

struct RoomPaletteColor: Equatable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    var cgColor: CGColor { CGColor(red: red, green: green, blue: blue, alpha: alpha) }

    func lerped(towards other: RoomPaletteColor, by t: CGFloat) -> RoomPaletteColor {
        RoomPaletteColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }
}

/// Colors for the painted IBL gradient (see RoomEnvironment).
struct RoomEnvironmentPalette: Equatable {
    var top: RoomPaletteColor
    var upper: RoomPaletteColor
    var lower: RoomPaletteColor
    var floor: RoomPaletteColor
    var mainBlob: RoomPaletteColor
    var mainRadius: CGFloat
    var secondaryBlob: RoomPaletteColor
    var secondaryRadius: CGFloat

    init(
        top: (CGFloat, CGFloat, CGFloat, CGFloat),
        upper: (CGFloat, CGFloat, CGFloat, CGFloat),
        lower: (CGFloat, CGFloat, CGFloat, CGFloat),
        floor: (CGFloat, CGFloat, CGFloat, CGFloat),
        mainBlob: (CGFloat, CGFloat, CGFloat, CGFloat),
        mainRadius: CGFloat,
        secondaryBlob: (CGFloat, CGFloat, CGFloat, CGFloat),
        secondaryRadius: CGFloat
    ) {
        func color(_ c: (CGFloat, CGFloat, CGFloat, CGFloat)) -> RoomPaletteColor {
            RoomPaletteColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        }
        self.top = color(top)
        self.upper = color(upper)
        self.lower = color(lower)
        self.floor = color(floor)
        self.mainBlob = color(mainBlob)
        self.mainRadius = mainRadius
        self.secondaryBlob = color(secondaryBlob)
        self.secondaryRadius = secondaryRadius
    }

    init(
        top: RoomPaletteColor,
        upper: RoomPaletteColor,
        lower: RoomPaletteColor,
        floor: RoomPaletteColor,
        mainBlob: RoomPaletteColor,
        mainRadius: CGFloat,
        secondaryBlob: RoomPaletteColor,
        secondaryRadius: CGFloat
    ) {
        self.top = top
        self.upper = upper
        self.lower = lower
        self.floor = floor
        self.mainBlob = mainBlob
        self.mainRadius = mainRadius
        self.secondaryBlob = secondaryBlob
        self.secondaryRadius = secondaryRadius
    }

    func lerped(towards other: RoomEnvironmentPalette, by t: CGFloat) -> RoomEnvironmentPalette {
        RoomEnvironmentPalette(
            top: top.lerped(towards: other.top, by: t),
            upper: upper.lerped(towards: other.upper, by: t),
            lower: lower.lerped(towards: other.lower, by: t),
            floor: floor.lerped(towards: other.floor, by: t),
            mainBlob: mainBlob.lerped(towards: other.mainBlob, by: t),
            mainRadius: mainRadius + (other.mainRadius - mainRadius) * t,
            secondaryBlob: secondaryBlob.lerped(towards: other.secondaryBlob, by: t),
            secondaryRadius: secondaryRadius + (other.secondaryRadius - secondaryRadius) * t
        )
    }

    /// Repaint gate: a 2% drift in a smooth gradient is imperceptible,
    /// and skipping the repaint skips the PMREM re-convolution too.
    func isClose(to other: RoomEnvironmentPalette, tolerance: CGFloat = 0.02) -> Bool {
        func close(_ a: RoomPaletteColor, _ b: RoomPaletteColor) -> Bool {
            abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance
                && abs(a.blue - b.blue) <= tolerance && abs(a.alpha - b.alpha) <= tolerance
        }
        return close(top, other.top) && close(upper, other.upper) && close(lower, other.lower)
            && close(floor, other.floor) && close(mainBlob, other.mainBlob)
            && close(secondaryBlob, other.secondaryBlob)
            && abs(mainRadius - other.mainRadius) <= tolerance
            && abs(secondaryRadius - other.secondaryRadius) <= tolerance
    }
}

// MARK: - Time of day

/// Continuous lighting from the device clock. Anchors sit every
/// three hours and blend (smoothstep) between neighbours:
///
///   00:00 night · 03:00 cool · 06:00 warm · 09:00 slightly warm
///   12:00 neutral · 15:00 slightly warm · 18:00 warm · 21:00 cool
///
/// so midnight is darkest, noon is neutral, and dawn/dusk share the
/// warm lamplight while late evening / deep night run cool.
enum RoomTimeOfDay {
    private static let stops: [(hour: Double, mood: RoomLightMood)] = [
        (0.00, .night),
        (3.00, .cool),
        (6.00, .warm),
        (9.00, .slightlyWarm),
        (12.00, .neutral),
        (15.00, .slightlyWarm),
        (18.00, .warm),
        (21.00, .cool),
        (24.00, .night),
    ]

    static func blend(atHour hour: Double) -> (values: RoomLightMoodValues, palette: RoomEnvironmentPalette) {
        var h = hour.truncatingRemainder(dividingBy: 24)
        if h < 0 { h += 24 }
        for i in 0 ..< stops.count - 1 {
            let a = stops[i]
            let b = stops[i + 1]
            if h >= a.hour && h < b.hour {
                let raw = (h - a.hour) / (b.hour - a.hour)
                let t = CGFloat(raw * raw * (3 - 2 * raw))
                return (
                    values: a.mood.values.lerped(towards: b.mood.values, by: t),
                    palette: a.mood.palette.lerped(towards: b.mood.palette, by: t)
                )
            }
        }
        return (stops[0].mood.values, stops[0].mood.palette)
    }

    static func currentHour(_ date: Date = Date()) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
    }
}

// MARK: - Render configuration

struct RoomRenderConfig: Equatable {
    /// DEBUG master switch: true = custom rig/post below;
    /// false = SceneKit default lighting, post neutralised.
    var useCustomLighting = true
    /// One-time material touch-ups (see RoomMaterialRefinement).
    var materialRefinement = true

    // Camera post (SCNCamera). Exposure adaptation stays off: the
    // histogram can visibly hunt between bright kitchen/dark bedroom.
    var wantsHDR = true
    var lightMood: RoomLightMood = .warm
    var exposureOffset: CGFloat = 1.80
    var whitePoint: CGFloat = 1.0

    var antialiasing: RoomAntialiasing = .msaa4

    var bloom = true
    var bloomThreshold: CGFloat = 2.2
    var bloomIntensity: CGFloat = 1.00
    var bloomBlurRadius: CGFloat = 4
    var bloomIterationCount = 1

    var ambientOcclusion = true
    var ssaoIntensity: CGFloat = 1.0
    var ssaoRadius: CGFloat = 0.8

    var reflections = true
    var environmentIntensity: CGFloat = 0.25
    var environmentPalette: RoomEnvironmentPalette = RoomLightMood.warm.palette

    var filmGrain = true
    var grainIntensity: CGFloat = 0.12
    var grade = true
    var contrast: CGFloat = 0.40
    var saturation: CGFloat = 1.00
    var vignettingIntensity: CGFloat = 0.60
    var vignettingPower: CGFloat = 1.25
    var whiteBalanceTemperature: CGFloat = 0.30

    var motionBlur = true
    var motionBlurIntensity: CGFloat = 0.3

    var shadows = true
    var shadowMapSize: CGFloat = 2048
    var shadowRadius: CGFloat = 5

    var angledLights = true
    var keyIntensity: CGFloat = 400
    var fillIntensity: CGFloat = 0
    var keyColor: CGColor = CGColor(red: 1.0, green: 0.74, blue: 0.42, alpha: 1)
    var fillColor: CGColor = CGColor(red: 0.42, green: 0.58, blue: 0.95, alpha: 1)

    var emissiveLights = true

    mutating func applyMood(_ mood: RoomLightMood) {
        lightMood = mood
        applyValues(mood.values, palette: mood.palette)
    }

    mutating func applyValues(_ v: RoomLightMoodValues, palette: RoomEnvironmentPalette) {
        exposureOffset = v.exposureOffset
        keyIntensity = v.keyIntensity
        keyColor = CGColor(red: v.keyColor.red, green: v.keyColor.green, blue: v.keyColor.blue, alpha: 1)
        fillIntensity = v.fillIntensity
        fillColor = CGColor(red: v.fillColor.red, green: v.fillColor.green, blue: v.fillColor.blue, alpha: 1)
        environmentIntensity = v.environmentIntensity
        environmentPalette = palette
        contrast = v.contrast
        saturation = v.saturation
        vignettingIntensity = v.vignettingIntensity
        vignettingPower = v.vignettingPower
        whiteBalanceTemperature = v.whiteBalanceTemperature
        bloomIntensity = v.bloomIntensity
        grainIntensity = v.grainIntensity
    }

    mutating func applyTimeOfDay(hour: Double) {
        let blend = RoomTimeOfDay.blend(atHour: hour)
        applyValues(blend.values, palette: blend.palette)
    }
}

// MARK: - Lighting rig

enum RoomLightingRig {
    struct Nodes {
        let key: SCNNode
        let fill: SCNNode
        let ambient: SCNNode
        var all: [SCNNode] { [key, fill, ambient] }
    }

    static func makeNodes() -> Nodes {
        // Warm key, high front-right (lamplight). The only caster.
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.color = CGColor(red: 1.0, green: 0.80, blue: 0.54, alpha: 1)
        keyLight.shadowMode = .forward
        keyLight.shadowCascadeCount = 1
        // Alpha pinned at 1: shadow strength never varies with wall
        // visibility (walls cast shown, fading, or hidden).
        keyLight.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let key = SCNNode()
        key.name = "RoomKeyLight"
        key.light = keyLight
        key.position = SCNVector3(28, 38, 22)
        key.look(at: SCNVector3(-8, 0, -2))

        // Cool dusk fill, low back-left. Never casts.
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.color = CGColor(red: 0.50, green: 0.64, blue: 0.98, alpha: 1)
        let fill = SCNNode()
        fill.name = "RoomFillLight"
        fill.light = fillLight
        fill.position = SCNVector3(-30, 14, -24)
        fill.look(at: SCNVector3(-8, 0, -2))

        // Fallback only, for rig-off + env-off combinations.
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.color = CGColor(gray: 1, alpha: 1)
        let ambient = SCNNode()
        ambient.name = "RoomAmbientFallback"
        ambient.light = ambientLight

        return Nodes(key: key, fill: fill, ambient: ambient)
    }

    // MARK: Emissive fixtures

    /// One shadowless omni at an emissive bulb mesh. `visibilityScale`
    /// (min target opacity along the bulb's ancestor chain) makes the
    /// lamp fade with its room/wall instead of shining from hidden geometry.
    struct EmissiveLight {
        let node: SCNNode
        let source: SCNNode
        let baseIntensity: CGFloat
        var visibilityScale: CGFloat = 1
        /// Visibility-entry indices along `source`'s ancestor chain,
        /// resolved once after entries are built.
        var entryIndices: [Int] = []
    }

    private static let emissiveBaseIntensity: CGFloat = 350
    private static let emissiveAttenuationStart: CGFloat = 2
    private static let emissiveAttenuationEnd: CGFloat = 15
    private static let emissiveLuminanceThreshold: CGFloat = 0.2

    // Each omni illuminates only its own room (omnis cast no shadows,
    // so nothing else stops spill through walls). Doors belong to the
    // room they lead into.
    private static let roomCategoryBits: [String: Int] = [
        "Livingroom": 1 << 0,
        "Bedroom": 1 << 1,
        "Kitchen": 1 << 2,
        "Bedroom_Door": 1 << 1,
        "Kitchen_Door": 1 << 2,
    ]

    /// Attaches one omni per strongly emissive bulb mesh (7 in the
    /// current model), colored by its emission.
    static func addEmissiveLights(in root: SCNNode) -> [EmissiveLight] {
        var bulbs: [(node: SCNNode, roomBit: Int?)] = []
        func collect(_ node: SCNNode, roomBit: Int?) {
            let bit = node.name.flatMap { roomCategoryBits[$0] } ?? roomBit
            if let bit { node.categoryBitMask = bit }
            if let geometry = node.geometry,
               geometry.materials.contains(where: { emissionColor(of: $0) != nil }) {
                bulbs.append((node, bit))
            }
            for child in node.childNodes { collect(child, roomBit: bit) }
        }
        collect(root, roomBit: nil)

        var lights: [EmissiveLight] = []
        for bulb in bulbs {
            guard let geometry = bulb.node.geometry,
                  let emission = geometry.materials.compactMap({ emissionColor(of: $0) })
                      .max(by: { $0.strength < $1.strength })
            else { continue }
            let light = SCNLight()
            light.type = .omni
            light.color = CGColor(red: emission.red, green: emission.green, blue: emission.blue, alpha: 1)
            light.castsShadow = false
            light.attenuationStartDistance = emissiveAttenuationStart
            light.attenuationEndDistance = emissiveAttenuationEnd
            if let bit = bulb.roomBit { light.categoryBitMask = bit }
            let node = SCNNode()
            node.name = "RoomEmissiveLight"
            node.light = light
            node.position = bulb.node.boundingSphere.center
            bulb.node.addChildNode(node)
            let base = emissiveBaseIntensity * min(emission.strength, 1.5)
            light.intensity = base
            lights.append(EmissiveLight(node: node, source: bulb.node, baseIntensity: base))
        }
        return lights
    }

    private static func emissionColor(
        of material: SCNMaterial
    ) -> (red: CGFloat, green: CGFloat, blue: CGFloat, strength: CGFloat)? {
        var best: (red: CGFloat, green: CGFloat, blue: CGFloat, strength: CGFloat)?
        for property in [material.emission, material.selfIllumination] {
            guard let components = srgbComponents(of: property.contents) else { continue }
            let luminance = 0.2126 * components.red + 0.7152 * components.green + 0.0722 * components.blue
            let strength = luminance * property.intensity
            guard strength > emissiveLuminanceThreshold else { continue }
            if let current = best, strength <= current.strength { continue }
            best = (components.red, components.green, components.blue, strength)
        }
        return best
    }

    private static func srgbComponents(
        of contents: Any?
    ) -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        guard let contents else { return nil }
        var cgColor: CGColor?
        if CFGetTypeID(contents as CFTypeRef) == CGColor.typeID {
            // Type verified via CFGetTypeID — safe to bridge without a force cast.
            cgColor = unsafeDowncast(contents as AnyObject, to: CGColor.self)
        }
        #if canImport(UIKit)
        if cgColor == nil, let color = contents as? UIColor {
            cgColor = color.cgColor
        }
        #endif
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        if cgColor == nil, let color = contents as? NSColor {
            cgColor = color.cgColor
        }
        #endif
        guard let cgColor,
              let converted = cgColor.converted(
                  to: CGColorSpaceCreateDeviceRGB(), intent: .perceptual, options: nil),
              let components = converted.components
        else { return nil }
        if components.count >= 3 {
            return (components[0], components[1], components[2])
        }
        if components.count >= 1 {
            return (components[0], components[0], components[0])
        }
        return nil
    }
}

// MARK: - Applying a configuration

enum RoomRenderer {
    static func applyCamera(_ config: RoomRenderConfig, camera: SCNCamera) {
        camera.wantsHDR = config.wantsHDR
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = config.exposureOffset
        camera.whitePoint = config.whitePoint

        camera.bloomThreshold = config.bloomThreshold
        camera.bloomIntensity = config.bloom ? config.bloomIntensity : 0
        camera.bloomBlurRadius = config.bloomBlurRadius
        camera.bloomIterationCount = config.bloomIterationCount

        camera.screenSpaceAmbientOcclusionIntensity = config.ambientOcclusion ? config.ssaoIntensity : 0
        camera.screenSpaceAmbientOcclusionRadius = config.ssaoRadius
        camera.screenSpaceAmbientOcclusionBias = 0.02
        camera.screenSpaceAmbientOcclusionDepthThreshold = 0.35
        camera.screenSpaceAmbientOcclusionNormalThreshold = 0.35

        camera.grainIntensity = config.filmGrain ? config.grainIntensity : 0
        camera.grainScale = 1
        camera.grainIsColored = false

        // Grade rides the HDR pass, so HDR off means grade off.
        let gradeOn = config.grade && config.wantsHDR
        camera.contrast = gradeOn ? config.contrast : 0
        camera.saturation = gradeOn ? config.saturation : 1
        camera.vignettingIntensity = gradeOn ? config.vignettingIntensity : 0
        camera.vignettingPower = gradeOn ? config.vignettingPower : 0
        camera.whiteBalanceTemperature = gradeOn ? config.whiteBalanceTemperature : 0
        camera.whiteBalanceTint = 0

        camera.motionBlurIntensity = config.motionBlur ? config.motionBlurIntensity : 0
    }

    /// SceneKit-default look: every post effect off.
    static func applyDefaultCamera(_ camera: SCNCamera) {
        camera.wantsHDR = false
        camera.bloomIntensity = 0
        camera.screenSpaceAmbientOcclusionIntensity = 0
        camera.grainIntensity = 0
        camera.contrast = 0
        camera.saturation = 1
        camera.vignettingIntensity = 0
        camera.vignettingPower = 0
        camera.whiteBalanceTemperature = 0
        camera.whiteBalanceTint = 0
        camera.motionBlurIntensity = 0
    }

    static func applyLights(_ config: RoomRenderConfig, rig: RoomLightingRig.Nodes) {
        let rigOn = config.angledLights

        rig.key.light?.color = config.keyColor
        rig.key.light?.intensity = rigOn ? config.keyIntensity : 0
        rig.key.light?.castsShadow = rigOn && config.shadows
        // Only assign when the size actually changes: re-assigning the
        // same 2048² size on every time-of-day apply risks SceneKit
        // reallocating the shadow-map render target mid-scrub.
        let shadowSize = CGSize(width: config.shadowMapSize, height: config.shadowMapSize)
        if rig.key.light?.shadowMapSize != shadowSize {
            rig.key.light?.shadowMapSize = shadowSize
        }
        if rig.key.light?.shadowRadius != config.shadowRadius {
            rig.key.light?.shadowRadius = config.shadowRadius
        }
        rig.key.light?.shadowBias = 0.8

        rig.fill.light?.color = config.fillColor
        rig.fill.light?.intensity = rigOn ? config.fillIntensity : 0
        rig.fill.light?.castsShadow = false

        // Ambient only fills the gap when rig and env are both off.
        rig.ambient.light?.intensity = (rigOn || config.reflections) ? 0 : 1500
    }
}

// MARK: - Environment image

enum RoomEnvironment {
    /// Tiny 256×128 lat/long gradient: bright window lobe, cool
    /// secondary lobe, horizon band, dark floor. Repainting is gated
    /// on palette drift by the caller, so the time-of-day blend pays
    /// the re-convolution only every few minutes.
    static func makeImage(palette: RoomEnvironmentPalette) -> CGImage? {
        let width: CGFloat = 256
        let height: CGFloat = 128
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: Int(width),
            height: Int(height),
            bitsPerComponent: 8,
            bytesPerRow: Int(width) * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        guard let sky = CGGradient(
            colorsSpace: colorSpace,
            colors: [palette.top.cgColor, palette.upper.cgColor,
                     palette.lower.cgColor, palette.floor.cgColor] as CFArray,
            locations: [0, 0.42, 0.62, 1]
        ) else {
            return context.makeImage()
        }
        context.drawLinearGradient(
            sky,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: 0, y: 0),
            options: []
        )

        func blob(center: CGPoint, radius: CGFloat, color: CGColor) {
            guard let transparent = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0]),
                  let gradient = CGGradient(
                      colorsSpace: colorSpace,
                      colors: [color, transparent] as CFArray,
                      locations: [0, 1]
                  ) else { return }
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: []
            )
        }

        blob(center: CGPoint(x: width * 0.30, y: height * 0.58),
             radius: width * palette.mainRadius, color: palette.mainBlob.cgColor)
        blob(center: CGPoint(x: width * 0.78, y: height * 0.55),
             radius: width * palette.secondaryRadius, color: palette.secondaryBlob.cgColor)

        return context.makeImage()
    }
}

// MARK: - Material refinement

enum RoomMaterialRefinement {
    /// A textured material's authored values, captured once at load
    /// so the DEBUG toggle can restore them exactly.
    struct Record {
        let material: SCNMaterial
        let isFloor: Bool
        let roughness: Any?
        let metalness: Any?
        let anisotropy: CGFloat
    }

    /// Captures every textured material (floors flagged by ancestor
    /// or material name). Pure read; apply separately.
    static func snapshot(in root: SCNNode) -> [ObjectIdentifier: Record] {
        var records: [ObjectIdentifier: Record] = [:]
        collect(node: root, records: &records, inFloor: false)
        return records
    }

    private static func collect(
        node: SCNNode,
        records: inout [ObjectIdentifier: Record],
        inFloor: Bool
    ) {
        let isFloor = inFloor || (node.name?.lowercased().contains("floor") ?? false)
        if let geometry = node.geometry {
            for material in geometry.materials
            where records[ObjectIdentifier(material)] == nil {
                guard material.diffuse.contents != nil, isTextured(material) else { continue }
                let floorMaterial = isFloor
                    || (material.name?.lowercased().contains("floor") ?? false)
                records[ObjectIdentifier(material)] = Record(
                    material: material,
                    isFloor: floorMaterial,
                    roughness: material.roughness.contents,
                    metalness: material.metalness.contents,
                    anisotropy: material.diffuse.maxAnisotropy
                )
            }
        }
        for child in node.childNodes {
            collect(node: child, records: &records, inFloor: isFloor)
        }
    }

    /// Refined: floors fully matte (authored values include a mirror
    /// floor whose specular swirls against the camera while dragging),
    /// other textured surfaces satin 0.48, 4× anisotropy. Unrefined:
    /// authored values restored verbatim.
    static func apply(_ snapshot: [ObjectIdentifier: Record], refined: Bool) {
        for record in snapshot.values {
            let material = record.material
            if refined {
                if record.isFloor {
                    material.roughness.contents = NSNumber(value: 1.0)
                    material.metalness.contents = NSNumber(value: 0)
                } else {
                    material.roughness.contents = NSNumber(value: 0.48)
                }
                material.diffuse.maxAnisotropy = 4
            } else {
                material.roughness.contents = record.roughness
                material.metalness.contents = record.metalness
                material.diffuse.maxAnisotropy = record.anisotropy
            }
        }
    }

    static func isTextured(_ material: SCNMaterial) -> Bool {
        guard let contents = material.diffuse.contents else { return false }
        // Material slots hold either a color or image data. USDZ
        // textures surface as file URLs on macOS (decoded images
        // elsewhere), so both must count.
        let typeID = CFGetTypeID(contents as CFTypeRef)
        if typeID == CGImage.typeID || typeID == CFDataGetTypeID() { return true }
        if contents is NSData || contents is NSURL { return true }
        #if canImport(UIKit)
        if contents is UIImage { return true }
        #endif
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        if contents is NSImage { return true }
        #endif
        return false
    }
}

// MARK: - Camera presets & directions (shared with RoomHarness)

enum RoomNode {
    static let livingroom = "Livingroom"
    static let bedroom = "Bedroom"
    static let kitchen = "Kitchen"
    static let kitchenDoor = "Kitchen_Door"
    static let bedroomDoor = "Bedroom_Door"

    static let all: Set<String> = [livingroom, bedroom, kitchen, kitchenDoor, bedroomDoor]
}

struct CameraConfig {
    let position: SCNVector3
    let euler: SCNVector3
    let orthographicScale: Double
    let visibleNodes: Set<String>
    let walls: [WallSide: WallConfig]?
}

enum WallSide: Int, CaseIterable {
    case n, s, e, w
}

struct WallConfig { let nodeNames: [String] }

enum RoomDirection: String {
    case ne = "NE"
    case se = "SE"
    case sw = "SW"
    case nw = "NW"

    private static let corners: [RoomDirection] = [.ne, .se, .sw, .nw]

    var wallSides: [WallSide] {
        switch self {
        case .ne: return [.n, .e]
        case .nw: return [.n, .w]
        case .se: return [.s, .e]
        case .sw: return [.s, .w]
        }
    }

    static func from(euler: SCNVector3) -> RoomDirection {
        let node = SCNNode()
        node.eulerAngles = euler
        let up = node.convertVector(SCNVector3(0, 1, 0), to: nil)
        let angle = Float(atan2(CGFloat(-up.x), CGFloat(-up.y)))
        let shifted = (angle - Float.pi / 4) / (Float.pi / 2)
        let raw = Int(round(shifted))
        let index = ((raw % 4) + 4) % 4
        return corners[index]
    }

    /// Continuous per-side hide weights [n, s, e, w] (0 = shown,
    /// 1 = fully hidden) for the exact bearing, interpolating
    /// between adjacent corner states with a 15% plateau near each
    /// corner. E.g. due north: N = 1, E and W each 0.5.
    static func sideWeights(euler: SCNVector3, using node: SCNNode) -> [Double] {
        node.eulerAngles = euler
        let up = node.convertVector(SCNVector3(0, 1, 0), to: nil)
        let angle = Float(atan2(CGFloat(-up.x), CGFloat(-up.y)))
        let phase = (angle - Float.pi / 4) / (Float.pi / 2)
        let segment = Int(floor(phase))
        let index = ((segment % 4) + 4) % 4
        var fraction = Double(phase - Float(segment))
        fraction = min(1, max(0, (fraction - 0.15) / 0.70))
        var weights = [Double](repeating: 0, count: 4)
        for side in WallSide.allCases {
            let start: Double = corners[index].wallSides.contains(side) ? 1 : 0
            let end: Double = corners[(index + 1) % 4].wallSides.contains(side) ? 1 : 0
            weights[side.rawValue] = start + (end - start) * fraction
        }
        return weights
    }
}

enum RoomPresets {
    static let all: [CameraConfig] = [
        // Overview: whole house, no wall fading.
        CameraConfig(
            position: SCNVector3(-8.5, 14.5, 40),
            euler: SCNVector3(0, 0, 0),
            orthographicScale: 60,
            visibleNodes: RoomNode.all,
            walls: nil
        ),
        // Livingroom
        CameraConfig(
            position: SCNVector3(0, 0, 0),
            euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
            orthographicScale: 50,
            visibleNodes: [RoomNode.livingroom, RoomNode.kitchenDoor, RoomNode.bedroomDoor],
            walls: [
                .n: WallConfig(nodeNames: ["Livingroom_Wall_N", "Livingroom_DisplayShelf", "Bedroom_Door", "Livingroom_WallLight_1"]),
                .s: WallConfig(nodeNames: ["Livingroom_Wall_S", "Livingroom_MainDoor", "Livingroom_Clock", "Livingroom_WallLight_2", "Livingroom_WallLight_3"]),
                .e: WallConfig(nodeNames: ["Livingroom_Wall_E", "Livingroom_Window", "Livingroom_TV"]),
                .w: WallConfig(nodeNames: ["Livingroom_Wall_W", "Livingroom_WallMask", "Kitchen_Door"]),
            ]
        ),
        // Bedroom
        CameraConfig(
            position: SCNVector3(0, 29, 0),
            euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
            orthographicScale: 50,
            visibleNodes: [RoomNode.bedroom, RoomNode.bedroomDoor],
            walls: [
                .n: WallConfig(nodeNames: ["Bedroom_Wall_N", "Bedroom_Mirror", "Bedroom_SillWindow"]),
                .s: WallConfig(nodeNames: ["Bedroom_Wall_S", "Bedroom_Door", "Bedroom_TargetBoard"]),
                .e: WallConfig(nodeNames: ["Bedroom_Wall_E"]),
                .w: WallConfig(nodeNames: ["Bedroom_Wall_W", "Bedroom_DeskWindow", "Bedroom_Painting"]),
            ]
        ),
        // Kitchen
        CameraConfig(
            position: SCNVector3(-23, 10, 0),
            euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
            orthographicScale: 30,
            visibleNodes: [RoomNode.kitchen, RoomNode.kitchenDoor],
            walls: [
                .n: WallConfig(nodeNames: ["Kitchen_Wall_N", "Kitchen_Cabinets"]),
                .s: WallConfig(nodeNames: ["Kitchen_Wall_S", "Kitchen_Window"]),
                .e: WallConfig(nodeNames: ["Kitchen_Wall_E", "Kitchen_Fridge", "Kitchen_Door", "Kitchen_WallLight"]),
                .w: WallConfig(nodeNames: ["Kitchen_Wall_W", "Kitchen_Chimney"]),
            ]
        ),
    ]
}
