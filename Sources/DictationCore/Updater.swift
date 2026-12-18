import Foundation

public enum BuildResult: Sendable, Equatable {
    case success(appURL: URL)
    case failure(log: String)   // compiler output only, never dictated text
}

/// Finds the newest version whose CI check passed (nil if there is none).
public protocol UpdateSource: Sendable {
    func latestPassingTag() async throws -> String?
}

/// Fetches the tag, builds into a staging folder and signs the app.
/// `progress` may be called from any thread while the build runs.
public protocol AppBuilder: Sendable {
    func build(tag: String, progress: @escaping @Sendable (UpdateProgress) -> Void) async -> BuildResult
}

/// `install` must be atomic: when it throws, the current app is untouched.
/// On success it keeps the previous app as the backup that `rollback` restores.
public protocol AppInstaller: Sendable {
    func install(_ app: URL) throws
    func rollback() throws
}

public enum UpdateError: Error, Equatable {
    case recordingInProgress
    case updateInProgress
    case noUpdateAvailable
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case available(tag: String)
    case building(tag: String)
    /// Built, but a recording is running: the swap happens after it stops.
    case waitingForRecordingToStop(tag: String, app: URL)
    case installed(tag: String)
    /// The old version keeps running. `log` is what the failure window shows.
    case failed(tag: String, log: String)
}

/// Numeric version parsed from a tag such as "v1.2.0" or "1.2".
public struct AppVersion: Comparable, Sendable {
    public let parts: [Int]

    public init?(_ text: String) {
        var s = Substring(text)
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        let numbers = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, !numbers.contains(where: { $0 == nil }) else { return nil }
        parts = numbers.compactMap { $0 }
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        for i in 0..<n {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

/// Decides when an update may run, in what order the steps happen and what
/// the failure window shows. All side effects sit behind the protocols.
public actor Updater {
    private let currentVersion: String
    private let source: UpdateSource
    private let builder: AppBuilder
    private let installer: AppInstaller
    private let isRecording: @Sendable () async -> Bool

    public private(set) var state: UpdateState = .idle

    public init(
        currentVersion: String,
        source: UpdateSource,
        builder: AppBuilder,
        installer: AppInstaller,
        isRecording: @escaping @Sendable () async -> Bool
    ) {
        self.currentVersion = currentVersion
        self.source = source
        self.builder = builder
        self.installer = installer
        self.isRecording = isRecording
    }

    private var isBusy: Bool {
        switch state {
        case .building, .waitingForRecordingToStop: return true
        default: return false
        }
    }

    /// At launch and every 24 h. A source error is thrown and leaves the state alone.
    @discardableResult
    public func checkForUpdate() async throws -> UpdateState {
        guard !isBusy else { return state }
        guard let tag = try await source.latestPassingTag(),
              let latest = AppVersion(tag), let current = AppVersion(currentVersion),
              latest > current else {
            state = .idle
            return state
        }
        state = .available(tag: tag)
        return state
    }

    /// The user clicked the update item (or "Erneut versuchen"). Never starts while recording.
    /// `progress` receives rough build progress for the update window.
    @discardableResult
    public func startUpdate(
        progress: @escaping @Sendable (UpdateProgress) -> Void = { _ in }
    ) async throws -> UpdateState {
        if isBusy { throw UpdateError.updateInProgress }
        if await isRecording() { throw UpdateError.recordingInProgress }
        let tag: String
        switch state {
        case .available(let t), .failed(let t, _): tag = t
        default: throw UpdateError.noUpdateAvailable
        }

        state = .building(tag: tag)
        progress(UpdateProgress(phase: .preparing))
        switch await builder.build(tag: tag, progress: progress) {
        case .failure(let log):
            state = .failed(tag: tag, log: log)
        case .success(let app):
            if await isRecording() {
                state = .waitingForRecordingToStop(tag: tag, app: app)
            } else {
                progress(UpdateProgress(phase: .installing))
                install(app, tag: tag)
            }
        }
        return state
    }

    /// Call when a recording ends: completes an install that was waiting for it.
    @discardableResult
    public func recordingStopped() async -> UpdateState {
        guard case .waitingForRecordingToStop(let tag, let app) = state else { return state }
        if await isRecording() { return state }
        install(app, tag: tag)
        return state
    }

    /// "Vorherige Version wiederherstellen". Not while recording or building.
    public func rollback() async throws {
        if isBusy { throw UpdateError.updateInProgress }
        if await isRecording() { throw UpdateError.recordingInProgress }
        try installer.rollback()
        state = .idle
    }

    private func install(_ app: URL, tag: String) {
        do {
            try installer.install(app)
            state = .installed(tag: tag)
        } catch {
            // install is atomic by contract: the old app is still in place.
            state = .failed(tag: tag, log: String(describing: error))
        }
    }
}
