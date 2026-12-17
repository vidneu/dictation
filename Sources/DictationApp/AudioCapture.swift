#if os(macOS)
import AVFoundation

enum AudioCaptureError: Error {
    case noInput
    case converterUnavailable
}

/// Built-in microphone as 16 kHz mono Float32, delivered in 4096-sample chunks
/// (256 ms, the hop of FluidAudio's Silero VAD). Audio is only ever held in memory.
final class AudioCapture: @unchecked Sendable {
    static let sampleRate: Double = 16_000
    static let chunkSamples = 4096

    /// Input level 0...1 for the overlay meter; called on the audio thread.
    var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<[Float]>.Continuation?
    private var pending: [Float] = []   // only touched on the audio tap thread

    func start() throws -> AsyncStream<[Float]> {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw AudioCaptureError.noInput }
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: target) else {
            throw AudioCaptureError.converterUnavailable
        }

        var cont: AsyncStream<[Float]>.Continuation!
        let stream = AsyncStream<[Float]> { cont = $0 }
        continuation = cont
        pending = []

        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.handle(buffer, converter: converter, target: target)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            continuation?.finish()
            continuation = nil
            throw error
        }
        return stream
    }

    /// Stops capturing. Whatever is still buffered is dropped; the stream ends.
    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        continuation = nil
        pending = []
    }

    private func handle(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, target: AVAudioFormat) {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let channel = out.floatChannelData?[0] else { return }

        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        if samples.isEmpty { return }

        var sum: Float = 0
        for s in samples { sum += s * s }
        onLevel?(min(1, (sum / Float(samples.count)).squareRoot() * 8))

        pending.append(contentsOf: samples)
        while pending.count >= Self.chunkSamples {
            continuation?.yield(Array(pending.prefix(Self.chunkSamples)))
            pending.removeFirst(Self.chunkSamples)
        }
    }
}
#endif
