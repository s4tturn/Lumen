import SwiftUI
import AVFoundation
import Observation

@MainActor
@Observable
final class AmbientEngine {
    var isPlaying = false
    var currentSource: AmbientSource?

    var volume: Float = 0.25 {
        didSet { mixer.outputVolume = volume }
    }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let mixer = AVAudioMixerNode()

    @ObservationIgnored private var bufferCache: [AmbientSource.ID: AVAudioPCMBuffer] = [:]

    @ObservationIgnored private var observations: [NotificationCenter.ObservationToken] = []
    @ObservationIgnored private var interruptedWhilePlaying = false

    nonisolated private static let sourceURLs: [AmbientSource.ID: URL] = Dictionary(
        uniqueKeysWithValues: AmbientSource.all.compactMap { source in
            source.url.map { (source.id, $0) }
        }
    )

    // The audio session and engine start lazily on first play:
    // at launch they cost an audio-daemon round-trip for a player
    // the user may never open. Observers still register now so an
    // interruption before first play is harmless (nothing plays).
    @ObservationIgnored private var isEngineStarted = false

    init() {
        currentSource = AmbientSource.all.first
        observeSession()
        observeRouteChanges()
    }

    private func ensureEngineStarted() {
        guard !isEngineStarted else { return }
        isEngineStarted = true
        configureSession()
        configureEngine()
    }

    /// Set when play was requested before the buffer finished
    /// decoding; cleared by pause/stop so a late decode never
    /// starts playback the user already cancelled.
    @ObservationIgnored private var pendingPlaySourceID: AmbientSource.ID?

    /// Decodes off the main actor (a loop is seconds of AAC →
    /// tens of MB of PCM; decoding on tap would freeze the UI).
    /// The result is cached only if the source is still current
    /// (buffers are single-entry — see `load`), and playback
    /// starts only if a play is still pending for it.
    @ObservationIgnored private var decodingIDs: Set<AmbientSource.ID> = []

    private func decodeInBackground(_ id: AmbientSource.ID) {
        guard bufferCache[id] == nil, !decodingIDs.contains(id) else { return }
        decodingIDs.insert(id)
        Task.detached(priority: .userInitiated) { [weak self] in
            let decoded = Self.decode(id)
            await MainActor.run { [weak self] in
                guard let self else { return }
                decodingIDs.remove(id)
                if let decoded {
                    if currentSource?.id == id { bufferCache[id] = decoded }
                    if pendingPlaySourceID == id {
                        pendingPlaySourceID = nil
                        startBuffer(decoded)
                    }
                } else {
                    // Decode failed silently — clear the pending play request
                    // so the user isn't left wondering why Play does nothing.
                    if pendingPlaySourceID == id {
                        pendingPlaySourceID = nil
                    }
                }
            }
        }
    }

    private func startBuffer(_ buffer: AVAudioPCMBuffer) {
        playerNode.scheduleBuffer(buffer, at: nil, options: .loops)
        do {
            try playerNode.playAudio()
        } catch {
            return
        }
        isPlaying = true
    }

    private nonisolated static func decode(_ id: AmbientSource.ID) -> AVAudioPCMBuffer? {
        guard let url = sourceURLs[id] else { return nil }
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(file.length)
        ) else { return nil }
        try? file.read(into: buffer)
        return buffer
    }

    private func configureEngine() {
        engine.attach(mixer)
        engine.attach(playerNode)
        do {
            try engine.connectNode(playerNode, to: mixer, format: nil)
            try engine.connectNode(mixer, to: engine.mainMixerNode, format: nil)
        } catch {
            return
        }
        mixer.outputVolume = volume
        try? engine.start()
    }

    func load(_ source: AmbientSource) {
        stop()
        currentSource = source
        // Decoded loops are tens of MB each; keep only the current
        // source's buffer resident instead of all three forever.
        bufferCache = bufferCache.filter { $0.key == source.id }
    }

    func play() {
        guard let source = currentSource ?? AmbientSource.all.first else { return }
        ensureEngineStarted()
        if playerNode.isPlaying { playerNode.stop() }

        if let buf = bufferCache[source.id] {
            startBuffer(buf)
        } else {
            pendingPlaySourceID = source.id
            decodeInBackground(source.id)
        }
    }

    func pause() {
        pendingPlaySourceID = nil
        playerNode.pause()
        isPlaying = false
    }

    func stop() {
        pendingPlaySourceID = nil
        playerNode.stop()
        isPlaying = false
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func select(_ source: AmbientSource) {
        let wasPlaying = isPlaying
        load(source)
        if wasPlaying { play() }
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
        }
    }

    private func observeSession() {
        let session = AVAudioSession.sharedInstance()
        observations = [
            NotificationCenter.default.addObserver(of: session, for: .didBecomeInactive) {
                [weak self] _ in
                guard let self else { return }
                self.interruptedWhilePlaying = self.isPlaying
                if self.isPlaying { self.pause() }
            },
            NotificationCenter.default.addObserver(of: session, for: .resumptionRecommendation) {
                [weak self] (message: AVAudioSession.ResumptionRecommendationMessage) in
                guard let self, self.interruptedWhilePlaying else { return }
                self.interruptedWhilePlaying = false
                guard message.recommendation == .shouldResume else { return }
                Task { @MainActor in
                    if (try? await session.activate(options: [])) == true {
                        self.play()
                    }
                }
            }
        ]
    }

    private func observeRouteChanges() {
        let session = AVAudioSession.sharedInstance()
        Task { @MainActor [weak self] in
            for await notification in NotificationCenter.default.notifications(
                named: AVAudioSession.routeChangeNotification,
                object: session
            ) {
                guard let self else { return }
                self.handleRouteChange(notification)
            }
        }
    }

    private func handleRouteChange(_ notification: Notification) {
        guard let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
        else { return }

        if reason == .oldDeviceUnavailable, isPlaying {
            pause()
        } else if reason == .newDeviceAvailable, interruptedWhilePlaying {
            // Device reconnected after interruption — resume if we're supposed to be playing.
            interruptedWhilePlaying = false
            play()
        }
    }
}
