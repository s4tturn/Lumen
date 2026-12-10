import SwiftUI

struct RoomView: View {
    var isLive: Bool = true

    @Environment(CollectionStore.self) private var completions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCredits = false
    @State private var selection: RoomScene = .bedroom
    @State private var shown: RoomScene = .bedroom
    @State private var yaw: Float = 0
    @State private var turnBase: Float = 0
    @State private var pinchTrack: Float = 1
    @State private var pinchZoom: Float = 1
    @State private var pinchBase: Float = 1
    @State private var pinchBandAnnounced = false
    @State private var isTurning = false
    @State private var isPinching = false
    @State private var slide: CGFloat = 0
    @State private var fade: Double = 1
    @State private var settleTick = 0
    @State private var pinchTick = 0
    @State private var pinchArriveTick = 0
    @State private var switchToken = 0

    #if DEBUG
    @AppStorage("debug.room.keyIntensity") private var debugKeyIntensity = 1200.0
    @AppStorage("debug.room.ambientIntensity") private var debugAmbientIntensity = 350.0
    @AppStorage("debug.room.useEnvironment") private var debugUseEnvironment = true
    @AppStorage("debug.room.environmentBrightness") private var debugEnvironmentBrightness = 0.8
    @AppStorage("debug.room.useFillLight") private var debugUseFillLight = false
    @AppStorage("debug.room.fillIntensity") private var debugFillIntensity = 400.0
    @AppStorage("debug.room.preferredFPS") private var debugPreferredFPS = 120
    @AppStorage("debug.room.rendersContinuously") private var debugRendersContinuously = false
    @AppStorage("debug.room.antialiasingSamples") private var debugAntialiasingSamples = 2
    @State private var showDebugPanel = true
    #endif

    private static let travelDistance: CGFloat = 0.3
    private static let travelRecede: CGFloat = 0.12
    private static let radiansPerPoint: Float = 0.01

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoomSceneView(
                    scene: shown, yaw: yaw, zoom: pinchZoom,
                    earned: earned, isLive: isLive, settings: renderSettings
                )
                .offset(x: slide * proxy.size.width)
                .scaleEffect(1 - abs(slide) * Self.travelRecede)
                .opacity(fade)
                .debugSurfaceBorder()

                turnHandle(diameter: proxy.size.width)

                #if DEBUG
                debugPanel
                #endif
            }
            .overlay(alignment: .top) {
                tabBar
                    .padding(.top, proxy.size.height * RoomTabMetrics.topFraction)
                    .padding(.horizontal, UIConstants.General.safeSpace)
            }
        }
        .sheet(isPresented: $showCredits) {
            CreditsSheet()
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
                .presentationBackground(.clear)
        }
        .sensoryFeedback(.selection, trigger: settleTick)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: pinchTick)
        .sensoryFeedback(.selection, trigger: pinchArriveTick)
        .accessibilityLabel("Room")
        .accessibilityAddTraits(.isHeader)
    }

    private var earned: Set<CollectionTask.ID> {
        completions.earnedTaskIDs
    }

    private var renderSettings: RoomRenderSettings {
        #if DEBUG
        RoomRenderSettings(
            keyIntensity: debugKeyIntensity,
            ambientIntensity: debugAmbientIntensity,
            useEnvironment: debugUseEnvironment,
            environmentBrightness: debugEnvironmentBrightness,
            useFillLight: debugUseFillLight,
            fillIntensity: debugFillIntensity,
            preferredFPS: debugPreferredFPS,
            rendersContinuously: debugRendersContinuously,
            antialiasingSamples: debugAntialiasingSamples
        )
        #else
        .release
        #endif
    }

    #if DEBUG
    // MARK: - Debug panel (Debug build only)

    private var debugPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Room tuning", systemImage: "slider.horizontal.3")
                    .font(.footnote.weight(.semibold))
                Spacer()
                Button {
                    withAnimation(.snappy(duration: 0.25)) { showDebugPanel.toggle() }
                } label: {
                    Image(systemName: showDebugPanel ? "chevron.down" : "chevron.up")
                        .font(.footnote.weight(.semibold))
                }
                .accessibilityLabel(showDebugPanel ? "Collapse room tuning" : "Expand room tuning")
            }

            if showDebugPanel {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        debugSlider(
                            "Key light", value: $debugKeyIntensity,
                            range: 0 ... 3000, step: 25, format: "%.0f"
                        )
                        debugSlider(
                            "Ambient", value: $debugAmbientIntensity,
                            range: 0 ... 1500, step: 25, format: "%.0f"
                        )

                        Toggle("Environment map", isOn: $debugUseEnvironment)
                            .tint(.blue)
                        debugSlider(
                            "Env brightness", value: $debugEnvironmentBrightness,
                            range: 0 ... 1.5, step: 0.05, format: "%.2f"
                        )
                        .opacity(debugUseEnvironment ? 1 : 0.35)
                        .disabled(!debugUseEnvironment)

                        Toggle("Fill light", isOn: $debugUseFillLight)
                            .tint(.blue)
                        debugSlider(
                            "Fill intensity", value: $debugFillIntensity,
                            range: 0 ... 2000, step: 25, format: "%.0f"
                        )
                        .opacity(debugUseFillLight ? 1 : 0.35)
                        .disabled(!debugUseFillLight)

                        Toggle("Render continuously", isOn: $debugRendersContinuously)
                            .tint(.blue)

                        Picker("Frame rate cap", selection: $debugPreferredFPS) {
                            Text("60").tag(60)
                            Text("120").tag(120)
                        }
                        .pickerStyle(.segmented)

                        Picker("Antialiasing", selection: $debugAntialiasingSamples) {
                            Text("Off").tag(0)
                            Text("2×").tag(2)
                            Text("4×").tag(4)
                        }
                        .pickerStyle(.segmented)

                        Button(role: .destructive) {
                            let defaults = RoomRenderSettings.release
                            debugKeyIntensity = defaults.keyIntensity
                            debugAmbientIntensity = defaults.ambientIntensity
                            debugUseEnvironment = defaults.useEnvironment
                            debugEnvironmentBrightness = defaults.environmentBrightness
                            debugUseFillLight = defaults.useFillLight
                            debugFillIntensity = defaults.fillIntensity
                            debugPreferredFPS = defaults.preferredFPS
                            debugRendersContinuously = defaults.rendersContinuously
                            debugAntialiasingSamples = defaults.antialiasingSamples
                        } label: {
                            Label("Reset to Release defaults", systemImage: "arrow.counterclockwise")
                                .font(.footnote.weight(.medium))
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
        }
        .font(.footnote)
        .padding(12)
        .frame(width: 272, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.25), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(12)
        .accessibilityElement(children: .contain)
    }

    private func debugSlider(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double>,
        step: Double, format: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .tint(.blue)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
    #endif

    // MARK: - Room tabs

    private var tabBar: some View {
        GlassEffectContainer(spacing: RoomTabMetrics.containerSpacing) {
            HStack(spacing: RoomTabMetrics.gap) {
                RoomCreditsButton(isActive: showCredits) { showCredits = true }

                ForEach(RoomScene.allCases) { room in
                    Button { select(room) } label: {
                        Image(systemName: room.symbol)
                            .symbolVariant(room == selection ? .fill : .none)
                            .font(.system(size: RoomTabMetrics.fontSize, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(
                                minWidth: RoomTabMetrics.minimumHeight,
                                minHeight: RoomTabMetrics.minimumHeight
                            )
                    }
                    .buttonStyle(
                        .glass(room == selection
                            ? .regular.tint(room.tabTint).interactive()
                            : .regular.interactive())
                    )
                    .accessibilityLabel(Text(room.title))
                    .accessibilityAddTraits(room == selection ? [.isSelected] : [])
                    .debugSurfaceBorder()
                }
            }
        }
    }

    // MARK: - Turning and pinch

    private func turnHandle(diameter: CGFloat) -> some View {
        Color.clear
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .debugSurfaceBorder(Circle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard !isPinching else { return }
                        if !isTurning {
                            isTurning = true
                            turnBase = yaw
                        }
                        yaw = turnBase + Float(value.translation.width) * Self.radiansPerPoint
                    }
                    .onEnded { value in
                        guard isTurning else { return }
                        isTurning = false
                        guard !reduceMotion else { return }
                        let carried = Float(value.velocity.width) * Self.radiansPerPoint * 0.16
                        let target = yaw + min(max(carried, -1.2), 1.2)
                        guard abs(target - yaw) > 0.0005 else { return }
                        let velocity = Double(Float(value.velocity.width) * Self.radiansPerPoint / (target - yaw))
                        withAnimation(
                            UIConstants.Animation.releaseSpring(
                                initialVelocity: velocity, reduceMotion: reduceMotion
                            )
                        ) {
                            yaw = target
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.002)
                    .onChanged { value in
                        if !isPinching {
                            isPinching = true
                            isTurning = false
                            pinchBase = pinchTrack
                        }
                        let track = pinchBase * Float(value.magnification)
                        pinchTrack = track
                        pinchZoom = Self.bandedZoom(track)
                        announceBand(track: track)
                    }
                    .onEnded { _ in
                        guard isPinching else { return }
                        isPinching = false
                        let announces = abs(pinchTrack - 1) > 0.02
                        pinchBandAnnounced = false
                        withAnimation(
                            UIConstants.Animation.reduceMotionGate(
                                UIConstants.Animation.commit, reduceMotion: reduceMotion
                            ), completionCriteria: .logicallyComplete
                        ) {
                            pinchTrack = 1
                            pinchZoom = 1
                        } completion: {
                            if announces { pinchArriveTick &+= 1 }
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Rotate room")
            .accessibilityValue("\(turnDegrees) degrees")
            .accessibilityAdjustableAction { direction in
                let step: Float = .pi / 12
                switch direction {
                case .increment: yaw += step
                case .decrement: yaw -= step
                @unknown default: break
                }
            }
    }

    private var turnDegrees: Int {
        let degrees = Int((yaw * 180 / Float.pi).rounded())
        return (degrees % 360 + 360) % 360
    }

    /// Soft resistance outside 0.75...1.5, collapsing to a hard range.
    private static func bandedZoom(_ track: Float) -> Float {
        if track > 1.5 { return min(1.5 + (track - 1.5) * 0.35, 2.2) }
        if track < 0.75 { return max(0.75 - (0.75 - track) * 0.35, 0.5) }
        return track
    }

    private func announceBand(track: Float) {
        if track < 1.47, track > 0.78 { pinchBandAnnounced = false }
        guard (track > 1.5 || track < 0.75), !pinchBandAnnounced else { return }
        pinchBandAnnounced = true
        pinchTick &+= 1
    }

    // MARK: - Switching rooms

    private func select(_ room: RoomScene) {
        guard room != selection else { return }
        selection = room
        switchToken &+= 1
        let token = switchToken
        Task { await travel(token: token) }
    }

    private func travel(token: Int) async {
        if shown == selection {
            await animate(
                UIConstants.Animation.reduceMotionGate(
                    UIConstants.Animation.commit, reduceMotion: reduceMotion
                )
            ) {
                slide = 0
                fade = 1
            }
            if token == switchToken, slide == 0, fade == 1 { settleTick &+= 1 }
            return
        }

        let out: CGFloat = RoomScene.allCases.firstIndex(of: selection) ?? 0
            > (RoomScene.allCases.firstIndex(of: shown) ?? 0) ? -1 : 1

        if reduceMotion {
            await animate(UIConstants.Animation.reduced) { fade = 0 }
        } else {
            await animate(UIConstants.Animation.commit) {
                slide = out * Self.travelDistance
                fade = 0
            }
        }
        guard token == switchToken else { return }

        shown = selection
        if !reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { slide = -out * Self.travelDistance }
        }

        await animate(
            UIConstants.Animation.reduceMotionGate(
                UIConstants.Animation.commit, reduceMotion: reduceMotion
            )
        ) {
            slide = 0
            fade = 1
        }
        guard token == switchToken, slide == 0, fade == 1 else { return }
        settleTick &+= 1
    }

    private func animate(_ animation: Animation, _ change: () -> Void) async {
        await withCheckedContinuation { continuation in
            withAnimation(animation, completionCriteria: .logicallyComplete, change) {
                continuation.resume()
            }
        }
    }
}

enum RoomTabMetrics {
    static let containerSpacing: CGFloat = 0
    static let gap: CGFloat = 6
    static let minimumHeight: CGFloat = 44
    static let fontSize: CGFloat = 17
    static let topFraction: CGFloat = 0.075
}

#Preview {
    RoomView()
        .environment(CollectionStore())
}
