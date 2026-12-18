import Foundation

public struct SegmenterConfig: Sendable, Equatable {
    public var previewInterval: Double   // F15 setting: 0.25, 0.5, 1, 2 s
    public var commitSilence: Double     // pause that ends a sentence
    public var breathPause: Double       // pause allowed for a forced split
    public var maxUtterance: Double      // stay under Parakeet's ~15 s window
    public var sampleRate: Int
    /// Seconds of actual speech an utterance needs; shorter ones (clicks, breaths) are dropped.
    public var minSpeech: Double

    public init(
        previewInterval: Double = 0.5,
        commitSilence: Double = 1.0,
        breathPause: Double = 0.3,
        maxUtterance: Double = 14.0,
        sampleRate: Int = 16_000,
        minSpeech: Double = 0.5
    ) {
        self.previewInterval = previewInterval
        self.commitSilence = commitSilence
        self.breathPause = breathPause
        self.maxUtterance = maxUtterance
        self.sampleRate = sampleRate
        self.minSpeech = minSpeech
    }
}

public enum SegmenterEvent: Sendable, Equatable {
    case preview(samples: [Float])      // re-transcribe for the overlay
    case commit(samples: [Float])       // final pass, then paste
    case forcedSplit(samples: [Float])  // long sentence cut at a breath pause
}

/// Pause-based segmenter. Pure state machine, no I/O.
///
/// Mirrors harness/segmenter_sim.py step for step; both run
/// Tests/fixtures/segmenter-cases.json.
///
/// - Silence before the first speech frame is dropped.
/// - While an utterance is open, a `preview` is emitted every `previewInterval`
///   seconds, on speech frames only.
/// - After `commitSilence` seconds of silence the utterance is committed
///   (trailing silence is not part of the samples).
/// - A silence of at least `breathPause` seconds inside an utterance is
///   remembered as a possible split point (the latest one wins).
/// - When the open utterance reaches `maxUtterance` seconds it is split at that
///   remembered pause (`forcedSplit`; the audio after the pause stays open).
///   With no such pause it is cut hard at that moment (no overlap).
/// - `stop()` commits whatever is open.
/// - An utterance with less than `minSpeech` seconds of actual speech frames
///   (a keyboard click, a breath) is dropped and gets no previews. Utterances
///   that continue a forced split are exempt, so no tail words are lost.
public final class Segmenter {
    private struct Frame {
        let time: Double
        let samples: [Float]
        let isSpeech: Bool
    }

    private let config: SegmenterConfig
    private var frames: [Frame] = []
    private var lastPreview = 0.0
    private var silenceStart: Int?
    private var breath: (start: Int, end: Int)?
    private var speechSeconds = 0.0
    private var exempt = false          // this utterance continues a forced split
    private var pendingExempt = false   // the next utterance continues a hard cut

    public init(config: SegmenterConfig) {
        self.config = config
    }

    private func reset() {
        frames = []
        silenceStart = nil
        breath = nil
    }

    private static func flatten(_ frames: ArraySlice<Frame>) -> [Float] {
        var out: [Float] = []
        for f in frames { out.append(contentsOf: f.samples) }
        return out
    }

    // frame = ~30 ms of audio; isSpeech from the VAD
    public func push(frame: [Float], isSpeech: Bool, at time: Double) -> [SegmenterEvent] {
        let end = time + Double(frame.count) / Double(config.sampleRate)

        if frames.isEmpty {
            guard isSpeech else { return [] }
            frames = [Frame(time: time, samples: frame, isSpeech: true)]
            lastPreview = time
            silenceStart = nil
            breath = nil
            speechSeconds = Double(frame.count) / Double(config.sampleRate)
            exempt = pendingExempt
            pendingExempt = false
            return []
        }

        frames.append(Frame(time: time, samples: frame, isSpeech: isSpeech))
        if isSpeech {
            speechSeconds += Double(frame.count) / Double(config.sampleRate)
            silenceStart = nil
        } else if silenceStart == nil {
            silenceStart = frames.count - 1
        }

        if let s = silenceStart {
            let silence = end - frames[s].time
            if silence >= config.commitSilence {
                let samples = Self.flatten(frames[..<s])
                let keep = exempt || speechSeconds >= config.minSpeech
                reset()
                return keep ? [.commit(samples: samples)] : []
            }
            if silence >= config.breathPause {
                breath = (s, frames.count)
            }
        }

        if end - frames[0].time >= config.maxUtterance {
            return forceSplit()
        }

        let enough = exempt || speechSeconds >= config.minSpeech
        if isSpeech && enough && end - lastPreview >= config.previewInterval {
            lastPreview = end
            return [.preview(samples: Self.flatten(frames[...]))]
        }
        return []
    }

    private func forceSplit() -> [SegmenterEvent] {
        if let b = breath {
            let first = Self.flatten(frames[..<b.start])
            frames = Array(frames[b.end...])
            breath = nil
            if frames.isEmpty {
                reset()
            } else {
                exempt = true
                let rate = Double(config.sampleRate)
                speechSeconds = frames.filter { $0.isSpeech }.reduce(0.0) { $0 + Double($1.samples.count) / rate }
                var i = frames.count
                while i > 0 && !frames[i - 1].isSpeech { i -= 1 }
                silenceStart = (i == frames.count) ? nil : i
            }
            return [.forcedSplit(samples: first)]
        }
        let cut = silenceStart ?? frames.count
        let samples = Self.flatten(frames[..<cut])
        let continues = silenceStart == nil   // cut in the middle of speech
        reset()
        pendingExempt = continues
        return [.forcedSplit(samples: samples)]
    }

    // flush on toolbar click
    public func stop() -> [SegmenterEvent] {
        guard !frames.isEmpty else { return [] }
        let cut = silenceStart ?? frames.count
        let samples = Self.flatten(frames[..<cut])
        let keep = exempt || speechSeconds >= config.minSpeech
        reset()
        pendingExempt = false
        return keep ? [.commit(samples: samples)] : []
    }
}
