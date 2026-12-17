#if os(macOS)
import DictationCore
import FluidAudio
import Foundation
import os

/// One dictation session: audio chunks -> VAD -> Segmenter -> Parakeet ->
/// PostProcessor -> callbacks. Strictly sequential, so sentences keep their order.
/// Transcript text only flows through the callbacks; it is never logged or stored.
final class DictationPipeline {
    /// Silero speech probability from which a chunk counts as speech.
    static let vadThreshold: Float = 0.5

    private let models: LoadedModels
    private let transcriber: FluidTranscriber
    private let settings: AppSettings
    private let rules: TextRules
    private let log = Logger(subsystem: "de.dictation.app", category: "pipeline")

    private(set) var committedCount = 0
    private(set) var pastedCount = 0

    init(models: LoadedModels, settings: AppSettings, rules: TextRules) {
        self.models = models
        self.transcriber = FluidTranscriber(asr: models.asr)
        self.settings = settings
        self.rules = rules
    }

    /// Runs until `chunks` ends (the capture was stopped), then flushes the open sentence.
    func run(
        chunks: AsyncStream<[Float]>,
        onPreview: @escaping @MainActor (String) -> Void,
        onCommit: @escaping @MainActor (String) -> Bool,
        onError: @escaping @MainActor (String) -> Void
    ) async {
        var processor = PostProcessor(rules: rules)
        let segmenter = Segmenter(config: settings.segmenterConfig)
        var vadState = await models.vad.makeStreamState()
        var clock = 0.0

        func handle(_ events: [SegmenterEvent]) async {
            for event in events {
                switch event {
                case .preview(let samples):
                    do {
                        let text = try await transcriber.transcribe(samples)
                        var preview = processor          // copy: previews must not change the real state
                        await onPreview(preview.process(text))
                    } catch {
                        await onError(L10n.text("error.transcription"))
                    }
                case .commit(let samples), .forcedSplit(let samples):
                    committedCount += 1
                    do {
                        let text = try await transcriber.transcribe(samples)
                        let out = processor.process(text)
                        if !out.isEmpty, await onCommit(out) { pastedCount += 1 }
                    } catch {
                        await onError(L10n.text("error.transcription"))
                    }
                }
            }
        }

        for await chunk in chunks {
            do {
                let result = try await models.vad.processStreamingChunk(chunk, state: vadState)
                vadState = result.state
                let isSpeech = result.probability >= Self.vadThreshold
                let events = segmenter.push(frame: chunk, isSpeech: isSpeech, at: clock)
                clock += Double(chunk.count) / 16_000
                await handle(events)
            } catch {
                await onError(L10n.text("error.audio"))
            }
        }
        await handle(segmenter.stop())
        // Counts only, to spot dropped sentences during testing.
        log.info("sentences: \(self.committedCount), pasted: \(self.pastedCount)")
    }
}
#endif
