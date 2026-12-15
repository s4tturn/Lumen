import QuartzCore
import SwiftUI
import SceneKit

// MARK: - Lighting Toggle Pill

/// Capsule glass button that switches between SceneKit's default
/// lighting and the cinematic rig. Icon (cube / cube.fill) sits
/// left of the state label ("Default" / "Cinematic"); the glyph
/// morphs and the label crossfades under a critically damped tap
/// animation — a tap earns no bounce.
private struct LightingTogglePill: View {
    @Binding var useCustomLighting: Bool
    @State private var toggleCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            // Substitution ladder, not removal: crossfade-fast under
            // Reduce Motion, smooth critically-damped otherwise.
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35)) {
                useCustomLighting.toggle()
            }
            toggleCount += 1
        } label: {
            HStack(spacing: 7) {
                Image(systemName: useCustomLighting ? "cube.fill" : "cube")
                    .font(.system(size: 16, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(useCustomLighting ? "Cinematic" : "Default")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .contentTransition(.opacity)
            }
            .frame(minHeight: 44)
        }
        // Native glass style owns material, press squish, specular
        // and hit area. Never add a second glassEffect on top —
        // glass cannot sample glass, and it reads as mud.
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .sensoryFeedback(.selection, trigger: toggleCount)
        .accessibilityLabel("Lighting style")
        .accessibilityValue(useCustomLighting ? "Cinematic" : "Default")
        .accessibilityHint("Switches between cinematic and default lighting")
    }
}

// MARK: - Room Glass Container
//
// Groups the Room page's glass surfaces (the lighting toggle) into a
// single GlassEffectContainer so they share one sampling region. This
// prevents visual disagreement when multiple glass elements are near
// each other and ensures correct morphing behavior if more glass is
// added later. Spacing is set to 24 to match the vertical gap between
// the top toggle and any future glass chrome.
private struct RoomGlassContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: 24) {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - RoomView
//
// One orthographic SceneKit view of the USDZ house. Four camera
// presets (overview + one per room); dragging spins the camera
// bearing with momentum physics, which continuously fades the
// walls facing the viewer. Tapping a room jumps to its preset.
// All SceneKit state lives in the coordinator; SwiftUI only owns
// the selected preset, the render config, and (DEBUG) the panel.

struct RoomView: View {
    /// Only a live page (current or drag target) owns a SceneKit
    /// view. A warmed-but-idle neighbour shows black and merely
    /// keeps the parsed scene warm, so neither the view's drawable
    /// nor its render threads exist until the page is needed.
    var isLive: Bool = true

    @State private var selectedCamera = 0
    @State private var shotSignal = ScreenshotSignal.shared
    /// Synced by the coordinator when a spin comes to rest (and on
    /// preset jumps); only feeds the DEBUG bearing label.
    @State private var zRotation: Float = 0
    @State private var renderConfig: RoomRenderConfig
    @State private var showDebugPanel = false
    // Time-of-day lighting follows the device clock; `previewHour`
    // is a DEBUG scrubber override (nil = follow the clock).
    @State private var timeOfDayEnabled = true
    @State private var previewHour: Double?
    @State private var clockHour: Double

    @Environment(\.scenePhase) private var scenePhase

    init(isLive: Bool = true) {
        self.isLive = isLive
        // Start already blended to the current hour — no warm flash.
        let hour = RoomTimeOfDay.currentHour()
        var config = RoomRenderConfig()
        config.applyTimeOfDay(hour: hour)
        _renderConfig = State(initialValue: config)
        _clockHour = State(initialValue: hour)
    }

    var body: some View {
        if isLive {
            liveContent
        } else {
            Color.black
                .task { RoomSceneCache.preload() }
        }
    }

    @ViewBuilder
    private var liveContent: some View {
        GeometryReader { geo in
            ZStack {
                SceneKitBridge(
                    presetIndex: selectedCamera,
                    preset: RoomPresets.all[selectedCamera],
                    renderConfig: renderConfig,
                    selection: $selectedCamera,
                    zRotation: $zRotation,
                    touchRadius: min(geo.size.width, geo.size.height) * 0.60
                )
                .equatable()
                .ignoresSafeArea()
                .background(Color.black)

                VStack {
                    HStack {
                        RoomGlassContainer {
                            LightingTogglePill(useCustomLighting: $renderConfig.useCustomLighting)
                        }
                        Spacer()
                    }
                    .padding(.top, 60)
                    .padding(.horizontal, 16)
                    Spacer()
                }

                #if DEBUG
                if !ScreenshotMode.isEnabled {
                    debugOverlay
                }
                #endif
            }
        }
        // 30s tick: re-blend from the clock. Idle cost is one
        // comparison per tick; the env image only repaints on drift.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                refreshTimeBlend()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshTimeBlend() }
        }
        .onChange(of: shotSignal.generation) { _, _ in
            if shotSignal.scenario.hasPrefix("room-preset-"),
               let index = Int(shotSignal.scenario.dropFirst("room-preset-".count)),
               RoomPresets.all.indices.contains(index) {
                selectedCamera = index
            }
        }
    }

    private func refreshTimeBlend() {
        let hour = RoomTimeOfDay.currentHour()
        clockHour = hour
        guard timeOfDayEnabled, previewHour == nil else { return }
        // Most 30s ticks land inside the environment repaint
        // tolerance; skip the assignment so SwiftUI never sees a
        // changed config (no bridge update, no re-render) for them.
        var candidate = renderConfig
        candidate.applyTimeOfDay(hour: hour)
        guard !candidate.environmentPalette.isClose(to: renderConfig.environmentPalette)
            || abs(candidate.exposureOffset - renderConfig.exposureOffset) > 0.005
        else { return }
        renderConfig = candidate
    }

    #if DEBUG
    private var debugOverlay: some View {
        ZStack(alignment: .top) {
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

            debugPanel
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var direction: RoomDirection {
        let euler = RoomPresets.all[selectedCamera].euler
        return RoomDirection.from(
            euler: SCNVector3(euler.x, euler.y, euler.z + zRotation)
        )
    }

    private var debugPanel: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button {
                withAnimation(.snappy) { showDebugPanel.toggle() }
            } label: {
                Label("Room", systemImage: "camera.aperture")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.55), in: Capsule())
            }
            .padding(.top, 50)
            .padding(.trailing, 16)

            if showDebugPanel {
                VStack(alignment: .leading, spacing: 6) {
                    // Master switch: custom rig/post vs SceneKit default.
                    Picker("Lighting", selection: $renderConfig.useCustomLighting) {
                        Text("Custom").tag(true)
                        Text("Default").tag(false)
                    }
                    .pickerStyle(.segmented)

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

                        Picker("Mood", selection: lightMoodBinding) {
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
                        debugToggle("Matte floors", \.materialRefinement)
                        debugToggle("Angled lights", \.angledLights)
                        debugToggle("Emissive lights", \.emissiveLights)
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
                    .disabled(!renderConfig.useCustomLighting)
                }
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .padding(12)
                .frame(width: 258)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .padding(.trailing, 16)
                .tint(.white)
            }
        }
    }

    private func debugToggle(_ title: String, _ keyPath: WritableKeyPath<RoomRenderConfig, Bool>) -> some View {
        Toggle(title, isOn: configBinding(keyPath))
    }

    private func configBinding<Value>(_ keyPath: WritableKeyPath<RoomRenderConfig, Value>) -> Binding<Value> {
        Binding(
            get: { renderConfig[keyPath: keyPath] },
            set: { renderConfig[keyPath: keyPath] = $0 }
        )
    }

    // Copying mood values into the config fields is essential: a plain
    // keyPath binding would only flip the enum without re-lighting.
    private var lightMoodBinding: Binding<RoomLightMood> {
        Binding(
            get: { renderConfig.lightMood },
            set: { renderConfig.applyMood($0) }
        )
    }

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
    #endif
}

// MARK: - Scene cache
//
// Parses Room.usdz off the main thread so the first visit never
// stalls a drag or the launch path. `take()` hands the parsed
// scene to exactly one bridge (the coordinator mutates it), then
// clears the slot; a cache miss falls back to a synchronous load.

nonisolated enum RoomSceneCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cachedScene: SCNScene?
    nonisolated(unsafe) private static var loadStarted = false

    private static func store(_ scene: SCNScene?) {
        lock.lock()
        cachedScene = scene
        lock.unlock()
    }

    static func preload() {
        lock.lock()
        guard cachedScene == nil, !loadStarted,
              let url = Bundle.main.url(forResource: "Room", withExtension: "usdz")
        else { lock.unlock(); return }
        loadStarted = true
        lock.unlock()

        Task.detached(priority: .userInitiated) {
            let scene = try? SCNScene(url: url, options: nil)
            store(scene)
        }
    }

    static func take() -> SCNScene? {
        lock.lock()
        defer { lock.unlock() }
        let scene = cachedScene
        cachedScene = nil
        loadStarted = false
        return scene
    }
}

// MARK: - SceneKit bridge

private final class ModelPanGestureRecognizer: UIPanGestureRecognizer {
    private(set) var startPoint: CGPoint = .zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let touch = touches.first, let view {
            startPoint = touch.location(in: view)
        }
    }
}

private struct SceneKitBridge: UIViewRepresentable {
    let presetIndex: Int
    let preset: CameraConfig
    let renderConfig: RoomRenderConfig
    @Binding var selection: Int
    @Binding var zRotation: Float
    let touchRadius: CGFloat

    // Opacity floor for wall entries: SceneKit's shadow pass
    // alpha-tests opacity (any value > 0 casts full-strength), so a
    // hidden wall keeps casting while the deferred
    // colorBufferWriteMask = [] makes it invisible in the color pass.
    static let shadowOpacityFloor = 0.001
    static let presetDuration: TimeInterval = 1.2

    func makeUIView(context: Context) -> SCNView {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.zRotation = $zRotation
        coordinator.touchRadius = touchRadius
        coordinator.currentPresetIndex = presetIndex

        let scnView = SCNView()
        scnView.backgroundColor = .black
        coordinator.scnView = scnView

        let scene = SCNScene()
        scnView.scene = scene
        coordinator.scene = scene

        if let url = Bundle.main.url(forResource: "Room", withExtension: "usdz"),
           let roomScene = RoomSceneCache.take() ?? (try? SCNScene(url: url, options: nil)) {
            let modelRoot = roomScene.rootNode
            scene.rootNode.addChildNode(modelRoot)
            coordinator.modelRoot = modelRoot
            let bounds = modelRoot.boundingSphere
            coordinator.boundsCenter = bounds.center
            coordinator.boundsRadius = bounds.radius
            coordinator.buildState(in: modelRoot)
        }

        coordinator.rig = RoomLightingRig.makeNodes()
        coordinator.rig?.all.forEach { scene.rootNode.addChildNode($0) }
        coordinator.environmentImage = RoomEnvironment.makeImage(palette: renderConfig.environmentPalette)
        coordinator.appliedPalette = renderConfig.environmentPalette

        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        cameraNode.camera = camera
        cameraNode.position = preset.position
        cameraNode.eulerAngles = euler(preset: preset, angle: 0)
        camera.orthographicScale = preset.orthographicScale
        scene.rootNode.addChildNode(cameraNode)
        scnView.pointOfView = cameraNode
        coordinator.cameraNode = cameraNode
        coordinator.applyDepthRange(preset: preset)

        // Initial look, then initial visibility (no fade at load).
        coordinator.applyRenderConfig(renderConfig)
        coordinator.applyVisibility(
            presetIndex: presetIndex,
            weights: coordinator.sideWeights(preset: preset, angle: 0),
            fadeDuration: 0
        )

        let pan = ModelPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = coordinator
        scnView.addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = coordinator
        tap.require(toFail: pan)
        scnView.addGestureRecognizer(tap)

        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.zRotation = $zRotation
        coordinator.touchRadius = touchRadius

        if coordinator.currentRenderConfig != renderConfig {
            coordinator.applyRenderConfig(renderConfig)
        }

        guard coordinator.currentPresetIndex != presetIndex else { return }
        coordinator.currentPresetIndex = presetIndex

        // A preset jump ends any free spin; the physics angle
        // carries over as the new preset's starting bearing.
        coordinator.resetPhysics()
        coordinator.applyDepthRange(preset: preset)

        let weights = coordinator.sideWeights(preset: preset, angle: coordinator.angle)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = Self.presetDuration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        coordinator.cameraNode?.position = preset.position
        coordinator.cameraNode?.eulerAngles = euler(preset: preset, angle: coordinator.angle)
        coordinator.cameraNode?.camera?.orthographicScale = preset.orthographicScale
        coordinator.applyVisibility(presetIndex: presetIndex, weights: weights, fadeDuration: Self.presetDuration)
        SCNTransaction.commit()

        coordinator.zRotation?.wrappedValue = coordinator.angle
    }

    private func euler(preset: CameraConfig, angle: Float) -> SCNVector3 {
        SCNVector3(preset.euler.x, preset.euler.y, preset.euler.z + angle)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        // Scene graph
        var scnView: SCNView?
        var scene: SCNScene?
        var cameraNode: SCNNode?
        var modelRoot: SCNNode?
        var rig: RoomLightingRig.Nodes?
        var emissiveLights: [RoomLightingRig.EmissiveLight] = []
        var materialSnapshot: [ObjectIdentifier: RoomMaterialRefinement.Record] = [:]
        var refinementApplied = false
        var environmentImage: CGImage?
        var appliedPalette: RoomEnvironmentPalette?
        /// Env-repaint throttle state (see applyRenderConfig): at
        /// most one IBL repaint + PMREM convolution per interval,
        /// with a trailing repaint so the settled palette always lands.
        private var lastEnvRepaintTime: CFTimeInterval = 0
        private var pendingEnvWorkItem: DispatchWorkItem?
        private var envReflectionsApplied: Bool?
        private let envRepaintInterval: CFTimeInterval = 0.15
        var boundsCenter = SCNVector3(0, 0, 0)
        var boundsRadius: Float = 0

        // Visibility (built once at load; see buildState)
        private(set) var entries: [VisibilityEntry] = []
        private var entryIndexByName: [String: Int] = [:]
        private var tapTargets: [ObjectIdentifier: Int] = [:]
        private var visibilityGeneration = 0
        private var pendingMaskWorkItem: DispatchWorkItem?

        struct VisibilityEntry {
            let node: SCNNode
            let isWall: Bool
            /// Room/door name for the focus test; nil for pure walls.
            let roomName: String?
            /// Wall side per preset index (nil = no fade in that preset).
            let sides: [WallSide?]
            let allMaterials: [SCNMaterial]
            let texturedMaterials: [SCNMaterial]
            var lastTarget: Double = -1
            var maskShown = false
        }

        // Applied state
        var currentRenderConfig: RoomRenderConfig?
        var currentPresetIndex = 0
        var selection: Binding<Int>?
        var zRotation: Binding<Float>?
        var touchRadius: CGFloat = 0

        // Momentum physics (the only drag model). While the finger
        // is down the bearing is a damped spring (ζ = 0.9, stiffness
        // 200) toward the finger target, with the finger's smoothed
        // velocity fed forward into damping so tracking has no lag;
        // after release it free-spins with exponential friction.
        // Integrated on a display link that runs only while the
        // finger is down or still spinning — at rest the cost is 0.
        private static let dragSensitivity: Float = 0.003
        private static let movingFactor: Float = 200
        private static let maxSpeed: Float = 8
        private static let restFriction: Float = 2

        private(set) var angle: Float = 0
        private var omega: Float = 0
        private var fingerDown = false
        private var fingerTarget: Float = 0
        private var fingerTargetVelocity: Float = 0
        private var panStartTarget: Float = 0
        private var panStartX: CGFloat = 0
        private var lastPanTime: TimeInterval = 0
        private var displayLink: CADisplayLink?
        private var lastTickTimestamp: TimeInterval = 0
        private let bearingNode = SCNNode()

        // MARK: Load-time state building

        /// Resolves rooms + every preset's wall groups, collects
        /// materials, builds visibility entries (ancestors first so
        /// a wall/door entry wins over its room entry for materials
        /// in its subtree), snapshots materials for refinement,
        /// and attaches emissive omnis with resolved entry chains.
        func buildState(in modelRoot: SCNNode) {
            var roomNodes: [String: SCNNode] = [:]
            for name in RoomNode.all {
                if let node = modelRoot.childNode(withName: name, recursively: true) {
                    roomNodes[name] = node
                }
            }

            // Wall node names are preset-scoped: a door can be the
            // north wall in one preset and the south wall in another.
            var wallNames = Set<String>()
            var sidesByName: [String: [WallSide?]] = [:]
            for (presetIdx, preset) in RoomPresets.all.enumerated() {
                guard let walls = preset.walls else { continue }
                for (side, wallConfig) in walls {
                    for name in wallConfig.nodeNames {
                        wallNames.insert(name)
                        if sidesByName[name] == nil {
                            sidesByName[name] = [WallSide?](repeating: nil, count: RoomPresets.all.count)
                        }
                        sidesByName[name]?[presetIdx] = side
                    }
                }
            }

            var wallNodes: [String: SCNNode] = [:]
            for name in wallNames {
                if let node = modelRoot.childNode(withName: name, recursively: true) {
                    node.castsShadow = true
                    wallNodes[name] = node
                }
            }

            var merged = roomNodes
            for (name, node) in wallNodes { merged[name] = node }

            let sortedNames = merged.keys.sorted {
                depth(of: merged[$0] ?? SCNNode()) < depth(of: merged[$1] ?? SCNNode())
            }
            entries = sortedNames.compactMap { name -> VisibilityEntry? in
                guard let node = merged[name] else { return nil }
                var all: [SCNMaterial] = []
                var textured: [SCNMaterial] = []
                collectMaterials(node, all: &all, textured: &textured)
                return VisibilityEntry(
                    node: node,
                    isWall: wallNodes[name] != nil,
                    roomName: RoomNode.all.contains(name) ? name : nil,
                    sides: sidesByName[name] ?? [WallSide?](
                        repeating: nil, count: RoomPresets.all.count),
                    allMaterials: all,
                    texturedMaterials: textured
                )
            }
            entryIndexByName = Dictionary(
                uniqueKeysWithValues: sortedNames.enumerated().map { ($1, $0) })

            let roomPresetIndex: [String: Int] = [
                RoomNode.livingroom: 1,
                RoomNode.bedroom: 2,
                RoomNode.kitchen: 3,
            ]
            for (name, presetIdx) in roomPresetIndex {
                if let node = roomNodes[name] {
                    tapTargets[ObjectIdentifier(node)] = presetIdx
                }
            }

            materialSnapshot = RoomMaterialRefinement.snapshot(in: modelRoot)

            emissiveLights = RoomLightingRig.addEmissiveLights(in: modelRoot)
            for i in emissiveLights.indices {
                var indices: [Int] = []
                var ancestor: SCNNode? = emissiveLights[i].source
                while let current = ancestor {
                    if let name = current.name, let idx = entryIndexByName[name] {
                        indices.append(idx)
                    }
                    ancestor = current.parent
                }
                emissiveLights[i].entryIndices = indices
            }
        }

        private func depth(of node: SCNNode) -> Int {
            var result = 0
            var current = node.parent
            while let parent = current {
                result += 1
                current = parent.parent
            }
            return result
        }

        private func collectMaterials(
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

        // MARK: Render configuration

        func applyRenderConfig(_ config: RoomRenderConfig) {
            currentRenderConfig = config
            guard let scnView, let scene, let camera = cameraNode?.camera else { return }

            // One-time view traits: only assign on change. Re-assigning
            // antialiasingMode/preferredFramesPerSecond on every
            // time-of-day tick is at best wasted work mid-scrub.
            if scnView.antialiasingMode != config.antialiasing.scnMode {
                scnView.antialiasingMode = config.antialiasing.scnMode
            }
            if scnView.autoenablesDefaultLighting == config.useCustomLighting {
                scnView.autoenablesDefaultLighting = !config.useCustomLighting
            }
            if scnView.preferredFramesPerSecond != 60 {
                scnView.preferredFramesPerSecond = 60
            }
            if scnView.rendersContinuously {
                scnView.rendersContinuously = false
            }

            if config.useCustomLighting {
                // Rig + emissive nodes must be in the graph (they are
                // removed entirely in default mode — a present-but-off
                // light suppresses SceneKit's automatic default light).
                if let rig {
                    for node in rig.all where node.parent == nil {
                        scene.rootNode.addChildNode(node)
                    }
                }
                for emissive in emissiveLights where emissive.node.parent == nil {
                    emissive.source.addChildNode(emissive.node)
                }

                // Environment: repaint + PMREM-convolve at most once
                // per `envRepaintInterval`, trailing included. During
                // a time scrub the lights/exposure/grade still update
                // every detent (cheap uniforms + one render), but IBL
                // reflections — subtle in this matte room — catch up
                // at a throttled rate instead of reconvolving per
                // detent. The 30s clock tick always repaints instantly.
                // Contents are assigned only when the image or the
                // reflections toggle actually changes; re-assigning the
                // same CGImage every apply risks a reconvolution each time.
                let drifted = appliedPalette.map {
                    !$0.isClose(to: config.environmentPalette)
                } ?? true
                if drifted {
                    if CACurrentMediaTime() - lastEnvRepaintTime >= envRepaintInterval {
                        repaintEnvironment(palette: config.environmentPalette)
                    } else {
                        scheduleEnvironmentRepaint()
                    }
                }
                if envReflectionsApplied != config.reflections {
                    scene.lightingEnvironment.contents = config.reflections ? environmentImage : nil
                    envReflectionsApplied = config.reflections
                }
                let targetEnvIntensity: CGFloat = config.reflections ? config.environmentIntensity : 0
                if scene.lightingEnvironment.intensity != targetEnvIntensity {
                    scene.lightingEnvironment.intensity = targetEnvIntensity
                }

                RoomRenderer.applyCamera(config, camera: camera)
                if let rig {
                    RoomRenderer.applyLights(config, rig: rig)
                }
                emissiveLightsEnabled = config.emissiveLights
                applyEmissiveIntensities()
            } else {
                rig?.all.forEach { $0.removeFromParentNode() }
                emissiveLights.forEach { $0.node.removeFromParentNode() }
                if envReflectionsApplied != false {
                    scene.lightingEnvironment.contents = nil
                    envReflectionsApplied = false
                }
                if scene.lightingEnvironment.intensity != 0 {
                    scene.lightingEnvironment.intensity = 0
                }
                RoomRenderer.applyDefaultCamera(camera)
            }

            let wantRefined = config.useCustomLighting && config.materialRefinement
            if wantRefined != refinementApplied {
                RoomMaterialRefinement.apply(materialSnapshot, refined: wantRefined)
                refinementApplied = wantRefined
            }

            scnView.setNeedsDisplay()
        }

        /// Repaints the IBL gradient and (when reflections are live)
        /// hands it to SceneKit. Callers gate the rate; this stays
        /// the single place that touches `lightingEnvironment.contents`.
        private func repaintEnvironment(palette: RoomEnvironmentPalette) {
            environmentImage = RoomEnvironment.makeImage(palette: palette)
            appliedPalette = palette
            lastEnvRepaintTime = CACurrentMediaTime()
            pendingEnvWorkItem?.cancel()
            pendingEnvWorkItem = nil
            if envReflectionsApplied == true {
                scene?.lightingEnvironment.contents = environmentImage
                scnView?.setNeedsDisplay()
            }
        }

        /// Trailing-edge repaint: if scrubbing outruns the throttle,
        /// land the settled palette once the interval elapses.
        private func scheduleEnvironmentRepaint() {
            guard pendingEnvWorkItem == nil else { return }
            let delay = max(envRepaintInterval - (CACurrentMediaTime() - lastEnvRepaintTime), 0)
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated {
                    pendingEnvWorkItem = nil
                    guard let config = currentRenderConfig, config.useCustomLighting else { return }
                    let drifted = appliedPalette.map {
                        !$0.isClose(to: config.environmentPalette)
                    } ?? true
                    if drifted {
                        repaintEnvironment(palette: config.environmentPalette)
                    }
                }
            }
            pendingEnvWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }

        private var emissiveLightsEnabled = true

        private func applyEmissiveIntensities() {
            for emissive in emissiveLights {
                emissive.node.light?.intensity = emissiveLightsEnabled
                    ? emissive.baseIntensity * emissive.visibilityScale
                    : 0
            }
        }

        // MARK: Camera helpers

        /// Tight depth range fitted to the loaded model. The previous
        /// ±1000 wasted depth precision that SSAO/motion blur read.
        func applyDepthRange(preset: CameraConfig) {
            guard let camera = cameraNode?.camera, boundsRadius > 0 else { return }
            let dx = preset.position.x - boundsCenter.x
            let dy = preset.position.y - boundsCenter.y
            let dz = preset.position.z - boundsCenter.z
            let range = sqrt(dx * dx + dy * dy + dz * dz) + boundsRadius + 15
            camera.zNear = -Double(range)
            camera.zFar = Double(range)
        }

        /// Per-side hide weights [n, s, e, w] for a bearing; the
        /// overview preset (no walls) always gets zeros.
        func sideWeights(preset: CameraConfig, angle: Float) -> [Double] {
            guard preset.walls != nil else { return [0, 0, 0, 0] }
            let euler = SCNVector3(
                preset.euler.x, preset.euler.y, preset.euler.z + angle)
            return RoomDirection.sideWeights(euler: euler, using: bearingNode)
        }

        // MARK: Visibility
        //
        // Target opacity = focused-room set (binary) × wall bearing
        // weight (continuous). node.opacity animates inside the
        // caller's SCNTransaction; textured materials fade via
        // material.transparency because PBR materials don't reliably
        // inherit ancestor opacity. The colorBufferWriteMask = []
        // finish is not animatable, so it is deferred until the fade
        // completes (DispatchWorkItem); showing restores it at once.
        // Walls' effective opacity is floored above the shadow pass's
        // alpha test, so wall shadows never vary with bearing.

        func applyVisibility(presetIndex: Int, weights: [Double], fadeDuration: TimeInterval) {
            let visibleNodes = RoomPresets.all[presetIndex].visibleNodes
            var hiddenIndices: [Int] = []
            var anyChanged = false

            for index in entries.indices {
                let entry = entries[index]
                var target = 1.0
                if let roomName = entry.roomName, !visibleNodes.contains(roomName) {
                    target = 0
                } else if let side = entry.sides[presetIndex] {
                    target = 1 - weights[side.rawValue]
                }
                // Unchanged entries cost one comparison per pass;
                // during a drag only the fading walls change.
                if abs(target - entry.lastTarget) < 0.0001 { continue }
                anyChanged = true

                let effective = entry.isWall
                    ? max(target, SceneKitBridge.shadowOpacityFloor)
                    : target
                entry.node.opacity = CGFloat(effective)
                if !entry.node.castsShadow { entry.node.castsShadow = true }
                if target > 0.0005 {
                    if !entry.maskShown {
                        setMask(show: true, entry: entry)
                        entries[index].maskShown = true
                    }
                } else if entry.maskShown || entry.lastTarget < 0 {
                    hiddenIndices.append(index)
                }
                for material in entry.texturedMaterials {
                    material.transparency = CGFloat(effective)
                }
                entries[index].lastTarget = target
            }

            guard anyChanged else { return }

            // Any change invalidates a pending deferred mask.
            visibilityGeneration += 1
            let generation = visibilityGeneration
            pendingMaskWorkItem?.cancel()
            pendingMaskWorkItem = nil

            // Lamps fade with their room/wall: scale by the minimum
            // target along the bulb's ancestor chain.
            if !emissiveLights.isEmpty {
                for index in emissiveLights.indices {
                    var scale: Double = 1
                    for entryIndex in emissiveLights[index].entryIndices {
                        scale = min(scale, entries[entryIndex].lastTarget)
                    }
                    emissiveLights[index].visibilityScale = CGFloat(max(scale, 0))
                }
                applyEmissiveIntensities()
            }

            guard !hiddenIndices.isEmpty else { return }
            if fadeDuration <= 0 {
                finishHide(hiddenIndices)
                return
            }
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated {
                    guard self.visibilityGeneration == generation else { return }
                    self.pendingMaskWorkItem = nil
                    self.finishHide(hiddenIndices)
                    self.scnView?.setNeedsDisplay()
                }
            }
            pendingMaskWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + fadeDuration, execute: workItem)
        }

        private func finishHide(_ indices: [Int]) {
            for index in indices {
                let entry = entries[index]
                setMask(show: false, entry: entry)
                if !entry.isWall {
                    entry.node.castsShadow = false
                }
                entries[index].maskShown = false
            }
        }

        private func setMask(show: Bool, entry: VisibilityEntry) {
            let mask: SCNColorMask = show ? [.red, .green, .blue, SCNColorMask.alpha] : []
            for material in entry.allMaterials {
                material.colorBufferWriteMask = mask
            }
        }

        // MARK: Momentum physics

        func resetPhysics() {
            fingerDown = false
            omega = 0
            fingerTarget = angle
            fingerTargetVelocity = 0
            stopPhysicsLoop()
        }

        private func startPhysicsLoop() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(physicsTick(_:)))
            // 60Hz preferred: the full HDR post chain redraws per
            // tick, and 60 is a rate the device holds without
            // thermal/memory dips (120 halves the headroom).
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLink = link
            lastTickTimestamp = 0
        }

        private func stopPhysicsLoop() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func physicsTick(_ link: CADisplayLink) {
            let dt: TimeInterval
            if lastTickTimestamp > 0 {
                dt = min(max(link.timestamp - lastTickTimestamp, 0), 0.05)
            } else {
                dt = 0
            }
            lastTickTimestamp = link.timestamp
            guard dt > 0 else { return }
            let step = Float(dt)

            if fingerDown {
                let damping = 2 * sqrt(Self.movingFactor) * 0.9
                let accel = Self.movingFactor * (fingerTarget - angle)
                    - damping * (omega - fingerTargetVelocity)
                omega += accel * step
            } else {
                omega *= exp(-Self.restFriction * step)
            }
            omega = min(max(omega, -Self.maxSpeed), Self.maxSpeed)
            let previousAngle = angle
            angle += omega * step

            // Direct drive: no binding write, no transaction, no
            // updateUIView round-trip per frame. The binding syncs
            // once, at rest (below).
            if abs(angle - previousAngle) > 1e-7 {
                let preset = RoomPresets.all[currentPresetIndex]
                cameraNode?.eulerAngles = SCNVector3(
                    preset.euler.x, preset.euler.y, preset.euler.z + angle)
                applyVisibility(
                    presetIndex: currentPresetIndex,
                    weights: sideWeights(preset: preset, angle: angle),
                    fadeDuration: 0
                )
                // The view renders on demand; ask for this tick's
                // frame explicitly instead of relying on implicit
                // invalidation from scene-graph edits.
                scnView?.setNeedsDisplay()
            }
            if !fingerDown && abs(omega) < 0.01 {
                omega = 0
                stopPhysicsLoop()
                zRotation?.wrappedValue = angle
            }
        }

        // MARK: Gestures

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let view = recognizer.view else { return false }
            let point = (recognizer as? ModelPanGestureRecognizer)?.startPoint
                ?? recognizer.location(in: view)
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            return hypot(point.x - center.x, point.y - center.y) <= touchRadius
        }

        @objc func handlePan(_ recognizer: ModelPanGestureRecognizer) {
            guard let view = recognizer.view as? SCNView else { return }
            switch recognizer.state {
            case .began:
                // Grab (possibly mid-spin): momentum carries over —
                // `angle` is authoritative mid-spin.
                fingerDown = true
                fingerTarget = angle
                fingerTargetVelocity = 0
                panStartTarget = angle
                panStartX = recognizer.location(in: view).x
                lastPanTime = CACurrentMediaTime()
                startPhysicsLoop()
            case .changed:
                let newTarget = panStartTarget
                    - Float(recognizer.location(in: view).x - panStartX) * Self.dragSensitivity
                let now = CACurrentMediaTime()
                let dt = max(Float(now - lastPanTime), 0.001)
                lastPanTime = now
                let instantVelocity = (newTarget - fingerTarget) / dt
                let blend = min(dt * 30, 1)
                fingerTargetVelocity += (instantVelocity - fingerTargetVelocity) * blend
                fingerTargetVelocity = min(
                    max(fingerTargetVelocity, -2 * Self.maxSpeed), 2 * Self.maxSpeed)
                fingerTarget = newTarget
            case .ended, .cancelled:
                // Release: no target jump — current angular velocity
                // spins down through friction in physicsTick.
                fingerDown = false
                if abs(omega) < 0.01 {
                    omega = 0
                    stopPhysicsLoop()
                    zRotation?.wrappedValue = angle
                }
            default:
                break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? SCNView, let selection else { return }
            for hit in view.hitTest(recognizer.location(in: view), options: nil) {
                var node: SCNNode? = hit.node
                while let current = node {
                    if current.opacity < 0.01 { break }
                    if let target = tapTargets[ObjectIdentifier(current)] {
                        selection.wrappedValue = selection.wrappedValue == target ? 0 : target
                        return
                    }
                    node = current.parent
                }
            }
        }
    }
}

extension SceneKitBridge: Equatable {
    // Bindings are excluded: the coordinator re-reads them on every
    // updateUIView, and equating them would either churn the view
    // on unrelated RoomView state or freeze stale bindings.
    static func == (lhs: SceneKitBridge, rhs: SceneKitBridge) -> Bool {
        lhs.presetIndex == rhs.presetIndex
            && lhs.renderConfig == rhs.renderConfig
            && lhs.touchRadius == rhs.touchRadius
    }
}

#Preview { RoomView() }
