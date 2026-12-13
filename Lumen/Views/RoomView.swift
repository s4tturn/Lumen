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
    @State private var renderConfig: RoomRenderConfig
    @State private var showRenderPanel = false
    // Time-of-day lighting: blended continuously from the device
    // clock (see RoomTimeOfDay). `previewHour` is a DEBUG scrubber
    // override; nil means follow the clock.
    @State private var timeOfDayEnabled = true
    @State private var previewHour: Double?
    @State private var clockHour: Double

    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Start already blended to the current hour — no warm flash
        // on launch at night.
        let hour = RoomTimeOfDay.currentHour()
        var config = RoomRenderConfig()
        config.applyTimeOfDay(hour: hour)
        _renderConfig = State(initialValue: config)
        _clockHour = State(initialValue: hour)
    }

    private var direction: RoomDirection {
        let euler = Self.cameras[selectedCamera].config.euler
        return RoomDirection.from(
            euler: SCNVector3(euler.x, euler.y, euler.z + zRotation)
        )
    }

    // Continuous per-side hide weights (0 = shown, 1 = fully hidden),
    // interpolated between corner states with a 15% plateau near corners.
    private var wallHideWeights: [WallSide: Double] {
        RoomDirection.sideWeights(
            euler: SCNVector3(
                Self.cameras[selectedCamera].config.euler.x,
                Self.cameras[selectedCamera].config.euler.y,
                Self.cameras[selectedCamera].config.euler.z + zRotation
            )
        )
    }

    /// Recomputes the time-of-day blend from the device clock.
    /// Runs on a 30s timer and on foreground return; each run is a
    /// handful of property sets + at most one drawn frame (the env
    /// image only repaints when its palette actually drifted).
    private func refreshTimeBlend() {
        let hour = RoomTimeOfDay.currentHour()
        clockHour = hour
        guard timeOfDayEnabled, previewHour == nil else { return }
        renderConfig.applyTimeOfDay(hour: hour)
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
                    wallHideWeights: wallHideWeights,
                    renderConfig: renderConfig,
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

                renderDebugPanel
                #endif
            }
        }
        // 30s tick: re-blend from the clock. Invisible cost while
        // idle (one frame per tick; env repaint gated on drift).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                refreshTimeBlend()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshTimeBlend() }
        }
    }

    #if DEBUG
    private var renderDebugPanel: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button {
                withAnimation(.snappy) { showRenderPanel.toggle() }
            } label: {
                Label("Render", systemImage: "camera.aperture")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.55), in: Capsule())
            }
            .padding(.top, 50)
            .padding(.trailing, 16)

            if showRenderPanel {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Time of day", isOn: $timeOfDayEnabled)
                        .onChange(of: timeOfDayEnabled) { _, enabled in
                            if enabled {
                                renderConfig.applyTimeOfDay(hour: previewHour ?? clockHour)
                            }
                        }

                    if timeOfDayEnabled {
                        HStack(spacing: 8) {
                            Slider(value: hourBinding, in: 0...24, step: 0.05)
                            Text(hourText)
                                .frame(width: 44, alignment: .trailing)
                        }
                        Button("Use current time") {
                            previewHour = nil
                            refreshTimeBlend()
                        }
                    }

                    Picker("Lighting", selection: lightMoodBinding) {
                        ForEach(RoomLightMood.allCases, id: \.self) { mood in
                            Text(mood.rawValue).tag(mood)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(timeOfDayEnabled)

                    debugToggle("HDR + tonemap", \.wantsHDR)
                    debugToggle("Ambient occlusion", \.ambientOcclusion)
                    debugToggle("Bloom", \.bloom)
                    debugToggle("Reflections (IBL)", \.reflections)
                    debugToggle("Film grain", \.filmGrain)
                    debugToggle("Cinematic grade", \.grade)
                    debugToggle("Motion blur", \.motionBlur)
                    debugToggle("Angled lights", \.angledLights)
                    debugToggle("Shadows", \.shadows)

                    Picker("Antialiasing", selection: configBinding(\.antialiasing)) {
                        ForEach(RoomAntialiasing.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Shadow map", selection: configBinding(\.shadowMapSize)) {
                        Text("1024").tag(CGFloat(1024))
                        Text("2048").tag(CGFloat(2048))
                    }
                    .pickerStyle(.segmented)
                    .disabled(!renderConfig.shadows)
                }
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .padding(12)
                .frame(width: 258)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .padding(.trailing, 16)
                .tint(.white)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func debugToggle(_ title: String, _ keyPath: WritableKeyPath<RoomRenderConfig, Bool>) -> some View {
        Toggle(title, isOn: configBinding(keyPath))
    }

    // Copying mood values into the config fields is essential: a plain
    // keyPath binding would only flip the enum without re-lighting.
    private var lightMoodBinding: Binding<RoomLightMood> {
        Binding(
            get: { renderConfig.lightMood },
            set: { renderConfig.applyMood($0) }
        )
    }

    // Debug time scrubber: dragging previews that hour live; a nil
    // previewHour means "follow the device clock".
    private var hourBinding: Binding<Double> {
        Binding(
            get: { previewHour ?? clockHour },
            set: { previewHour = $0; renderConfig.applyTimeOfDay(hour: $0) }
        )
    }

    private var hourText: String {
        let h = previewHour ?? clockHour
        let hh = Int(h)
        let mm = Int((h - Double(hh)) * 60)
        return String(format: "%02d:%02d", hh, mm)
    }

    private func configBinding<Value>(_ keyPath: WritableKeyPath<RoomRenderConfig, Value>) -> Binding<Value> {
        Binding(
            get: { renderConfig[keyPath: keyPath] },
            set: { newValue in
                renderConfig[keyPath: keyPath] = newValue
            }
        )
    }
    #endif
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
    let wallHideWeights: [WallSide: Double]
    let renderConfig: RoomRenderConfig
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
        RoomRenderer.applyToView(renderConfig, view: scnView)

        let scene = SCNScene()
        scnView.scene = scene

        if let url = Bundle.main.url(forResource: "Room", withExtension: "usdz"),
           let roomScene = try? SCNScene(url: url, options: nil) {
            scene.rootNode.addChildNode(roomScene.rootNode)
            context.coordinator.modelRoot = roomScene.rootNode
            RoomMaterialRefinement.refine(in: roomScene.rootNode)
            let bounds = roomScene.rootNode.boundingSphere
            context.coordinator.boundsCenter = bounds.center
            context.coordinator.boundsRadius = bounds.radius
            for name in RoomNode.all {
                if let node = roomScene.rootNode.childNode(withName: name, recursively: true) {
                    context.coordinator.roomNodes[name] = node
                    Self.registerMaterials(for: node, name: name, in: context.coordinator)
                }
            }
        }

        context.coordinator.rig = RoomLightingRig.add(to: scene)
        context.coordinator.environmentImage = RoomEnvironment.makeImage(palette: renderConfig.environmentPalette)
        context.coordinator.appliedEnvironmentPalette = renderConfig.environmentPalette

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.usesOrthographicProjection = true
        Self.applyDepthRange(cam.camera, config: config, in: context.coordinator)
        cam.camera?.orthographicScale = config.orthographicScale
        cam.position = config.position
        cam.eulerAngles = euler(config: config, zRotation: zRotation)
        scene.rootNode.addChildNode(cam)
        scnView.pointOfView = cam

        context.coordinator.cameraNode = cam
        context.coordinator.sceneRef = scene
        context.coordinator.scnView = scnView
        Self.applyRenderConfig(renderConfig, config: config, in: context.coordinator)

        context.coordinator.cameraNode = cam
        context.coordinator.currentIndex = index
        context.coordinator.currentZRotation = zRotation
        context.coordinator.currentInertiaToken = inertiaToken
        let resolvedWeights = Self.resolvedHideWeights(wallHideWeights, config: config)
        context.coordinator.wallHideWeights = resolvedWeights
        context.coordinator.selection = $selection
        context.coordinator.dragRotation = $dragRotation
        context.coordinator.dragRelease = $dragRelease
        context.coordinator.touchRadius = touchRadius
        Self.resolveWallNodes(Set(resolvedWeights.keys), in: context.coordinator)
        Self.applyVisibility(
            visibleNodes: config.visibleNodes,
            wallHideWeights: resolvedWeights,
            in: context.coordinator,
            fadeDuration: 0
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

        let renderChanged = context.coordinator.currentRenderConfig != renderConfig
        if renderChanged {
            Self.applyRenderConfig(renderConfig, config: config, in: context.coordinator)
            RoomRenderer.applyToView(renderConfig, view: uiView)
            uiView.setNeedsDisplay()
        }

        let presetChanged = context.coordinator.currentIndex != index
        let rotationChanged = context.coordinator.currentZRotation != zRotation
        let inertiaChanged = context.coordinator.currentInertiaToken != inertiaToken
        let resolvedWeights = Self.resolvedHideWeights(wallHideWeights, config: config)
        let weightsChanged = context.coordinator.wallHideWeights != resolvedWeights
        guard presetChanged || rotationChanged || weightsChanged else { return }

        if presetChanged || rotationChanged {
            context.coordinator.currentIndex = index
            context.coordinator.currentZRotation = zRotation
            context.coordinator.currentInertiaToken = inertiaToken

            if presetChanged {
                // Depth range jumps with the preset; outside the
                // transaction so it does not animate.
                Self.applyDepthRange(
                    context.coordinator.cameraNode?.camera,
                    config: config,
                    in: context.coordinator
                )
            }

            let cameraDuration = presetChanged
                ? RoomMotion.presetDuration
                : (inertiaChanged ? RoomMotion.settleDuration : 0)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = cameraDuration
            SCNTransaction.animationTimingFunction = presetChanged
                ? RoomMotion.presetCurve
                : (inertiaChanged ? RoomMotion.settleCurve : RoomMotion.immediateCurve)
            context.coordinator.cameraNode?.position = config.position
            context.coordinator.cameraNode?.eulerAngles = euler(config: config, zRotation: zRotation)
            context.coordinator.cameraNode?.camera?.orthographicScale = config.orthographicScale
            Self.applyVisibility(
                visibleNodes: config.visibleNodes,
                wallHideWeights: context.coordinator.wallHideWeights,
                in: context.coordinator,
                fadeDuration: cameraDuration
            )
            SCNTransaction.commit()
        }

        if weightsChanged {
            context.coordinator.wallHideWeights = resolvedWeights
            Self.resolveWallNodes(Set(resolvedWeights.keys), in: context.coordinator)
            // Duration follows the camera move: preset/settle animate
            // alongside it; a live drag uses duration 0 so wall opacity
            // scrubs 1:1 with the finger through intermediate weights.
            let duration: TimeInterval = presetChanged
                ? RoomMotion.presetDuration
                : (inertiaChanged ? RoomMotion.settleDuration : 0)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = duration
            SCNTransaction.animationTimingFunction = presetChanged
                ? RoomMotion.presetCurve
                : (inertiaChanged ? RoomMotion.settleCurve : RoomMotion.immediateCurve)
            Self.applyVisibility(
                visibleNodes: config.visibleNodes,
                wallHideWeights: resolvedWeights,
                in: context.coordinator,
                fadeDuration: duration
            )
            SCNTransaction.commit()
        }
    }

    private func euler(config: CameraConfig, zRotation: Float) -> SCNVector3 {
        SCNVector3(config.euler.x, config.euler.y, config.euler.z + zRotation)
    }

    // Tight depth range fitted to the loaded model. The previous
    // ±1000 wasted most depth precision; SSAO and motion blur read
    // depth, so fitting the range is free quality for them.
    private static func applyDepthRange(
        _ camera: SCNCamera?,
        config: CameraConfig,
        in coordinator: Coordinator
    ) {
        guard let camera else { return }
        let range = Double(depthRange(config: config, in: coordinator))
        camera.zNear = -range
        camera.zFar = range
    }

    private static func depthRange(config: CameraConfig, in coordinator: Coordinator) -> Float {
        guard coordinator.boundsRadius > 0 else { return 1000 }
        let dx = config.position.x - coordinator.boundsCenter.x
        let dy = config.position.y - coordinator.boundsCenter.y
        let dz = config.position.z - coordinator.boundsCenter.z
        let distance = sqrt(dx * dx + dy * dy + dz * dz)
        return distance + coordinator.boundsRadius + 15
    }

    private static func applyRenderConfig(
        _ renderConfig: RoomRenderConfig,
        config: CameraConfig,
        in coordinator: Coordinator
    ) {
        guard let scene = coordinator.sceneRef,
              let camera = coordinator.cameraNode?.camera,
              let rig = coordinator.rig
        else { return }
        // Repaint the env image only when its palette has drifted
        // beyond tolerance. The time-of-day blend moves the palette
        // continuously; a 2% step in a smooth gradient is
        // imperceptible, and this keeps the repaint + PMREM
        // re-convolution off the per-tick path (every few minutes).
        let paletteDrifted = coordinator.appliedEnvironmentPalette.map {
            !$0.isClose(to: renderConfig.environmentPalette)
        } ?? true
        if paletteDrifted {
            coordinator.environmentImage = RoomEnvironment.makeImage(palette: renderConfig.environmentPalette)
            coordinator.appliedEnvironmentPalette = renderConfig.environmentPalette
        }
        guard let environmentImage = coordinator.environmentImage else { return }
        RoomRenderer.apply(
            renderConfig,
            scene: scene,
            camera: camera,
            rig: rig,
            environmentImage: environmentImage
        )
        coordinator.currentRenderConfig = renderConfig
    }

    /// Resolves per-side hide weights → per-node-name weights for this
    /// camera config (names absent from the config get weight 0).
    private static func resolvedHideWeights(
        _ sideWeights: [WallSide: Double],
        config: CameraConfig
    ) -> [String: Double] {
        guard let walls = config.walls else { return [:] }
        var result: [String: Double] = [:]
        for (side, wallConfig) in walls {
            let weight = sideWeights[side] ?? 0
            for name in wallConfig.nodeNames {
                result[name] = weight
            }
        }
        return result
    }

    private static func resolveWallNodes(_ names: Set<String>, in coordinator: Coordinator) {
        for name in names where coordinator.wallNodes[name] == nil {
            if let node = coordinator.modelRoot?.childNode(withName: name, recursively: true) {
                node.castsShadow = true
                coordinator.wallNodes[name] = node
                registerMaterials(for: node, name: name, in: coordinator)
            }
        }
    }

    /// Caches a subtree's materials once, at load/resolve time.
    /// All 241 USDZ materials are unique instances, so per-node
    /// material lists never fight over shared state.
    private static func registerMaterials(for node: SCNNode, name: String, in coordinator: Coordinator) {
        guard coordinator.allMaterialsByNode[name] == nil else { return }
        var all: [SCNMaterial] = []
        var textured: [SCNMaterial] = []
        collectMaterials(node, all: &all, textured: &textured)
        coordinator.allMaterialsByNode[name] = all
        coordinator.texturedMaterialsByNode[name] = textured
    }

    private static func collectMaterials(_ node: SCNNode, all: inout [SCNMaterial], textured: inout [SCNMaterial]) {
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

    private static func depth(of node: SCNNode) -> Int {
        var result = 0
        var current = node.parent
        while let parent = current {
            result += 1
            current = parent.parent
        }
        return result
    }

    // A node's target opacity combines both effects: the focused-room set
    // (binary) and its wall's continuous hide weight (0...1 by camera
    // bearing — see RoomDirection.sideWeights). A shown door can still be
    // faded out by wall state.
    //
    // Fading: node.opacity animates inside the caller's SCNTransaction, and so
    // does material.transparency for textured materials (floors, painting).
    // Textured PBR materials do not reliably inherit ancestor node opacity,
    // which is why the floors used to cut out instantly while furniture
    // faded — the material fade guarantees they follow the same curve.
    //
    // Hidden objects still cast shadows via material.colorBufferWriteMask = [].
    // That mask is NOT animatable, so it is only applied after the fade
    // completes (deferred below); applying it up front would cut objects
    // out at the first frame. Showing always restores the mask immediately
    // so the fade-in is visible from frame one.
    //
    // Shadows: SceneKit's shadow pass only alpha-tests opacity/transparency
    // (binary — any opacity > 0 casts a full-strength shadow), so a fading
    // wall's shadow cannot track its transparency per-object, and there is
    // no per-object shadow-opacity property. The one graded lever is the
    // key light's animatable shadowColor alpha: on any visibility change we
    // dip it to 0 across the fade (shadows melt out with the walls instead
    // of cutting out when opacity hits 0), hold newly-showing entries out
    // of the shadow map, and restore alpha once the fade settles so the
    // remaining shadows fade back in. Net effect: shadows fade out/in
    // smoothly with wall transparency instead of popping.
    private static func applyVisibility(
        visibleNodes: Set<String>,
        wallHideWeights: [String: Double],
        in coordinator: Coordinator,
        fadeDuration: TimeInterval
    ) {
        coordinator.visibilityGeneration += 1
        let generation = coordinator.visibilityGeneration
        coordinator.pendingMaskWorkItem?.cancel()
        coordinator.pendingMaskWorkItem = nil

        var nodes = coordinator.roomNodes
        for (name, node) in coordinator.wallNodes { nodes[name] = node }

        // Ancestors first, descendants last: a wall/door entry must win
        // over its room entry for the materials in its own subtree.
        let entries = nodes.keys.sorted {
            depth(of: nodes[$0]!) < depth(of: nodes[$1]!)
        }.map { name -> (name: String, node: SCNNode, targetOpacity: Double) in
            let node = nodes[name]!
            let focusAllows = !RoomNode.all.contains(name) || visibleNodes.contains(name)
            let hideWeight = wallHideWeights[name] ?? 0
            let targetOpacity = focusAllows ? min(1, max(0, 1 - hideWeight)) : 0
            return (name, node, targetOpacity)
        }

        var hiddenNames: [String] = []
        var shownToggleNames: [String] = []
        var anyToggle = false
        var newOpacities: [String: Double] = [:]
        for entry in entries {
            let previousOpacity = coordinator.targetOpacities[entry.name] ?? entry.targetOpacity
            let changed = coordinator.visibilityInitialized
                && abs(previousOpacity - entry.targetOpacity) > 0.0005
            if changed { anyToggle = true }
            let showingToggle = coordinator.visibilityInitialized
                && previousOpacity <= 0.0005 && entry.targetOpacity > 0.0005
            entry.node.opacity = CGFloat(entry.targetOpacity)
            if showingToggle && fadeDuration > 0 {
                // Newly showing: keep it out of the shadow map until the
                // fade completes (restored in the deferred block), so its
                // shadow fades in with the global restore below instead of
                // popping in at full strength while still transparent.
                entry.node.castsShadow = false
                shownToggleNames.append(entry.name)
            } else {
                entry.node.castsShadow = true
            }
            if entry.targetOpacity > 0.0005 {
                setColorBufferWriteMask(show: true, for: entry.name, in: coordinator)
            } else {
                hiddenNames.append(entry.name)
            }
            for material in coordinator.texturedMaterialsByNode[entry.name] ?? [] {
                material.transparency = entry.targetOpacity
            }
            newOpacities[entry.name] = entry.targetOpacity
        }
        coordinator.targetOpacities = newOpacities
        coordinator.visibilityInitialized = true

        // Shadow-alpha dip (see header comment). Runs inside the caller's
        // SCNTransaction, so it follows the same curve/duration as the
        // opacity fade. With no toggle, ensure alpha is heading back to 1
        // (covers a cancelled restore from a superseded fade).
        let keyLight = coordinator.rig?.key.light
        if fadeDuration > 0 {
            let targetAlpha: CGFloat = anyToggle ? 0 : 1
            keyLight?.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: targetAlpha)
        } else {
            keyLight?.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        }

        guard !hiddenNames.isEmpty || anyToggle else { return }

        if fadeDuration <= 0 {
            for name in hiddenNames {
                setColorBufferWriteMask(show: false, for: name, in: coordinator)
            }
            return
        }

        let workItem = DispatchWorkItem { [weak coordinator] in
            guard let coordinator else { return }
            MainActor.assumeIsolated {
                guard coordinator.visibilityGeneration == generation else { return }
                coordinator.pendingMaskWorkItem = nil
                for name in hiddenNames {
                    setColorBufferWriteMask(show: false, for: name, in: coordinator)
                    (coordinator.wallNodes[name] ?? coordinator.roomNodes[name])?.castsShadow = false
                }
                for name in shownToggleNames {
                    (coordinator.wallNodes[name] ?? coordinator.roomNodes[name])?.castsShadow = true
                }
                coordinator.scnView?.setNeedsDisplay()
                if anyToggle {
                    // Fade completes: bring shadows back over a short
                    // restore so remaining/new shadows melt in smoothly.
                    SCNTransaction.begin()
                    SCNTransaction.animationDuration = min(fadeDuration, 0.35)
                    SCNTransaction.animationTimingFunction = RoomMotion.presetCurve
                    coordinator.rig?.key.light?.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
                    SCNTransaction.commit()
                }
            }
        }
        coordinator.pendingMaskWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeDuration, execute: workItem)
    }

    private static func setColorBufferWriteMask(show: Bool, for name: String, in coordinator: Coordinator) {
        let mask: SCNColorMask = show ? [.red, .green, .blue, .alpha] : []
        if let materials = coordinator.allMaterialsByNode[name] {
            for material in materials {
                material.colorBufferWriteMask = mask
            }
            return
        }
        guard let node = coordinator.wallNodes[name] ?? coordinator.roomNodes[name] else { return }
        applyColorBufferWriteMask(node, shouldShow: show)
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
        var sceneRef: SCNScene?
        weak var scnView: SCNView?
        var rig: RoomLightingRig.Nodes?
        var environmentImage: CGImage?
        var appliedEnvironmentPalette: RoomEnvironmentPalette?
        var boundsCenter: SCNVector3 = SCNVector3(0, 0, 0)
        var boundsRadius: Float = 0
        var currentRenderConfig: RoomRenderConfig?
        var currentIndex: Int?
        var currentZRotation: Float?
        var currentInertiaToken: Int?
        var modelRoot: SCNNode?
        var roomNodes: [String: SCNNode] = [:]
        var wallNodes: [String: SCNNode] = [:]
        var allMaterialsByNode: [String: [SCNMaterial]] = [:]
        var texturedMaterialsByNode: [String: [SCNMaterial]] = [:]
        var visibilityGeneration = 0
        var pendingMaskWorkItem: DispatchWorkItem?
        var targetOpacities: [String: Double] = [:]
        var visibilityInitialized = false
        var wallHideWeights: [String: Double] = [:]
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

    /// Continuous per-side hide weights (0 = shown, 1 = fully hidden) for
    /// the exact camera bearing, interpolating between adjacent corner
    /// states instead of snapping to the nearest corner. Each corner's
    /// state holds within 15% of the segment ends (walls start fading
    /// about 15% away from their corners) and transitions linearly across
    /// the middle. Examples: at NE exactly, N+E = 1 and S/W = 0; midway
    /// between NW and NE (due north), N = 1 with E and W each at 0.5.
    static func sideWeights(euler: SCNVector3) -> [WallSide: Double] {
        let node = SCNNode()
        node.eulerAngles = euler
        let up = node.convertVector(SCNVector3(0, 1, 0), to: nil)
        let angle = atan2(-up.x, -up.y)
        // Same corner indexing as from(): integer part picks the segment,
        // fraction is progress from one corner toward the next.
        let phase = (angle - Float.pi / 4) / (Float.pi / 2)
        let segment = Int(floor(phase))
        let index = ((segment % 4) + 4) % 4
        var fraction = Double(phase - Float(segment))
        fraction = min(1, max(0, (fraction - 0.15) / 0.70))
        let fromSides = corners[index].wallSides
        let toSides = corners[(index + 1) % 4].wallSides
        var weights: [WallSide: Double] = [:]
        for side: WallSide in [.n, .s, .e, .w] {
            let start: Double = fromSides.contains(side) ? 1 : 0
            let end: Double = toSides.contains(side) ? 1 : 0
            weights[side] = start + (end - start) * fraction
        }
        return weights
    }
}

enum RoomMotion {
    static let dragSensitivity: Float = 0.005
    static let settleTimeConstant: Float = 0.06
    static let settleDuration: TimeInterval = 0.25
    static let presetDuration: TimeInterval = 1.2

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
