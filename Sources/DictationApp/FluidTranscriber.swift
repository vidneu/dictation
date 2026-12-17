#if os(macOS)
import DictationCore
import FluidAudio
import Foundation

/// Parakeet and Silero VAD, loaded once per selected model.
final class LoadedModels {
    let id: ModelID
    let asr: AsrManager
    let vad: VadManager

    init(id: ModelID, asr: AsrManager, vad: VadManager) {
        self.id = id
        self.asr = asr
        self.vad = vad
    }

    /// Loads the already downloaded model from `store` (Neural Engine compile on
    /// the first run, which can take a while). FluidAudio may fetch the small
    /// Silero VAD model if it is missing, so the network gate is open only here.
    static func load(_ id: ModelID, store: ModelStore, vadThreshold: Float) async throws -> LoadedModels {
        guard let version = store.version(for: id), let dir = store.directory(for: id) else {
            throw ModelStoreError.notSelectable
        }
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }

        let models = try await AsrModels.load(from: dir, version: version)
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        let vad = try await VadManager(config: VadConfig(defaultThreshold: vadThreshold))
        return LoadedModels(id: id, asr: asr, vad: vad)
    }
}

/// Core's `Transcriber` on top of FluidAudio's `AsrManager`.
final class FluidTranscriber: Transcriber, @unchecked Sendable {
    /// FluidAudio rejects audio shorter than 0.3 s; such blips are not words.
    static let minimumSamples = 4800

    private let asr: AsrManager

    init(asr: AsrManager) { self.asr = asr }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard samples.count >= Self.minimumSamples else { return "" }
        // Every utterance is independent: fresh decoder state each time.
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(samples, decoderState: &state)
        return result.text
    }
}
#endif
