import AppKit
import Foundation
import SceneKit

// RoomHarness — headless stills of the Room scene, lit and framed
// exactly like the app (same config file, same presets). Compiled
// together with Lumen/Views/RoomRenderConfig.swift:
//
//   swiftc -O Lumen/Views/RoomRenderConfig.swift RoomHarness/main.swift -o harness
//
// Usage (exactly one of MOOD / TIME):
//   MOOD=dark|cool|neutral|slightlywarm|warm|default \
//       ./harness <Room.usdz> <room> [room ...] <output.png>
//   TIME=1500 ./harness <Room.usdz> <room> [room ...] <output.png>
//
// Rooms: overview, bedroom, livingroom, kitchen.
// MOOD=default is pure SceneKit default lighting (no custom rig,
// post, environment, emissive lights, or material refinement).
// TIME is military HHMM (e.g. 1500, 0930) run through the app's
// time-of-day blend. One room writes output.png verbatim; several
// rooms write output-<room>.png each.

let usage = """
usage: MOOD=<dark|cool|neutral|slightlywarm|warm|default> ./harness <Room.usdz> <room> [room ...] <output.png>
       TIME=<HHMM> ./harness <Room.usdz> <room> [room ...] <output.png>
rooms: overview bedroom livingroom kitchen
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("harness: \(message)\n".utf8))
    exit(2)
}

// MARK: - Lighting selection (MOOD xor TIME)

enum Lighting {
    case mood(RoomLightMood)
    case time(hour: Double)
    case sceneKitDefault

    var label: String {
        switch self {
        case .mood(let mood): return mood.rawValue
        case .time(let hour): return String(format: "%.2fh", hour)
        case .sceneKitDefault: return "default"
        }
    }

    var custom: Bool {
        if case .sceneKitDefault = self { return false }
        return true
    }

    func makeConfig() -> RoomRenderConfig {
        var config = RoomRenderConfig()
        switch self {
        case .mood(let mood):
            config.applyMood(mood)
        case .time(let hour):
            config.applyTimeOfDay(hour: hour)
        case .sceneKitDefault:
            config.useCustomLighting = false
        }
        return config
    }
}

func parseLighting() -> Lighting {
    let env = ProcessInfo.processInfo.environment
    let moodRaw = env["MOOD"]?.trimmingCharacters(in: .whitespaces).lowercased()
    let timeRaw = env["TIME"]?.trimmingCharacters(in: .whitespaces)
    let hasMood = moodRaw?.isEmpty == false
    let hasTime = timeRaw?.isEmpty == false

    guard hasMood != hasTime else {
        fail("set exactly one of MOOD or TIME, not both/none\n\(usage)")
    }

    if let moodRaw {
        switch moodRaw {
        case "dark", "night": return .mood(.night)
        case "cool": return .mood(.cool)
        case "neutral": return .mood(.neutral)
        case "slightlywarm": return .mood(.slightlyWarm)
        case "warm": return .mood(.warm)
        case "default": return .sceneKitDefault
        default:
            fail("unknown MOOD '\(moodRaw)' (dark|cool|neutral|slightlywarm|warm|default)")
        }
    }

    let digits = timeRaw ?? ""
    guard !digits.isEmpty, digits.allSatisfy({ $0.isNumber }),
          let value = Int(digits), value / 100 <= 23, value % 100 <= 59
    else {
        fail("TIME must be military HHMM, e.g. TIME=1500 (got '\(timeRaw ?? "")')")
    }
    return .time(hour: Double(value / 100) + Double(value % 100) / 60)
}

// MARK: - Arguments

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3 else { fail(usage) }

let usdzPath = args[0]
let outputPath = args[args.count - 1]
let roomNames = Array(args[1 ..< args.count - 1])

let roomIndex: [String: Int] = [
    "overview": 0, "livingroom": 1, "bedroom": 2, "kitchen": 3,
]
for name in roomNames where roomIndex[name] == nil {
    fail("unknown room '\(name)' (overview|bedroom|livingroom|kitchen)")
}

guard FileManager.default.fileExists(atPath: usdzPath) else {
    fail("no such file: \(usdzPath)")
}

let lighting = parseLighting()
let config = lighting.makeConfig()

// MARK: - Still rendering (rest state: bearing angle 0, no animation)

let shadowOpacityFloor = 0.001

func collectMaterials(
    _ node: SCNNode,
    all: inout [SCNMaterial],
    textured: inout [SCNMaterial]
) {
    if let geometry = node.geometry {
        for material in geometry.materials {
            all.append(material)
            if RoomMaterialRefinement.isTextured(material) {
                textured.append(material)
            }
        }
    }
    for child in node.childNodes {
        collectMaterials(child, all: &all, textured: &textured)
    }
}

/// Renders one preset to a 1200×900 image. Fresh scene per room:
/// visibility/material edits mutate the loaded nodes.
func render(room: String, presetIndex: Int) -> NSImage? {
    let preset = RoomPresets.all[presetIndex]
    guard let url = URL(string: usdzPath),
          let loaded = try? SCNScene(url: url, options: nil)
    else { return nil }
    let modelRoot = loaded.rootNode

    let scene = SCNScene()
    scene.rootNode.addChildNode(modelRoot)
    let bounds = modelRoot.boundingSphere

    // Resolve rooms + this preset's wall groups.
    var roomNodes: [String: SCNNode] = [:]
    for name in RoomNode.all {
        if let node = modelRoot.childNode(withName: name, recursively: true) {
            roomNodes[name] = node
        }
    }
    var wallSides: [String: WallSide] = [:]
    var wallNodes: [String: SCNNode] = [:]
    if let walls = preset.walls {
        for (side, wallConfig) in walls {
            for name in wallConfig.nodeNames {
                wallSides[name] = side
                if let node = modelRoot.childNode(withName: name, recursively: true) {
                    wallNodes[name] = node
                }
            }
        }
    }

    // Static visibility at bearing 0 — same target math as the app.
    let weights: [Double] = preset.walls == nil
        ? [0, 0, 0, 0]
        : RoomDirection.sideWeights(euler: preset.euler, using: SCNNode())

    var targets: [String: Double] = [:]
    var merged = roomNodes
    for (name, node) in wallNodes { merged[name] = node }

    for (name, node) in merged {
        var target = 1.0
        if RoomNode.all.contains(name), !preset.visibleNodes.contains(name) {
            target = 0
        } else if let side = wallSides[name] {
            target = 1 - weights[side.rawValue]
        }
        targets[name] = target

        let isWall = wallNodes[name] != nil
        let effective = isWall ? max(target, shadowOpacityFloor) : target
        node.opacity = CGFloat(effective)
        node.castsShadow = isWall || target > 0.0005

        var all: [SCNMaterial] = []
        var textured: [SCNMaterial] = []
        collectMaterials(node, all: &all, textured: &textured)
        for material in textured {
            material.transparency = CGFloat(effective)
        }
        if target <= 0.0005 {
            for material in all {
                material.colorBufferWriteMask = []
            }
        }
    }

    // Lighting: custom rig/post/env, or pure SceneKit default.
    var rig: RoomLightingRig.Nodes?
    if lighting.custom {
        let snapshot = RoomMaterialRefinement.snapshot(in: modelRoot)
        RoomMaterialRefinement.apply(snapshot, refined: config.materialRefinement)

        let emissives = RoomLightingRig.addEmissiveLights(in: modelRoot)
        for emissive in emissives {
            var scale = 1.0
            var ancestor: SCNNode? = emissive.source
            while let current = ancestor {
                if let name = current.name, let target = targets[name] {
                    scale = min(scale, target)
                }
                ancestor = current.parent
            }
            emissive.node.light?.intensity = config.emissiveLights
                ? emissive.baseIntensity * CGFloat(max(scale, 0))
                : 0
        }

        rig = RoomLightingRig.makeNodes()
        rig?.all.forEach { scene.rootNode.addChildNode($0) }
        scene.lightingEnvironment.contents = config.reflections
            ? RoomEnvironment.makeImage(palette: config.environmentPalette)
            : nil
        scene.lightingEnvironment.intensity = config.reflections
            ? config.environmentIntensity
            : 0
    }

    // Camera (orthographic, fitted depth range — as in the app).
    let cameraNode = SCNNode()
    let camera = SCNCamera()
    camera.usesOrthographicProjection = true
    cameraNode.camera = camera
    cameraNode.position = preset.position
    cameraNode.eulerAngles = preset.euler
    camera.orthographicScale = preset.orthographicScale
    let dx = Double(preset.position.x - bounds.center.x)
    let dy = Double(preset.position.y - bounds.center.y)
    let dz = Double(preset.position.z - bounds.center.z)
    let range = sqrt(dx * dx + dy * dy + dz * dz) + Double(bounds.radius) + 15
    camera.zNear = -range
    camera.zFar = range
    scene.rootNode.addChildNode(cameraNode)

    if lighting.custom, let rig {
        RoomRenderer.applyCamera(config, camera: camera)
        RoomRenderer.applyLights(config, rig: rig)
    } else {
        RoomRenderer.applyDefaultCamera(camera)
    }

    let scnView = SCNView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900))
    scnView.backgroundColor = .black
    scnView.scene = scene
    scnView.pointOfView = cameraNode
    scnView.antialiasingMode = config.antialiasing.scnMode
    scnView.autoenablesDefaultLighting = !lighting.custom
    scnView.rendersContinuously = false
    scnView.preferredFramesPerSecond = 60

    return scnView.snapshot()
}

// MARK: - Output

func pngData(from image: NSImage) -> Data? {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff)
    else { return nil }
    return rep.representation(using: .png, properties: [:])
}

func meanLuminance(of image: NSImage) -> Double {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff)
    else { return 0 }
    var sum = 0.0
    var count = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 8) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            sum += 0.2126 * color.redComponent + 0.7152 * color.greenComponent
                + 0.0722 * color.blueComponent
            count += 1
        }
    }
    return count > 0 ? sum / Double(count) : 0
}

func outputPath(for room: String) -> String {
    guard roomNames.count > 1 else { return outputPath }
    let nsPath = outputPath as NSString
    let ext = nsPath.pathExtension
    let stem = nsPath.deletingPathExtension
    return ext.isEmpty ? "\(stem)-\(room)" : "\(stem)-\(room).\(ext)"
}

var failures = 0
for room in roomNames {
    guard let image = render(room: room, presetIndex: roomIndex[room]!),
          let png = pngData(from: image)
    else {
        FileHandle.standardError.write(Data("harness: failed to render \(room)\n".utf8))
        failures += 1
        continue
    }
    let path = outputPath(for: room)
    do {
        try png.write(to: URL(fileURLWithPath: path))
        print("\(room) \(lighting.label) -> \(path) (mean luminance \(String(format: "%.3f", meanLuminance(of: image))))")
    } catch {
        FileHandle.standardError.write(Data("harness: cannot write \(path): \(error)\n".utf8))
        failures += 1
    }
}

exit(failures == 0 ? 0 : 1)
