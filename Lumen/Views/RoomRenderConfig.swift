import CoreGraphics
import SceneKit

// MARK: - Room render configuration
//
// Every visual feature below maps 1:1 onto a built-in SceneKit option
// (SCNCamera HDR/bloom/grain/SSAO, SCNLight, SCNScene.lightingEnvironment,
// SCNView.antialiasingMode). No custom shaders, no SCNTechnique passes.
//
// Why this is cheap even with "everything on":
// SceneKitView keeps `rendersContinuously = false`, so the renderer only
// draws when something actually changes (preset move, drag, wall fade).
// All post-processing cost is paid per drawn frame during those brief
// animations; a static room costs effectively nothing per second.
// The rig below is 2 directional lights + image-based lighting
// (one env sample per fragment) and exactly ONE shadow-casting light.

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

/// Lighting mood presets, from deepest night to warm lamplight. Each
/// mood drives the full look — key/fill colors and intensities,
/// environment palette and intensity, exposure, and the cinematic
/// grade — so one picker re-lights the whole house coherently.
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
                exposureOffset: 1.9,
                keyIntensity: 550, keyColor: (0.55, 0.68, 1.0),
                fillIntensity: 110, fillColor: (0.35, 0.50, 0.95),
                environmentIntensity: 0.12,
                contrast: 0.26, saturation: 0.85,
                vignettingIntensity: 0.65, vignettingPower: 1.3,
                whiteBalanceTemperature: -0.18,
                bloomIntensity: 0.60, grainIntensity: 0.14
            )
        case .cool:
            RoomLightMoodValues(
                exposureOffset: 2.7,
                keyIntensity: 1150, keyColor: (0.82, 0.90, 1.0),
                fillIntensity: 380, fillColor: (0.62, 0.74, 1.0),
                environmentIntensity: 0.40,
                contrast: 0.10, saturation: 1.02,
                vignettingIntensity: 0.35, vignettingPower: 1.1,
                whiteBalanceTemperature: -0.12,
                bloomIntensity: 0.35, grainIntensity: 0.08
            )
        case .neutral:
            RoomLightMoodValues(
                exposureOffset: 2.85,
                keyIntensity: 1150, keyColor: (1.0, 0.93, 0.85),
                fillIntensity: 300, fillColor: (0.75, 0.82, 1.0),
                environmentIntensity: 0.38,
                contrast: 0.10, saturation: 1.03,
                vignettingIntensity: 0.38, vignettingPower: 1.1,
                whiteBalanceTemperature: 0,
                bloomIntensity: 0.35, grainIntensity: 0.10
            )
        case .slightlyWarm:
            RoomLightMoodValues(
                exposureOffset: 2.7,
                keyIntensity: 1100, keyColor: (1.0, 0.88, 0.70),
                fillIntensity: 260, fillColor: (0.58, 0.70, 1.0),
                environmentIntensity: 0.33,
                contrast: 0.14, saturation: 1.0,
                vignettingIntensity: 0.44, vignettingPower: 1.15,
                whiteBalanceTemperature: 0.04,
                bloomIntensity: 0.40, grainIntensity: 0.11
            )
        case .warm:
            RoomLightMoodValues(
                exposureOffset: 2.55,
                keyIntensity: 1050, keyColor: (1.0, 0.80, 0.54),
                fillIntensity: 220, fillColor: (0.50, 0.64, 0.98),
                environmentIntensity: 0.28,
                contrast: 0.18, saturation: 0.98,
                vignettingIntensity: 0.50, vignettingPower: 1.2,
                whiteBalanceTemperature: 0.08,
                bloomIntensity: 0.45, grainIntensity: 0.12
            )
        }
    }

    /// The painted IBL gradient palette for this mood (see
    /// RoomEnvironment.makeImage). Palettes lerp alongside values in
    /// the time-of-day blend so ambient/reflections track the hour.
    var palette: RoomEnvironmentPalette {
        switch self {
        case .night:
            RoomEnvironmentPalette(
                top: RoomPaletteColor(red: 0.16, green: 0.22, blue: 0.40, alpha: 1),
                upper: RoomPaletteColor(red: 0.20, green: 0.28, blue: 0.48, alpha: 1),
                lower: RoomPaletteColor(red: 0.10, green: 0.13, blue: 0.22, alpha: 1),
                floor: RoomPaletteColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1),
                mainBlob: RoomPaletteColor(red: 0.55, green: 0.68, blue: 1.0, alpha: 1),
                mainRadius: 0.10,
                secondaryBlob: RoomPaletteColor(red: 0.35, green: 0.48, blue: 0.90, alpha: 0.5),
                secondaryRadius: 0.08
            )
        case .cool:
            RoomEnvironmentPalette(
                top: RoomPaletteColor(red: 0.82, green: 0.88, blue: 0.98, alpha: 1),
                upper: RoomPaletteColor(red: 0.84, green: 0.90, blue: 1.0, alpha: 1),
                lower: RoomPaletteColor(red: 0.55, green: 0.60, blue: 0.70, alpha: 1),
                floor: RoomPaletteColor(red: 0.22, green: 0.24, blue: 0.29, alpha: 1),
                mainBlob: RoomPaletteColor(red: 0.90, green: 0.96, blue: 1.0, alpha: 1),
                mainRadius: 0.18,
                secondaryBlob: RoomPaletteColor(red: 0.72, green: 0.83, blue: 1.0, alpha: 0.85),
                secondaryRadius: 0.13
            )
        case .neutral:
            RoomEnvironmentPalette(
                top: RoomPaletteColor(red: 0.98, green: 0.96, blue: 0.92, alpha: 1),
                upper: RoomPaletteColor(red: 0.96, green: 0.90, blue: 0.80, alpha: 1),
                lower: RoomPaletteColor(red: 0.55, green: 0.49, blue: 0.42, alpha: 1),
                floor: RoomPaletteColor(red: 0.18, green: 0.15, blue: 0.12, alpha: 1),
                mainBlob: RoomPaletteColor(red: 1.0, green: 0.97, blue: 0.90, alpha: 1),
                mainRadius: 0.17,
                secondaryBlob: RoomPaletteColor(red: 0.72, green: 0.83, blue: 1.0, alpha: 0.85),
                secondaryRadius: 0.12
            )
        case .slightlyWarm:
            RoomEnvironmentPalette(
                top: RoomPaletteColor(red: 0.85, green: 0.78, blue: 0.66, alpha: 1),
                upper: RoomPaletteColor(red: 0.84, green: 0.72, blue: 0.54, alpha: 1),
                lower: RoomPaletteColor(red: 0.45, green: 0.37, blue: 0.27, alpha: 1),
                floor: RoomPaletteColor(red: 0.14, green: 0.11, blue: 0.08, alpha: 1),
                mainBlob: RoomPaletteColor(red: 1.0, green: 0.92, blue: 0.72, alpha: 1),
                mainRadius: 0.16,
                secondaryBlob: RoomPaletteColor(red: 0.62, green: 0.76, blue: 1.0, alpha: 0.8),
                secondaryRadius: 0.11
            )
        case .warm:
            RoomEnvironmentPalette(
                top: RoomPaletteColor(red: 0.70, green: 0.62, blue: 0.54, alpha: 1),
                upper: RoomPaletteColor(red: 0.68, green: 0.52, blue: 0.36, alpha: 1),
                lower: RoomPaletteColor(red: 0.34, green: 0.27, blue: 0.21, alpha: 1),
                floor: RoomPaletteColor(red: 0.10, green: 0.08, blue: 0.06, alpha: 1),
                mainBlob: RoomPaletteColor(red: 1.0, green: 0.84, blue: 0.56, alpha: 1),
                mainRadius: 0.15,
                secondaryBlob: RoomPaletteColor(red: 0.52, green: 0.66, blue: 0.95, alpha: 0.7),
                secondaryRadius: 0.10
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

/// The painted IBL gradient's colors (see RoomEnvironment.makeImage).
/// Blended alongside the mood values so the environment tracks the
/// time of day too, not just the lights.
struct RoomEnvironmentPalette: Equatable {
    var top: RoomPaletteColor
    var upper: RoomPaletteColor
    var lower: RoomPaletteColor
    var floor: RoomPaletteColor
    var mainBlob: RoomPaletteColor
    var mainRadius: CGFloat
    var secondaryBlob: RoomPaletteColor
    var secondaryRadius: CGFloat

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

    /// Component-wise closeness for the blend: repainting the
    /// 256×128 env image only once the palette has drifted beyond
    /// this is imperceptible (it's a smooth gradient) and keeps the
    /// repaint + PMREM re-convolution off the per-tick path.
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

/// Continuous time-of-day lighting. Keyframes anchor the familiar
/// moments (deep night, sunrise/sunset gold, blue hour, neutral
/// afternoon); between anchors every value — exposure, light
/// colors/intensities, grade, and the IBL palette — is lerped with
/// smoothstep easing so the house breathes through the day instead
/// of snapping between moods. Adjacent equal anchors form plateaus.
enum RoomTimeOfDay {
    private static let stops: [(hour: Double, mood: RoomLightMood)] = [
        (0.00, .night),
        (4.50, .night),        // deep night plateau
        (6.00, .warm),         // sunrise
        (7.50, .warm),
        (9.00, .slightlyWarm),
        (10.00, .cool),        // fresh morning
        (11.00, .neutral),
        (16.00, .neutral),     // afternoon plateau
        (17.25, .slightlyWarm),
        (18.75, .warm),        // sunset
        (19.75, .slightlyWarm),
        (20.50, .cool),        // blue hour
        (22.00, .night),
        (24.00, .night),
    ]

    /// Blended values + palette for an hour of day (0–24, wraps).
    static func blend(atHour hour: Double) -> (values: RoomLightMoodValues, palette: RoomEnvironmentPalette) {
        var h = hour.truncatingRemainder(dividingBy: 24)
        if h < 0 { h += 24 }
        for i in 0..<(stops.count - 1) {
            let a = stops[i]
            let b = stops[i + 1]
            if h >= a.hour && h < b.hour {
                let raw = (h - a.hour) / (b.hour - a.hour)
                let t = CGFloat(raw * raw * (3 - 2 * raw)) // smoothstep
                return (
                    values: a.mood.values.lerped(towards: b.mood.values, by: t),
                    palette: a.mood.palette.lerped(towards: b.mood.palette, by: t)
                )
            }
        }
        return (stops[0].mood.values, stops[0].mood.palette)
    }

    /// Device-local fractional hour right now (0–24).
    static func currentHour(_ date: Date = Date()) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
    }
}

struct RoomRenderConfig: Equatable {
    // HDR tone mapping + grade (SCNCamera). Fixed exposure: the
    // adaptation histogram can visibly "hunt" while panning between
    // the bright kitchen and dark bedroom, so it stays off.
    var wantsHDR = true
    // Overall lighting mood (see RoomLightMood). Default is the warm
    // evening lamplight grade.
    var lightMood: RoomLightMood = .warm
    // Stored exposure, normally driven by lightMood via applyMood.
    var exposureOffset: CGFloat = 2.55
    var whitePoint: CGFloat = 1.0

    // MSAA (SCNView.antialiasingMode). Temporal/jitter AA are
    // deliberately not used: they need continuous frames to
    // accumulate and would smear during drags.
    var antialiasing: RoomAntialiasing = .msaa4

    // Bloom (SCNCamera). The USDZ "Light" material emits at 50×.
    // Threshold 2.2 keeps ordinary lit surfaces out of the bloom pass;
    // intensity 0.45 gives the emissive lamps a soft evening halo.
    var bloom = true
    var bloomThreshold: CGFloat = 2.2
    var bloomIntensity: CGFloat = 0.45
    var bloomBlurRadius: CGFloat = 4
    var bloomIterationCount = 1

    // Screen-space ambient occlusion (SCNCamera). Radius/bias are
    // in scene units, so ~0.7 is a tight contact shadow, not a blob.
    var ambientOcclusion = true
    var ssaoIntensity: CGFloat = 1.0
    var ssaoRadius: CGFloat = 0.8

    // Reflections + ambient fill from the environment map
    // (SCNScene.lightingEnvironment). This is what makes the
    // metallic mirror/TV/glass materials reflect anything at all.
    // A realtime radiance probe is never used: it re-renders the
    // scene into a cubemap every frame.
    var reflections = true
    var environmentIntensity: CGFloat = 0.28
    // Palette the env image is painted from (see RoomEnvironment).
    // Driven by lightMood / time-of-day blend; defaults to warm.
    var environmentPalette: RoomEnvironmentPalette = RoomLightMood.warm.palette

    // Film grain + cinematic grade (SCNCamera, same HDR post pass).
    var filmGrain = true
    var grainIntensity: CGFloat = 0.12
    var grade = true

    // Motion blur (SCNCamera). Only exists while the camera moves;
    // an idle frame has no velocity to blur.
    var motionBlur = true
    var motionBlurIntensity: CGFloat = 0.3

    // Shadows: ONE directional light casts (forward mode, 1 cascade).
    var shadows = true
    var shadowMapSize: CGFloat = 2048
    var shadowRadius: CGFloat = 5

    // Angled rig: warm key high front-right, cool fill low back-left.
    // Crossed warm/cool directionals are the whole cinematic trick.
    // Intensities are physical units (SCNLight.intensity for PBR
    // directionals is illuminance-scale): single digits are invisible
    // next to the env map. ~1050 models the room and casts readable
    // shadows; higher values clip surfaces facing the key.
    var angledLights = true
    var keyIntensity: CGFloat = 1050
    var fillIntensity: CGFloat = 220
    // Colors are driven by lightMood (see applyMood below); defaults
    // match the warm evening mood.
    var keyColor: CGColor = CGColor(red: 1.0, green: 0.80, blue: 0.54, alpha: 1)
    var fillColor: CGColor = CGColor(red: 0.50, green: 0.64, blue: 0.98, alpha: 1)

    // Cinematic grade values, driven by lightMood. Used only when
    // wantsHDR + grade are on.
    var contrast: CGFloat = 0.18
    var saturation: CGFloat = 0.98
    var vignettingIntensity: CGFloat = 0.50
    var vignettingPower: CGFloat = 1.2
    var whiteBalanceTemperature: CGFloat = 0.08

    /// Copies the selected mood's values into this config's individual
    /// fields so one picker re-lights everything (key/fill color &
    /// intensity, env intensity, exposure, grade). Call whenever the
    /// mood changes; the render pass reads these fields directly.
    mutating func applyMood(_ mood: RoomLightMood) {
        lightMood = mood
        applyValues(mood.values, palette: mood.palette)
    }

    /// Copies a blended value set + palette into the config fields.
    /// Used by both the discrete moods and the time-of-day blend.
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

    /// Continuous time-of-day lighting (see RoomTimeOfDay). Leaves
    /// `lightMood` untouched — it remains the last manually picked
    /// mood for the debug picker.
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
    }

    static func makeNodes() -> Nodes {
        // Tungsten-warm key, high front-right, aimed down into the
        // rooms — lamplight, not daylight.
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.color = CGColor(red: 1.0, green: 0.80, blue: 0.54, alpha: 1)
        keyLight.shadowMode = .forward
        keyLight.shadowCascadeCount = 1
        // Alpha is the graded shadow-strength lever (forward mode):
        // RoomView dips it to fade shadows with hiding walls, then restores.
        keyLight.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let key = SCNNode()
        key.name = "RoomKeyLight"
        key.light = keyLight
        key.position = SCNVector3(28, 38, 22)
        key.look(at: SCNVector3(-8, 0, -2))

        // Dusk-blue fill from low back-left (last light through the
        // windows). Never casts: second shadow maps are the most
        // expensive line item in the whole rig.
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.color = CGColor(red: 0.50, green: 0.64, blue: 0.98, alpha: 1)
        let fill = SCNNode()
        fill.name = "RoomFillLight"
        fill.light = fillLight
        fill.position = SCNVector3(-30, 14, -24)
        fill.look(at: SCNVector3(-8, 0, -2))

        // Only a fallback for combinations with no key light:
        // ambient-only lighting is flat, so it stays at 0 whenever
        // the key light or the environment map is doing the work.
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.color = CGColor(gray: 1, alpha: 1)
        let ambient = SCNNode()
        ambient.name = "RoomAmbientFallback"
        ambient.light = ambientLight

        return Nodes(key: key, fill: fill, ambient: ambient)
    }

    static func add(to scene: SCNScene) -> Nodes {
        let nodes = makeNodes()
        scene.rootNode.addChildNode(nodes.key)
        scene.rootNode.addChildNode(nodes.fill)
        scene.rootNode.addChildNode(nodes.ambient)
        return nodes
    }
}

// MARK: - Applying a configuration

enum RoomRenderer {
    static func apply(
        _ config: RoomRenderConfig,
        scene: SCNScene,
        camera: SCNCamera,
        rig: RoomLightingRig.Nodes,
        environmentImage: CGImage
    ) {
        applyCamera(config, camera: camera)
        applyLights(config, rig: rig)
        scene.lightingEnvironment.contents = config.reflections ? environmentImage : nil
        scene.lightingEnvironment.intensity = config.reflections ? config.environmentIntensity : 0
    }

    static func applyCamera(
        _ config: RoomRenderConfig,
        camera: SCNCamera
    ) {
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
        // Values come from the config's mood-driven fields (see
        // applyMood); gradeOn gates the pass so mood is irrelevant
        // when HDR is off.
        let gradeOn = config.grade && config.wantsHDR
        camera.contrast = gradeOn ? config.contrast : 0
        camera.saturation = gradeOn ? config.saturation : 1
        camera.vignettingIntensity = gradeOn ? config.vignettingIntensity : 0
        camera.vignettingPower = gradeOn ? config.vignettingPower : 0
        camera.whiteBalanceTemperature = gradeOn ? config.whiteBalanceTemperature : 0
        camera.whiteBalanceTint = 0

        camera.motionBlurIntensity = config.motionBlur ? config.motionBlurIntensity : 0
    }

    static func applyLights(_ config: RoomRenderConfig, rig: RoomLightingRig.Nodes) {
        let rigOn = config.angledLights

        rig.key.light?.color = config.keyColor
        rig.key.light?.intensity = rigOn ? config.keyIntensity : 0
        rig.key.light?.castsShadow = rigOn && config.shadows
        rig.key.light?.shadowMapSize = CGSize(
            width: config.shadowMapSize,
            height: config.shadowMapSize
        )
        rig.key.light?.shadowRadius = config.shadowRadius
        rig.key.light?.shadowBias = 0.8

        rig.fill.light?.color = config.fillColor
        rig.fill.light?.intensity = rigOn ? config.fillIntensity : 0
        rig.fill.light?.castsShadow = false

        // Ambient only fills the gaps the rig + env map leave: with
        // the angled lights off and reflections off it is the sole
        // light (physical units, like the directionals). Whenever
        // the rig or the env map is on, ambient stays 0 so toggling
        // the rig off visibly removes the modeled contrast.
        if rigOn || config.reflections {
            rig.ambient.light?.intensity = 0
        } else {
            rig.ambient.light?.intensity = 1500
        }
    }

    static func applyToView(_ config: RoomRenderConfig, view: SCNView) {
        view.antialiasingMode = config.antialiasing.scnMode
        view.autoenablesDefaultLighting = false
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = false
    }
}

// MARK: - Environment image

enum RoomEnvironment {
    /// Tiny 256×128 lat/long gradient painted with CoreGraphics: a
    /// bright "window" lobe, cool secondary lobe, horizon band, dark
    /// floor bounce — all from `palette`. SceneKit convolves this
    /// into a PMREM-style IBL mip chain on first use. Repainting is
    /// sub-millisecond; callers gate it on palette drift (see
    /// RoomEnvironmentPalette.isClose) so the time-of-day blend pays
    /// the re-convolution only every few minutes.
    static func makeImage(palette: RoomEnvironmentPalette) -> CGImage {
        let width: CGFloat = 256
        let height: CGFloat = 128
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: Int(width),
            height: Int(height),
            bitsPerComponent: 8,
            bytesPerRow: Int(width) * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Vertical gradient (CGContext y grows upward from the bottom
        // of the image data; SceneKit samples the top row as +Y).
        // Bands: [top, upper horizon, lower horizon, floor].
        let skyColors = [
            palette.top.cgColor, palette.upper.cgColor,
            palette.lower.cgColor, palette.floor.cgColor,
        ] as CFArray
        let sky = CGGradient(
            colorsSpace: colorSpace,
            colors: skyColors,
            locations: [0, 0.42, 0.62, 1]
        )!
        context.drawLinearGradient(
            sky,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: 0, y: 0),
            options: []
        )

        func blob(
            center: CGPoint,
            radius: CGFloat,
            color: CGColor
        ) {
            let transparent = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0])!
            let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [color, transparent] as CFArray,
                locations: [0, 1]
            )!
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: []
            )
        }

        // Main window/lamp glow (upper left of the map).
        blob(
            center: CGPoint(x: width * 0.30, y: height * 0.58),
            radius: width * palette.mainRadius,
            color: palette.mainBlob.cgColor
        )
        // Secondary window opposite.
        blob(
            center: CGPoint(x: width * 0.78, y: height * 0.55),
            radius: width * palette.secondaryRadius,
            color: palette.secondaryBlob.cgColor
        )

        return context.makeImage()!
    }
}

// MARK: - Material refinement

enum RoomMaterialRefinement {
    /// One-time PBR touch-ups that cost nothing at runtime:
    /// the USDZ floors/painting ship at roughness 1.0 (dead matte).
    /// Dropping textured surfaces to a satin 0.48 lets the key light
    /// and env map sheen across them like varnished wood, and 4×
    /// anisotropy keeps floor texture crisp at isometric angles.
    /// Untextured materials keep their authored USDZ values.
    static func refine(in root: SCNNode) {
        var seen = Set<ObjectIdentifier>()
        refine(node: root, seen: &seen)
    }

    private static func refine(node: SCNNode, seen: inout Set<ObjectIdentifier>) {
        if let geometry = node.geometry {
            for material in geometry.materials where seen.insert(ObjectIdentifier(material)).inserted {
                guard material.diffuse.contents != nil else { continue }
                guard isTextured(material) else { continue }
                material.roughness.contents = NSNumber(value: 0.48)
                material.diffuse.maxAnisotropy = 4
            }
        }
        for child in node.childNodes {
            refine(node: child, seen: &seen)
        }
    }

    static func isTextured(_ material: SCNMaterial) -> Bool {
        guard let contents = material.diffuse.contents else { return false }
        // Material slots hold either a color (untextured) or image data.
        let typeID = CFGetTypeID(contents as CFTypeRef)
        if typeID == CGImage.typeID || typeID == CFDataGetTypeID() { return true }
        if contents is NSData { return true }
        #if canImport(UIKit)
        if contents is UIImage { return true }
        #endif
        #if canImport(AppKit)
        if contents is NSImage { return true }
        #endif
        return false
    }
}
