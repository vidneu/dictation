import XCTest
@testable import DictationCore

final class MemoryStorage: SettingsStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    init(_ text: String? = nil) { data = text?.data(using: .utf8) }
    func read() throws -> Data? { lock.lock(); defer { lock.unlock() }; return data }
    func write(_ d: Data) throws { lock.lock(); data = d; lock.unlock() }
}

final class SettingsTests: XCTestCase {
    func testDefaults() {
        let s = Settings()
        XCTAssertEqual(s.model, .parakeetUltra)
        XCTAssertEqual(s.previewRate, .halfSecond)
        XCTAssertTrue(s.launchAtLogin)
        XCTAssertEqual(s.commitSilence, 1.0)
        XCTAssertEqual(s.restoreDelay, 0.3)
        XCTAssertEqual(s.minSpeech, 0.5)
    }

    func testSaveAndLoadRoundTrip() throws {
        let storage = MemoryStorage()
        var s = Settings()
        s.model = .parakeetV3   // not the default, so the round trip proves it is kept
        s.previewRate = .twoSeconds
        s.launchAtLogin = false
        s.commitSilence = 1.2
        s.restoreDelay = 0.5
        s.minSpeech = 0.8
        try s.save(to: storage)
        XCTAssertEqual(Settings.load(from: storage), s)
    }

    func testMissingStorageGivesDefaults() {
        XCTAssertEqual(Settings.load(from: MemoryStorage()), Settings())
    }

    func testCorruptStorageGivesDefaults() {
        XCTAssertEqual(Settings.load(from: MemoryStorage("not json {")), Settings())
    }

    func testSettingsFromAnOlderBuildKeepKnownValues() {
        // A file written before commitSilence/restoreDelay existed, plus a key a later build adds.
        let old = #"{"model":"parakeet-v3","previewRate":1.0,"launchAtLogin":false,"someFutureKey":42}"#
        let s = Settings.load(from: MemoryStorage(old))
        XCTAssertEqual(s.model, .parakeetV3)
        XCTAssertEqual(s.previewRate, .oneSecond)
        XCTAssertFalse(s.launchAtLogin)
        XCTAssertEqual(s.commitSilence, 1.0)
        XCTAssertEqual(s.restoreDelay, 0.3)
        XCTAssertEqual(s.minSpeech, 0.5)
    }

    func testQuarterSecondPreviewRateRoundTrips() {
        let s = Settings.load(from: MemoryStorage(#"{"previewRate":0.25}"#))
        XCTAssertEqual(s.previewRate, .quarterSecond)
        XCTAssertEqual(s.segmenterConfig.previewInterval, 0.25)
    }

    func testInvalidFieldFallsBackWithoutResettingTheRest() {
        let text = #"{"model":"gone-model","previewRate":3.0,"launchAtLogin":false,"commitSilence":1.1}"#
        let s = Settings.load(from: MemoryStorage(text))
        XCTAssertEqual(s.model, .parakeetUltra)
        XCTAssertEqual(s.previewRate, .halfSecond)
        XCTAssertFalse(s.launchAtLogin)
        XCTAssertEqual(s.commitSilence, 1.1)
    }

    func testOutOfRangeValuesAreClamped() {
        let s = Settings(commitSilence: 0.0, restoreDelay: 99)
        XCTAssertEqual(s.commitSilence, Settings.commitSilenceRange.lowerBound)
        XCTAssertEqual(s.restoreDelay, Settings.restoreDelayRange.upperBound)
        XCTAssertEqual(Settings(commitSilence: .nan).commitSilence, 1.0)
        XCTAssertEqual(Settings(minSpeech: -1).minSpeech, Settings.minSpeechRange.lowerBound)
        XCTAssertEqual(Settings(minSpeech: 99).minSpeech, Settings.minSpeechRange.upperBound)
        XCTAssertEqual(Settings(minSpeech: .infinity).minSpeech, 0.5)
    }

    func testModelSwitchBlockedWhileRecording() throws {
        var s = Settings()
        XCTAssertThrowsError(try s.selectModel(.parakeetV3, isRecording: true)) {
            XCTAssertEqual($0 as? SettingsError, .modelSwitchWhileRecording)
        }
        XCTAssertEqual(s.model, .parakeetUltra)
        try s.selectModel(.parakeetUltra, isRecording: true)   // same model: no change, no error
        try s.selectModel(.parakeetV3, isRecording: false)
        XCTAssertEqual(s.model, .parakeetV3)
    }

    func testSegmenterConfigFollowsSettings() {
        let cfg = Settings(previewRate: .oneSecond, commitSilence: 1.2, minSpeech: 0.7).segmenterConfig
        XCTAssertEqual(cfg.previewInterval, 1.0)
        XCTAssertEqual(cfg.commitSilence, 1.2)
        XCTAssertEqual(cfg.minSpeech, 0.7)
    }

    func testFileStorageKeepsSettingsAcrossInstances() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/settings.json")
        try Settings(previewRate: .twoSeconds).save(to: FileSettingsStorage(url: url))
        // A new storage object (like a rebuilt app) reads the same file.
        XCTAssertEqual(Settings.load(from: FileSettingsStorage(url: url)).previewRate, .twoSeconds)
    }

    func testEverySettingHasAGermanLabelAndHelpText() throws {
        // Tests/DictationCoreTests/SettingsTests.swift -> Sources/DictationApp/de.lproj/
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DictationApp/de.lproj/Localizable.strings")
        let text = try String(contentsOf: url, encoding: .utf8)
        var entries: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: "\" = \"")
            guard parts.count == 2, parts[0].hasPrefix("\"") else { continue }
            entries[String(parts[0].dropFirst())] = String(parts[1].dropLast(2))
        }
        for key in SettingKey.allCases {
            XCTAssertFalse((entries[key.labelKey] ?? "").isEmpty, "missing label for \(key)")
            XCTAssertFalse((entries[key.helpKey] ?? "").isEmpty, "missing help for \(key)")
        }
    }
}
