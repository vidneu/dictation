import Foundation

public struct SegmenterConfig: Sendable, Equatable {
    public var previewInterval: Double   // F15 setting: 0.5, 1, 2 s
    public var commitSilence: Double     // pause that ends a sentence
    public var breathPause: Double       // pause allowed for a forced split
    public var maxUtterance: Double      // stay under Parakeet's ~15 s window
    public var sampleRate: Int

    public init(
        previewInterval: Double = 0.5,
        commitSilence: Double = 1.0,
        breathPause: Double = 0.3,
        maxUtterance: Double = 14.0,
        sampleRate: Int = 16_000
    ) {
        self.previewInterval = previewInterval
        self.commitSilence = commitSilence
        self.breathPause = breathPause
        self.maxUtterance = maxUtterance
        self.sampleRate = sampleRate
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
            return []
        }

        frames.append(Frame(time: time, samples: frame, isSpeech: isSpeech))
        if isSpeech {
            silenceStart = nil
        } else if silenceStart == nil {
            silenceStart = frames.count - 1
        }

        if let s = silenceStart {
            let silence = end - frames[s].time
            if silence >= config.commitSilence {
                let samples = Self.flatten(frames[..<s])
                reset()
                return [.commit(samples: samples)]
            }
            if silence >= config.breathPause {
                breath = (s, frames.count)
            }
        }

        if end - frames[0].time >= config.maxUtterance {
            return forceSplit()
        }

        if isSpeech && end - lastPreview >= config.previewInterval {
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
                var i = frames.count
                while i > 0 && !frames[i - 1].isSpeech { i -= 1 }
                silenceStart = (i == frames.count) ? nil : i
            }
            return [.forcedSplit(samples: first)]
        }
        let cut = silenceStart ?? frames.count
        let samples = Self.flatten(frames[..<cut])
        reset()
        return [.forcedSplit(samples: samples)]
    }

    // flush on toolbar click
    public func stop() -> [SegmenterEvent] {
        guard !frames.isEmpty else { return [] }
        let cut = silenceStart ?? frames.count
        let samples = Self.flatten(frames[..<cut])
        reset()
        return [.commit(samples: samples)]
    }
}
