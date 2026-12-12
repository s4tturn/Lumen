import SwiftUI
import SceneKit

struct RoomView: View {
    private static let cameras: [(name: String, config: CameraConfig)] = [
        ("Overview", Overview.camera),
        ("Livingroom", Livingroom.camera),
        ("Bedroom", Bedroom.camera),
        ("Kitchen", Kitchen.camera)
    ]

    @State private var selectedCamera = 0
    @State private var zRotation: Float = 0
    @State private var inertiaToken = 0

    private var direction: RoomDirection {
        let euler = Self.cameras[selectedCamera].config.euler
        return RoomDirection.from(
            euler: SCNVector3(euler.x, euler.y, euler.z + zRotation)
        )
    }

    private var hiddenWalls: Set<String> {
        Self.cameras[selectedCamera].config.wallNodeNames(for: direction)
    }

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) * 0.60

            ZStack {
                SceneKitView(
                    index: selectedCamera,
                    config: Self.cameras[selectedCamera].config,
                    zRotation: zRotation,
                    inertiaToken: inertiaToken,
                    hiddenWalls: hiddenWalls,
                    selection: $selectedCamera,
                    dragRotation: $zRotation,
                    dragRelease: $inertiaToken,
                    touchRadius: radius
                )
                .ignoresSafeArea()
                .background(Color.black)

                #if DEBUG
                VStack {
                    Text(direction.rawValue)
                        .font(.system(.headline, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(.top, 50)
                        .allowsHitTesting(false)

                    Spacer()
                }
                #endif
            }
        }
    }
}



private final class ModelPanGestureRecognizer: UIPanGestureRecognizer {
    private(set) var startPoint: CGPoint = .zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let touch = touches.first, let view = view {
            startPoint = touch.location(in: view)
        }
    }
}

private struct SceneKitView: UIViewRepresentable {
    let index: Int
    let config: CameraConfig
    let zRotation: Float
    let inertiaToken: Int
    let hiddenWalls: Set<String>
    @Binding var selection: Int
    @Binding var dragRotation: Float
    @Binding var dragRelease: Int
    let touchRadius: CGFloat

    private static let roomPresetIndex: [String: Int] = [
        RoomNode.livingroom: 1,
        RoomNode.bedroom: 2,
        RoomNode.kitchen: 3
    ]

    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.backgroundColor = .black
        scnView.autoenablesDefaultLighting = true

        let scene = SCNScene()
        scnView.scene = scene

        if let url = Bundle.main.url(forResource: "Room", withExtension: "usdz"),
           let roomScene = try? SCNScene(url: url, options: nil) {
            scene.rootNode.addChildNode(roomScene.rootNode)
            context.coordinator.modelRoot = roomScene.rootNode
            for name in RoomNode.all {
                if let node = roomScene.rootNode.childNode(withName: name, recursively: true) {
                    context.coordinator.roomNodes[name] = node
                }
            }
        }

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.usesOrthographicProjection = true
        cam.camera?.zNear = -1000
        cam.camera?.zFar = 1000
        cam.camera?.orthographicScale = config.orthographicScale
        cam.position = config.position
        cam.eulerAngles = euler(config: config, zRotation: zRotation)
        scene.rootNode.addChildNode(cam)
        scnView.pointOfView = cam

        context.coordinator.cameraNode = cam
        context.coordinator.currentIndex = index
        context.coordinator.currentZRotation = zRotation
        context.coordinator.currentInertiaToken = inertiaToken
        context.coordinator.hiddenWalls = hiddenWalls
        context.coordinator.selection = $selection
        context.coordinator.dragRotation = $dragRotation
        context.coordinator.dragRelease = $dragRelease
        context.coordinator.touchRadius = touchRadius
        Self.resolveWallNodes(hiddenWalls, in: context.coordinator)
        Self.applyVisibility(
            visibleNodes: config.visibleNodes,
            hiddenWalls: hiddenWalls,
            in: context.coordinator
        )

        let pan = ModelPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        scnView.addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.require(toFail: pan)
        scnView.addGestureRecognizer(tap)
        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.selection = $selection
        context.coordinator.dragRotation = $dragRotation
        context.coordinator.dragRelease = $dragRelease
        context.coordinator.touchRadius = touchRadius

        let presetChanged = context.coordinator.currentIndex != index
        let rotationChanged = context.coordinator.currentZRotation != zRotation
        let inertiaChanged = context.coordinator.currentInertiaToken != inertiaToken
        let wallsChanged = context.coordinator.hiddenWalls != hiddenWalls
        guard presetChanged || rotationChanged || wallsChanged else { return }

        if presetChanged || rotationChanged {
            context.coordinator.currentIndex = index
            context.coordinator.currentZRotation = zRotation
            context.coordinator.currentInertiaToken = inertiaToken

            SCNTransaction.begin()
            SCNTransaction.animationDuration = presetChanged
                ? RoomMotion.presetDuration
                : (inertiaChanged ? RoomMotion.settleDuration : 0)
            SCNTransaction.animationTimingFunction = presetChanged
                ? RoomMotion.presetCurve
                : (inertiaChanged ? RoomMotion.settleCurve : RoomMotion.immediateCurve)
            context.coordinator.cameraNode?.position = config.position
            context.coordinator.cameraNode?.eulerAngles = euler(config: config, zRotation: zRotation)
            context.coordinator.cameraNode?.camera?.orthographicScale = config.orthographicScale
            Self.applyVisibility(
                visibleNodes: config.visibleNodes,
                hiddenWalls: context.coordinator.hiddenWalls,
                in: context.coordinator
            )
            SCNTransaction.commit()
        }

        if wallsChanged {
            context.coordinator.hiddenWalls = hiddenWalls
            Self.resolveWallNodes(hiddenWalls, in: context.coordinator)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = RoomMotion.wallFadeDuration
            SCNTransaction.animationTimingFunction = RoomMotion.presetCurve
            Self.applyVisibility(
                visibleNodes: config.visibleNodes,
                hiddenWalls: hiddenWalls,
                in: context.coordinator
            )
            SCNTransaction.commit()
        }
    }

    private func euler(config: CameraConfig, zRotation: Float) -> SCNVector3 {
        SCNVector3(config.euler.x, config.euler.y, config.euler.z + zRotation)
    }

    private static func resolveWallNodes(_ names: Set<String>, in coordinator: Coordinator) {
        for name in names where coordinator.wallNodes[name] == nil {
            if let node = coordinator.modelRoot?.childNode(withName: name, recursively: true) {
                node.castsShadow = true
                coordinator.wallNodes[name] = node
            }
        }
    }

    // A node is visible only when BOTH effects allow it: the focused-room set and
    // the direction-based wall set. This way a shown door can still be hidden by wall state.
    // Hidden objects use material.colorBufferWriteMask = [] to stay invisible but still cast shadows.
    private static func applyVisibility(
        visibleNodes: Set<String>,
        hiddenWalls: Set<String>,
        in coordinator: Coordinator
    ) {
        var nodes = coordinator.roomNodes
        for (name, node) in coordinator.wallNodes { nodes[name] = node }

        for (name, node) in nodes {
            let focusAllows = !RoomNode.all.contains(name) || visibleNodes.contains(name)
            let directionAllows = !hiddenWalls.contains(name)
            let shouldShow = focusAllows && directionAllows
            node.opacity = shouldShow ? 1 : 0
            node.castsShadow = true
            // Hide from camera but keep shadow casting via material colorBufferWriteMask
            applyColorBufferWriteMask(node, shouldShow: shouldShow)
        }
    }

    private static func applyColorBufferWriteMask(_ node: SCNNode, shouldShow: Bool) {
        let mask: SCNColorMask = shouldShow ? [.red, .green, .blue, .alpha] : []
        if let geometry = node.geometry {
            for material in geometry.materials {
                material.colorBufferWriteMask = mask
            }
        }
        for child in node.childNodes {
            applyColorBufferWriteMask(child, shouldShow: shouldShow)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var cameraNode: SCNNode?
        var currentIndex: Int?
        var currentZRotation: Float?
        var currentInertiaToken: Int?
        var modelRoot: SCNNode?
        var roomNodes: [String: SCNNode] = [:]
        var wallNodes: [String: SCNNode] = [:]
        var hiddenWalls: Set<String> = []
        var selection: Binding<Int>?
        var dragRotation: Binding<Float>?
        var dragRelease: Binding<Int>?
        var touchRadius: CGFloat = 0

        private var panStartRotation: Float = 0
        private var panStartX: CGFloat = 0

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let view = recognizer.view else { return false }
            let point = (recognizer as? ModelPanGestureRecognizer)?.startPoint
                ?? recognizer.location(in: view)
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            return hypot(point.x - center.x, point.y - center.y) <= touchRadius
        }

        @objc func handlePan(_ recognizer: ModelPanGestureRecognizer) {
            guard let view = recognizer.view as? SCNView, let dragRotation else { return }
            switch recognizer.state {
            case .began:
                panStartRotation = dragRotation.wrappedValue
                panStartX = recognizer.location(in: view).x
            case .changed:
                let dx = recognizer.location(in: view).x - panStartX
                dragRotation.wrappedValue = panStartRotation - Float(dx) * RoomMotion.dragSensitivity
            case .ended:
                let settled = panStartRotation
                    - Float(recognizer.location(in: view).x - panStartX) * RoomMotion.dragSensitivity
                dragRotation.wrappedValue = settled + RoomMotion.settleAngle(for: recognizer.velocity(in: view).x)
                dragRelease?.wrappedValue += 1
            default:
                break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? SCNView, let selection else { return }
            for hit in view.hitTest(recognizer.location(in: view), options: nil) {
                var node: SCNNode? = hit.node
                var visible = true
                while let current = node {
                    if current.opacity < 0.01 { visible = false; break }
                    if let name = roomNodes.first(where: { $0.value === current })?.key,
                       let target = SceneKitView.roomPresetIndex[name], visible {
                        selection.wrappedValue = selection.wrappedValue == target ? 0 : target
                        return
                    }
                    node = current.parent
                }
            }
        }
    }
}

// MARK: - RoomConfig types (inline for completeness)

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

    func wallNodeNames(for direction: RoomDirection) -> Set<String> {
        guard let walls else { return [] }
        return Set(direction.wallSides.flatMap { walls[$0]?.nodeNames ?? [] })
    }
}

enum WallSide { case n, s, e, w }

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
        let angle = atan2(-up.x, -up.y)
        let raw = Int(round((angle - Float.pi / 4) / (Float.pi / 2)))
        let index = ((raw % 4) + 4) % 4
        return corners[index]
    }
}

enum RoomMotion {
    static let dragSensitivity: Float = 0.005
    static let settleTimeConstant: Float = 0.06
    static let settleDuration: TimeInterval = 0.25
    static let presetDuration: TimeInterval = 1.2
    static let wallFadeDuration: TimeInterval = 0.3

    static let settleCurve = CAMediaTimingFunction(controlPoints: 1.0 / 3.0, 1.0, 1.0, 1.0)
    static let presetCurve = CAMediaTimingFunction(name: .easeInEaseOut)
    static let immediateCurve = CAMediaTimingFunction(name: .linear)

    static func settleAngle(for velocity: CGFloat) -> Float {
        Float(-velocity) * dragSensitivity * settleTimeConstant
    }
}

// MARK: - Camera Presets

enum Overview {
    static let camera = CameraConfig(
        position: SCNVector3(-8.5, 14.5, 40),
        euler: SCNVector3(0, 0, 0),
        orthographicScale: 60,
        visibleNodes: RoomNode.all,
        walls: nil
    )
}

enum Livingroom {
    static let camera = CameraConfig(
        position: SCNVector3(0, 0, 0),
        euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
        orthographicScale: 50,
        visibleNodes: [RoomNode.livingroom, RoomNode.kitchenDoor, RoomNode.bedroomDoor],
        walls: [.n: WallN.objects, .s: WallS.objects, .e: WallE.objects, .w: WallW.objects]
    )

    enum WallN { static let objects = WallConfig(nodeNames: ["Livingroom_Wall_N", "Livingroom_DisplayShelf", "Bedroom_Door"]) }
    enum WallS { static let objects = WallConfig(nodeNames: ["Livingroom_Wall_S", "Livingroom_MainDoor", "Livingroom_Clock"]) }
    enum WallE { static let objects = WallConfig(nodeNames: ["Livingroom_Wall_E", "Livingroom_Window", "Livingroom_TV"]) }
    enum WallW { static let objects = WallConfig(nodeNames: ["Livingroom_Wall_W", "Livingroom_WallMask", "Kitchen_Door"]) }
}

enum Bedroom {
    static let camera = CameraConfig(
        position: SCNVector3(0, 29, 0),
        euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
        orthographicScale: 50,
        visibleNodes: [RoomNode.bedroom, RoomNode.bedroomDoor],
        walls: [.n: WallN.objects, .s: WallS.objects, .e: WallE.objects, .w: WallW.objects]
    )

    enum WallN { static let objects = WallConfig(nodeNames: ["Bedroom_Wall_N", "Bedroom_Mirror", "Bedroom_SillWindow"]) }
    enum WallS { static let objects = WallConfig(nodeNames: ["Bedroom_Wall_S", "Bedroom_Door", "Bedroom_TargetBoard"]) }
    enum WallE { static let objects = WallConfig(nodeNames: ["Bedroom_Wall_E"]) }
    enum WallW { static let objects = WallConfig(nodeNames: ["Bedroom_Wall_W", "Bedroom_DeskWindow", "Bedroom_Painting"]) }
}

enum Kitchen {
    static let camera = CameraConfig(
        position: SCNVector3(-23, 10, 0),
        euler: SCNVector3(Float.pi / 4, 0, Float.pi / 4),
        orthographicScale: 30,
        visibleNodes: [RoomNode.kitchen, RoomNode.kitchenDoor],
        walls: [.n: WallN.objects, .s: WallS.objects, .e: WallE.objects, .w: WallW.objects]
    )

    enum WallN { static let objects = WallConfig(nodeNames: ["Kitchen_Wall_N", "Kitchen_Cabinets"]) }
    enum WallS { static let objects = WallConfig(nodeNames: ["Kitchen_Wall_S", "Kitchen_Window"]) }
    enum WallE { static let objects = WallConfig(nodeNames: ["Kitchen_Wall_E", "Kitchen_Fridge", "Kitchen_Door"]) }
    enum WallW { static let objects = WallConfig(nodeNames: ["Kitchen_Wall_W", "Kitchen_Chimney"]) }
}

#Preview { RoomView() }
