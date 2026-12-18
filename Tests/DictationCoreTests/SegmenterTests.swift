import XCTest
@testable import DictationCore

final class SegmenterTests: XCTestCase {
    private static let frameSize = 480   // 30 ms at 16 kHz
    private static let rate = 16_000

    private struct ConfigOverrides: Decodable {
        var previewInterval: Double?
        var commitSilence: Double?
        var breathPause: Double?
        var maxUtterance: Double?
        var minSpeech: Double?

        enum CodingKeys: String, CodingKey {
            case previewInterval = "preview_interval"
            case commitSilence = "commit_silence"
            case breathPause = "breath_pause"
            case maxUtterance = "max_utterance"
            case minSpeech = "min_speech"
        }
    }

    private struct Expected: Decodable, Equatable {
        let type: String
        let at: Int
        let first: Int
        let frames: Int
    }

    private struct Case: Decodable {
        let name: String
        let config: ConfigOverrides?
        let timeline: [[TimelineItem]]
        let stop: Bool?
        let expected: [Expected]
    }

    /// A timeline entry is ["speech", 20]: a string or a number.
    private enum TimelineItem: Decodable {
        case state(String)
        case count(Int)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Int.self) { self = .count(n) } else { self = .state(try c.decode(String.self)) }
        }
    }

    private func loadCases() throws -> [Case] {
        // Tests/DictationCoreTests/SegmenterTests.swift -> Tests/fixtures/
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures/segmenter-cases.json")
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    private func describe(_ event: SegmenterEvent, at: Int) -> Expected? {
        let (type, samples): (String, [Float])
        switch event {
        case .preview(let s): (type, samples) = ("preview", s)
        case .commit(let s): (type, samples) = ("commit", s)
        case .forcedSplit(let s): (type, samples) = ("forcedSplit", s)
        }
        guard !samples.isEmpty, samples.count % Self.frameSize == 0 else { return nil }
        let first = Int(samples[0])
        let frames = samples.count / Self.frameSize
        // Every event must be a contiguous run of fixture frames.
        for j in 0..<frames {
            for k in 0..<Self.frameSize where samples[j * Self.frameSize + k] != Float(first + j) {
                return nil
            }
        }
        return Expected(type: type, at: at, first: first, frames: frames)
    }

    private func run(_ c: Case) -> [Expected?] {
        var config = SegmenterConfig()
        if let o = c.config {
            if let v = o.previewInterval { config.previewInterval = v }
            if let v = o.commitSilence { config.commitSilence = v }
            if let v = o.breathPause { config.breathPause = v }
            if let v = o.maxUtterance { config.maxUtterance = v }
            if let v = o.minSpeech { config.minSpeech = v }
        }
        let segmenter = Segmenter(config: config)
        var out: [Expected?] = []
        var index = 0
        for entry in c.timeline {
            guard entry.count == 2, case .state(let state) = entry[0], case .count(let count) = entry[1] else {
                XCTFail("bad timeline entry in \(c.name)")
                return out
            }
            for _ in 0..<count {
                let frame = [Float](repeating: Float(index), count: Self.frameSize)
                let time = Double(index * Self.frameSize) / Double(Self.rate)
                for e in segmenter.push(frame: frame, isSpeech: state == "speech", at: time) {
                    out.append(describe(e, at: index))
                }
                index += 1
            }
        }
        if c.stop == true {
            for e in segmenter.stop() { out.append(describe(e, at: -1)) }
        }
        return out
    }

    func testDefaultsMatchThePlan() {
        let cfg = SegmenterConfig()
        XCTAssertEqual(cfg.previewInterval, 0.5)
        XCTAssertEqual(cfg.commitSilence, 1.0)
        XCTAssertEqual(cfg.breathPause, 0.3)
        XCTAssertEqual(cfg.maxUtterance, 14.0)
        XCTAssertEqual(cfg.sampleRate, 16_000)
        XCTAssertEqual(cfg.minSpeech, 0.5)
    }

    func testSharedFixtures() throws {
        let cases = try loadCases()
        XCTAssertGreaterThanOrEqual(cases.count, 30)
        for c in cases {
            XCTAssertEqual(run(c), c.expected.map { Optional($0) }, "case: \(c.name)")
        }
    }
}
