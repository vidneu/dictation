import Foundation

public enum PreviewRate: Double, Codable, CaseIterable, Sendable {
    /// One preview per 4096-sample audio chunk (0.256 s): the shortest that changes anything.
    case quarterSecond = 0.25
    case halfSecond = 0.5
    case oneSecond = 1.0
    case twoSeconds = 2.0
}

/// Every setting the user can change. Each has a label and a help text in
/// the German strings file (`settings.<key>.label` / `.help`).
public enum SettingKey: String, CaseIterable, Sendable {
    case model
    case previewRate
    case launchAtLogin
    case commitSilence
    case restoreDelay
    case minSpeech

    public var labelKey: String { "settings.\(rawValue).label" }
    public var helpKey: String { "settings.\(rawValue).help" }
}

public enum SettingsError: Error, Equatable {
    case modelSwitchWhileRecording
}

/// User settings. Stored in a file under Application Support, outside the app
/// bundle, so rebuilds and updates keep them. Decoding is forgiving: a missing,
/// unknown or invalid field falls back to its default instead of resetting everything.
public struct Settings: Codable, Equatable, Sendable {
    public static let defaultCommitSilence = 1.0
    public static let defaultRestoreDelay = 0.3
    public static let defaultMinSpeech = 0.5
    /// Sanity bounds, not product rules: the commit pause must stay above the
    /// 0.3 s breath pause; the restore delay must be a small non-negative time.
    public static let commitSilenceRange = 0.4...5.0
    public static let restoreDelayRange = 0.0...5.0
    public static let minSpeechRange = 0.0...3.0

    public var model: ModelID
    public var previewRate: PreviewRate
    public var launchAtLogin: Bool
    public var commitSilence: Double
    public var restoreDelay: Double
    public var minSpeech: Double

    public init(
        model: ModelID = .parakeetUltra,
        previewRate: PreviewRate = .halfSecond,
        launchAtLogin: Bool = true,
        commitSilence: Double = Settings.defaultCommitSilence,
        restoreDelay: Double = Settings.defaultRestoreDelay,
        minSpeech: Double = Settings.defaultMinSpeech
    ) {
        self.model = model
        self.previewRate = previewRate
        self.launchAtLogin = launchAtLogin
        self.commitSilence = Settings.clamp(commitSilence, Settings.commitSilenceRange, fallback: Settings.defaultCommitSilence)
        self.restoreDelay = Settings.clamp(restoreDelay, Settings.restoreDelayRange, fallback: Settings.defaultRestoreDelay)
        self.minSpeech = Settings.clamp(minSpeech, Settings.minSpeechRange, fallback: Settings.defaultMinSpeech)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? {
            try? c.decodeIfPresent(T.self, forKey: key)
        }
        self.init(
            model: value(.model) ?? .parakeetUltra,
            previewRate: value(.previewRate) ?? .halfSecond,
            launchAtLogin: value(.launchAtLogin) ?? true,
            commitSilence: value(.commitSilence) ?? Settings.defaultCommitSilence,
            restoreDelay: value(.restoreDelay) ?? Settings.defaultRestoreDelay,
            minSpeech: value(.minSpeech) ?? Settings.defaultMinSpeech
        )
    }

    private static func clamp(_ v: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard v.isFinite else { return fallback }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    /// F11: the model can only be switched while not recording.
    public mutating func selectModel(_ id: ModelID, isRecording: Bool) throws {
        if isRecording && id != model { throw SettingsError.modelSwitchWhileRecording }
        model = id
    }

    /// The segmenter configuration these settings produce.
    public var segmenterConfig: SegmenterConfig {
        SegmenterConfig(previewInterval: previewRate.rawValue, commitSilence: commitSilence, minSpeech: minSpeech)
    }
}

public protocol SettingsStorage: Sendable {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

/// A JSON file, e.g. `~/Library/Application Support/<appName>/settings.json`.
public struct FileSettingsStorage: SettingsStorage {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static func defaultURL(appName: String) throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    public func read() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    public func write(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

extension Settings {
    /// Missing or unreadable storage gives the defaults.
    public static func load(from storage: SettingsStorage) -> Settings {
        guard let data = try? storage.read(), let settings = try? JSONDecoder().decode(Settings.self, from: data) else {
            return Settings()
        }
        return settings
    }

    public func save(to storage: SettingsStorage) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try storage.write(try encoder.encode(self))
    }
}
