import Foundation

/// Speech to text for one utterance. Implemented by FluidAudio on the Mac
/// and by fakes in tests.
public protocol Transcriber: Sendable {
    func transcribe(_ samples: [Float]) async throws -> String
}
