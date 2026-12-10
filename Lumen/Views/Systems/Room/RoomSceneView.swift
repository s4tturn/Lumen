import SceneKit
import SwiftUI
import UIKit

/// Every rendering/lighting knob for the rooms. The Release build uses
/// `release`; the Debug build binds these to sliders in the debug panel
/// (persisted via `@AppStorage`), so values can be tuned against a device.
struct RoomRenderSettings: Equatable {
    var keyIntensity: Double = 1200
    var ambientIntensity: Double = 350
    var useEnvironment: Bool = true
    var environmentBrightness: Double = 0.8
    var useFillLight: Bool = false
    var fillIntensity: Double = 400
    var preferredFPS: Int = 120
    var rendersContinuously: Bool = false
    var antialiasingSamples: Int = 2

    static let release = RoomRenderSettings()

    var antialiasingMode: SCNAntialiasingMode {
        switch antialiasingSamples {
        case 4: .multisampling4X
        case 2: .multisampling2X
        default: .none
        }
    }
}

/// Shared gradient environment map (bright sky, dark ground) standing in
/// for RealityKit's default IBL. Generated once per brightness step and
/// reused by all three rooms; a 128×64 equirect is plenty for diffuse
/// irradiance and rough reflections.
enum RoomEnvironment {
    private static var cache: [Double: UIImage] = [:]

    static func contents(brightness: Double) -> UIImage {
        let step = (brightness * 20).rounded() / 20
        if let cached = cache[step] { return cached }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 64), format: format)
            .image { context in
                for row in 0 ..< 64 {
                    let t = Double(row) / 63
                    let base = 0.22 + 0.78 * pow(1 - t, 1.5)
                    let value = CGFloat(min(base * step, 1))
                    UIColor(white: value, alpha: 1).setFill()
                    context.fill(CGRect(x: 0, y: row, width: 128, height: 1))
                }
            }
        cache[step] = image
        return image
    }
}

/// Fixed isometric camera shared by every room.
private enum RoomCameraPose {
    static let pitch: Float = 35.264 * Float.pi / 180
    static let azimuth: Float = Float.pi / 4
    static let fill: Float = 0.88

    static let direction = SIMD3<Float>(
        cos(pitch) * cos(azimuth), sin(pitch), cos(pitch) * sin(azimuth)
    )
    static let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), direction))
    static let up = simd_cross(direction, right)
    /// Horizontal direction from the room centre toward the camera.
    static let bearing = simd_normalize(SIMD3<Float>(direction.x, 0, direction.z))
}

/// A room loaded once and kept: its scene, pivot, camera, fading walls,
/// and task reveals.
final class LoadedRoom {
    let scene: SCNScene
    let pivot: SCNNode
    let cameraNode: SCNNode
    let camera: SCNCamera
    /// Framing-box corners relative to the room centre (Y-up space).
    let corners: [SIMD3<Float>]

    struct Wall {
        let facing: SIMD3<Float>
        let nodes: [SCNNode]
        var opacity: Float = -1
    }

    struct Reveal {
        let task: CollectionTask.ID
        let nodes: [SCNNode]
    }

    var walls: [Wall]
    let reveals: [Reveal]

    let keyLight: SCNLight
    let ambientLight: SCNLight
    let ambientNode: SCNNode
    let fillLight: SCNLight
    let fillNode: SCNNode
    var appliedSettings: RoomRenderSettings?

    var appliedEarned: Set<CollectionTask.ID>?
    var lastYaw: Float?
    var lastZoom: Float?
    var lastSize: CGSize?

    init?(for room: RoomScene, settings: RoomRenderSettings) {
        guard let url = LoadedRoom.assetURL(room.assetName),
              let loaded = try? SCNScene(url: url, options: nil)
        else { return nil }

        let display = SCNScene()
        let pivot = SCNNode()
        let converter = SCNNode()
        // The USDZ files are authored Z-up; RealityKit converted them to
        // Y-up on load. Rotate -90° about X to get the same orientation
        // here: (x, y, z) -> (x, z, -y).
        converter.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        display.rootNode.addChildNode(pivot)
        pivot.addChildNode(converter)
        for child in loaded.rootNode.childNodes {
            child.removeFromParentNode()
            converter.addChildNode(child)
        }

        // Key light, fixed to the room like the old RealityKit light.
        let key = SCNNode()
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.color = UIColor.white
        key.light = keyLight
        key.position = SCNVector3(1, 2, 1)
        pivot.addChildNode(key)
        key.look(at: SCNVector3(0, 0, 0))
        self.keyLight = keyLight

        let ambient = SCNNode()
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambient.light = ambientLight
        display.rootNode.addChildNode(ambient)
        self.ambientLight = ambientLight
        ambientNode = ambient

        // Optional fill from the opposite corner; off by default.
        let fill = SCNNode()
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.color = UIColor.white
        fill.light = fillLight
        fill.position = SCNVector3(-1, 1.5, -1)
        pivot.addChildNode(fill)
        fill.look(at: SCNVector3(0, 0, 0))
        self.fillLight = fillLight
        fillNode = fill

        scene = display
        self.pivot = pivot

        // First node with each name, in depth-first order.
        var byName: [String: SCNNode] = [:]
        LoadedRoom.walk(display.rootNode) { node in
            guard let name = node.name, !name.isEmpty, byName[name] == nil else { return }
            byName[name] = node
        }

        let reveals = room.reveals.compactMap { reveal -> Reveal? in
            let nodes = reveal.nodes.compactMap { byName[$0] }
            return nodes.isEmpty ? nil : Reveal(task: reveal.task, nodes: nodes)
        }
        self.reveals = reveals

        // Everything under a reveal root is excluded from framing bounds.
        var revealIDs = Set<ObjectIdentifier>()
        for reveal in reveals {
            for node in reveal.nodes {
                LoadedRoom.walk(node) { revealIDs.insert(ObjectIdentifier($0)) }
            }
        }

        var allCorners: [SIMD3<Float>] = []
        var framingCorners: [SIMD3<Float>] = []
        LoadedRoom.walk(display.rootNode) { node in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials { material.isDoubleSided = true }
            let corners = LoadedRoom.corners(of: geometry, transformedBy: node)
            allCorners += corners
            if !revealIDs.contains(ObjectIdentifier(node)) {
                framingCorners += corners
            }
        }

        let framing = LoadedRoom.bounds(framingCorners)
        let center = (framing.lo + framing.hi) / 2
        let whole = LoadedRoom.bounds(allCorners)
        let wholeExtents = whole.hi - whole.lo

        converter.position = SCNVector3(-center.x, -center.y, -center.z)
        corners = LoadedRoom.boxCorners(lo: framing.lo, hi: framing.hi).map { $0 - center }

        walls = room.walls.compactMap { names in
            let nodes = names.compactMap { byName[$0] }
            guard !nodes.isEmpty else { return nil }
            var groupCorners: [SIMD3<Float>] = []
            var opacityNodes: [SCNNode] = []
            for node in nodes {
                LoadedRoom.walk(node) { descendant in
                    if descendant.geometry != nil { opacityNodes.append(descendant) }
                }
                groupCorners += LoadedRoom.geometryCorners(of: node)
            }
            let group = LoadedRoom.bounds(groupCorners)
            let mid = (group.lo + group.hi) / 2
            let offset = SIMD3<Float>(mid.x - center.x, 0, mid.z - center.z)
            let facing = simd_length(offset) > 0
                ? simd_normalize(offset)
                : SIMD3<Float>(0, 0, 1)
            return Wall(facing: facing, nodes: opacityNodes)
        }

        let maxExtent = max(wholeExtents.x, wholeExtents.y, wholeExtents.z)
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.projectionDirection = .horizontal
        camera.zNear = 0.01
        camera.zFar = Double(max(maxExtent, 1) * 8)
        camera.automaticallyAdjustsZRange = false
        self.camera = camera

        let cameraNode = SCNNode()
        cameraNode.camera = camera
        let offset = RoomCameraPose.direction * (max(maxExtent, 1) * 2)
        cameraNode.position = SCNVector3(offset.x, offset.y, offset.z)
        cameraNode.look(at: SCNVector3(0, 0, 0))
        display.rootNode.addChildNode(cameraNode)
        self.cameraNode = cameraNode

        applySettings(settings)
    }

    /// Applies lighting/environment settings. Hidden nodes cost nothing,
    /// so disabled lights are hidden rather than left at zero intensity.
    func applySettings(_ settings: RoomRenderSettings) {
        keyLight.intensity = CGFloat(settings.keyIntensity)
        ambientLight.intensity = CGFloat(settings.ambientIntensity)
        ambientNode.isHidden = settings.ambientIntensity <= 0
        fillLight.intensity = CGFloat(settings.fillIntensity)
        fillNode.isHidden = !settings.useFillLight || settings.fillIntensity <= 0
        scene.lightingEnvironment.contents = settings.useEnvironment
            ? RoomEnvironment.contents(brightness: settings.environmentBrightness)
            : nil
        appliedSettings = settings
    }

    /// Rotates the room, re-centres it in the fixed isometric camera, and
    /// fades the walls that end up between the camera and the interior.
    func apply(yaw: Float, zoom: Float, aspect: Float) {
        pivot.eulerAngles = SCNVector3(0, yaw, 0)
        let c = cos(yaw), s = sin(yaw)

        var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for corner in corners {
            let rotated = SIMD3<Float>(
                corner.x * c + corner.z * s, corner.y, -corner.x * s + corner.z * c
            )
            let projected = SIMD2<Float>(
                simd_dot(rotated, RoomCameraPose.right),
                simd_dot(rotated, RoomCameraPose.up)
            )
            lo = simd_min(lo, projected)
            hi = simd_max(hi, projected)
        }
        let size = hi - lo
        let mid = (lo + hi) / 2
        let shift = RoomCameraPose.right * (-mid.x) + RoomCameraPose.up * (-mid.y)
        pivot.position = SCNVector3(shift.x, shift.y, shift.z)

        let framed = max(size.x, size.y * aspect)
        camera.orthographicScale = Double(framed / (2 * RoomCameraPose.fill) / max(zoom, 0.01))

        for index in walls.indices {
            let facing = walls[index].facing
            let rotated = SIMD3<Float>(facing.x * c + facing.z * s, 0, -facing.x * s + facing.z * c)
            let dot = simd_dot(rotated, RoomCameraPose.bearing)
            let t = min(max((dot + 0.35) / 0.7, 0), 1)
            let opacity = 1 - t * t * (3 - 2 * t)
            guard abs(opacity - walls[index].opacity) > 0.002 else { continue }
            walls[index].opacity = opacity
            for node in walls[index].nodes { node.opacity = CGFloat(opacity) }
        }
    }

    func applyReveals(_ earned: Set<CollectionTask.ID>) {
        for reveal in reveals {
            let visible = earned.contains(reveal.task)
            for node in reveal.nodes { node.isHidden = !visible }
        }
        appliedEarned = earned
    }

    // MARK: - Helpers

    private static func walk(_ node: SCNNode, _ visit: (SCNNode) -> Void) {
        visit(node)
        for child in node.childNodes { walk(child, visit) }
    }

    private static func corners(of geometry: SCNGeometry, transformedBy node: SCNNode) -> [SIMD3<Float>] {
        let bb = geometry.boundingBox
        var result: [SIMD3<Float>] = []
        for x in [bb.min.x, bb.max.x] {
            for y in [bb.min.y, bb.max.y] {
                for z in [bb.min.z, bb.max.z] {
                    let world = node.convertPosition(SCNVector3(x, y, z), to: nil)
                    result.append(SIMD3<Float>(world.x, world.y, world.z))
                }
            }
        }
        return result
    }

    private static func geometryCorners(of node: SCNNode) -> [SIMD3<Float>] {
        var result: [SIMD3<Float>] = []
        walk(node) { descendant in
            if let geometry = descendant.geometry {
                result += corners(of: geometry, transformedBy: descendant)
            }
        }
        return result
    }

    private static func bounds(_ corners: [SIMD3<Float>]) -> (lo: SIMD3<Float>, hi: SIMD3<Float>) {
        guard !corners.isEmpty else { return (SIMD3<Float>(repeating: -0.5), SIMD3<Float>(repeating: 0.5)) }
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for corner in corners {
            lo = simd_min(lo, corner)
            hi = simd_max(hi, corner)
        }
        return (lo, hi)
    }

    private static func boxCorners(lo: SIMD3<Float>, hi: SIMD3<Float>) -> [SIMD3<Float>] {
        var result: [SIMD3<Float>] = []
        for x in [lo.x, hi.x] {
            for y in [lo.y, hi.y] {
                for z in [lo.z, hi.z] {
                    result.append(SIMD3<Float>(x, y, z))
                }
            }
        }
        return result
    }

    private static func assetURL(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "usdz") {
            return url
        }
        guard let enumerator = FileManager.default.enumerator(
            at: Bundle.main.bundleURL, includingPropertiesForKeys: nil
        ) else { return nil }
        for case let url as URL in enumerator where url.lastPathComponent == "\(name).usdz" {
            return url
        }
        return nil
    }
}

/// SwiftUI host for a single room's SceneKit scene. Rooms are loaded once
/// and cached for the app's lifetime (the pager drops off-neighbour pages,
/// so a coordinator-scoped cache would lose loaded rooms); `updateUIView`
/// only re-poses the room.
struct RoomSceneView: UIViewRepresentable {
    let scene: RoomScene
    let yaw: Float
    let zoom: Float
    let earned: Set<CollectionTask.ID>
    let isLive: Bool
    let settings: RoomRenderSettings

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        Coordinator.applyViewSettings(settings, to: view)
        if let room = context.coordinator.room(for: scene, settings: settings) {
            view.scene = room.scene
            view.pointOfView = room.cameraNode
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.apply(
            to: view, scene: scene, yaw: yaw, zoom: zoom,
            earned: earned, isLive: isLive, settings: settings
        )
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        view.pause(nil)
        view.scene = nil
        view.pointOfView = nil
    }

    @MainActor
    final class Coordinator {
        private static var sharedCache: [RoomScene: LoadedRoom] = [:]
        private var appliedViewSettings: RoomRenderSettings?

        func room(for scene: RoomScene, settings: RoomRenderSettings) -> LoadedRoom? {
            if let cached = Self.sharedCache[scene] { return cached }
            let room = LoadedRoom(for: scene, settings: settings)
            Self.sharedCache[scene] = room
            return room
        }

        static func applyViewSettings(_ settings: RoomRenderSettings, to view: SCNView) {
            view.preferredFramesPerSecond = settings.preferredFPS
            view.rendersContinuously = settings.rendersContinuously
            view.antialiasingMode = settings.antialiasingMode
        }

        func apply(
            to view: SCNView, scene: RoomScene, yaw: Float, zoom: Float,
            earned: Set<CollectionTask.ID>, isLive: Bool, settings: RoomRenderSettings
        ) {
            guard let room = room(for: scene, settings: settings) else {
                view.scene = nil
                return
            }

            var dirty = false
            if view.scene !== room.scene {
                view.scene = room.scene
                view.pointOfView = room.cameraNode
                dirty = true
            }
            if settings != appliedViewSettings {
                Self.applyViewSettings(settings, to: view)
                appliedViewSettings = settings
                dirty = true
            }
            if settings != room.appliedSettings {
                room.applySettings(settings)
                dirty = true
            }
            if earned != room.appliedEarned {
                room.applyReveals(earned)
                dirty = true
            }
            if isLive { view.play(nil) } else { view.pause(nil) }

            let size = view.bounds.size
            let posed = room.lastYaw != yaw || room.lastZoom != zoom || room.lastSize != size
            if posed, size.width > 0, size.height > 0 {
                room.apply(yaw: yaw, zoom: zoom, aspect: Float(size.width / size.height))
                room.lastYaw = yaw
                room.lastZoom = zoom
                room.lastSize = size
                dirty = true
            }
            if dirty { view.setNeedsDisplay() }
        }
    }
}
