import XCTest
@testable import DictationCore

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

private struct FakeSource: UpdateSource {
    var tag: String?
    var error: Error?
    func latestPassingTag() async throws -> String? {
        if let error { throw error }
        return tag
    }
}

private final class FakeBuilder: AppBuilder, @unchecked Sendable {
    private let lock = NSLock()
    private var _built: [String] = []
    var result: BuildResult
    var duringBuild: (@Sendable () -> Void)?
    init(_ result: BuildResult) { self.result = result }
    var built: [String] { lock.lock(); defer { lock.unlock() }; return _built }
    private func record(_ tag: String) { lock.lock(); _built.append(tag); lock.unlock() }
    var reports: [UpdateProgress] = []
    func build(tag: String, progress: @escaping @Sendable (UpdateProgress) -> Void) async -> BuildResult {
        record(tag)
        for p in reports { progress(p) }
        duringBuild?()
        return result
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [UpdateProgress] = []
    var items: [UpdateProgress] { lock.lock(); defer { lock.unlock() }; return _items }
    func append(_ p: UpdateProgress) { lock.lock(); _items.append(p); lock.unlock() }
}

private struct InstallError: Error, CustomStringConvertible { var description: String { "disk full" } }

private final class FakeInstaller: AppInstaller, @unchecked Sendable {
    private let lock = NSLock()
    private var _installed: [URL] = []
    private var _rollbacks = 0
    var failInstall = false
    var installed: [URL] { lock.lock(); defer { lock.unlock() }; return _installed }
    var rollbacks: Int { lock.lock(); defer { lock.unlock() }; return _rollbacks }
    func install(_ app: URL) throws {
        if failInstall { throw InstallError() }
        lock.lock(); _installed.append(app); lock.unlock()
    }
    func rollback() throws { lock.lock(); _rollbacks += 1; lock.unlock() }
}

final class UpdaterTests: XCTestCase {
    private let app = URL(fileURLWithPath: "/tmp/staging/Dictation.app")

    private func make(
        current: String = "1.1.0",
        tag: String? = "v1.2.0",
        build: BuildResult? = nil,
        recording: Flag = Flag(),
        installer: FakeInstaller = FakeInstaller(),
        sourceError: Error? = nil
    ) -> (Updater, FakeBuilder, FakeInstaller) {
        let builder = FakeBuilder(build ?? .success(appURL: app))
        let updater = Updater(
            currentVersion: current,
            source: FakeSource(tag: tag, error: sourceError),
            builder: builder,
            installer: installer,
            isRecording: { recording.isSet }
        )
        return (updater, builder, installer)
    }

    func testVersionComparison() {
        XCTAssertTrue(AppVersion("v1.2.0")! > AppVersion("1.1.9")!)
        XCTAssertTrue(AppVersion("1.10")! > AppVersion("1.9.5")!)
        XCTAssertEqual(AppVersion("1.2"), AppVersion("v1.2.0"))
        XCTAssertNil(AppVersion("nightly"))
        XCTAssertNil(AppVersion("1.x"))
    }

    func testNewerTagIsOffered() async throws {
        let (u, _, _) = make()
        let state = try await u.checkForUpdate()
        XCTAssertEqual(state, .available(tag: "v1.2.0"))
    }

    func testSameOlderOrMissingTagOffersNothing() async throws {
        for tag in [nil, "v1.1.0", "v1.0.0", "garbage"] as [String?] {
            let (u, _, _) = make(tag: tag)
            let state = try await u.checkForUpdate()
            XCTAssertEqual(state, .idle, "tag \(String(describing: tag))")
        }
    }

    func testSourceErrorIsThrownAndStateKept() async {
        let (u, _, _) = make(sourceError: InstallError())
        do { _ = try await u.checkForUpdate(); XCTFail("should throw") } catch {}
        let state = await u.state
        XCTAssertEqual(state, .idle)
    }

    func testUpdateBlockedWhileRecording() async throws {
        let recording = Flag(); recording.isSet = true
        let (u, builder, installer) = make(recording: recording)
        try await u.checkForUpdate()
        do { _ = try await u.startUpdate(); XCTFail("should throw") } catch {
            XCTAssertEqual(error as? UpdateError, .recordingInProgress)
        }
        XCTAssertTrue(builder.built.isEmpty)
        XCTAssertTrue(installer.installed.isEmpty)
    }

    func testStartWithoutAvailableUpdateThrows() async {
        let (u, _, _) = make()
        do { _ = try await u.startUpdate(); XCTFail("should throw") } catch {
            XCTAssertEqual(error as? UpdateError, .noUpdateAvailable)
        }
    }

    func testSuccessfulUpdateBuildsThenInstalls() async throws {
        let (u, builder, installer) = make()
        try await u.checkForUpdate()
        let state = try await u.startUpdate()
        XCTAssertEqual(state, .installed(tag: "v1.2.0"))
        XCTAssertEqual(builder.built, ["v1.2.0"])
        XCTAssertEqual(installer.installed, [app])
    }

    func testProgressRunsFromPreparingThroughTheBuildToInstalling() async throws {
        let (u, builder, _) = make()
        builder.reports = [UpdateProgress(phase: .compiling, fraction: 0.5)]
        let seen = ProgressLog()
        try await u.checkForUpdate()
        _ = try await u.startUpdate { seen.append($0) }
        XCTAssertEqual(seen.items.map(\.phase), [.preparing, .compiling, .installing])
    }

    func testNoInstallingProgressWhenTheBuildFails() async throws {
        let (u, _, _) = make(build: .failure(log: "boom"))
        let seen = ProgressLog()
        try await u.checkForUpdate()
        _ = try await u.startUpdate { seen.append($0) }
        XCTAssertEqual(seen.items.map(\.phase), [.preparing])
    }

    func testBuildFailureKeepsOldAppAndReturnsFullLog() async throws {
        let log = "error: cannot find 'Foo' in scope\nline 2\nline 3"
        let (u, _, installer) = make(build: .failure(log: log))
        try await u.checkForUpdate()
        let state = try await u.startUpdate()
        XCTAssertEqual(state, .failed(tag: "v1.2.0", log: log))
        XCTAssertTrue(installer.installed.isEmpty, "old app must stay")
        XCTAssertEqual(installer.rollbacks, 0, "nothing to roll back after a failed build")
    }

    func testRetryAfterFailureBuildsAgain() async throws {
        let (u, builder, installer) = make(build: .failure(log: "boom"))
        try await u.checkForUpdate()
        _ = try await u.startUpdate()
        builder.result = .success(appURL: app)
        let state = try await u.startUpdate()
        XCTAssertEqual(state, .installed(tag: "v1.2.0"))
        XCTAssertEqual(builder.built.count, 2)
        XCTAssertEqual(installer.installed, [app])
    }

    func testInstallFailureReportsErrorAndDoesNotRollBack() async throws {
        let installer = FakeInstaller(); installer.failInstall = true
        let (u, _, _) = make(installer: installer)
        try await u.checkForUpdate()
        let state = try await u.startUpdate()
        XCTAssertEqual(state, .failed(tag: "v1.2.0", log: "disk full"))
        XCTAssertEqual(installer.rollbacks, 0)
    }

    func testRecordingStartedDuringBuildDelaysTheSwap() async throws {
        let recording = Flag()
        let (u, builder, installer) = make(recording: recording)
        builder.duringBuild = { recording.isSet = true }
        try await u.checkForUpdate()
        let waiting = try await u.startUpdate()
        XCTAssertEqual(waiting, .waitingForRecordingToStop(tag: "v1.2.0", app: app))
        XCTAssertTrue(installer.installed.isEmpty, "never install while recording")

        // Still recording: stays waiting.
        let still = await u.recordingStopped()
        XCTAssertEqual(still, .waitingForRecordingToStop(tag: "v1.2.0", app: app))

        recording.isSet = false
        let done = await u.recordingStopped()
        XCTAssertEqual(done, .installed(tag: "v1.2.0"))
        XCTAssertEqual(installer.installed, [app])
    }

    func testRecordingStoppedWithNothingWaitingChangesNothing() async {
        let (u, _, installer) = make()
        let state = await u.recordingStopped()
        XCTAssertEqual(state, .idle)
        XCTAssertTrue(installer.installed.isEmpty)
    }

    func testSecondStartWhileWaitingIsRejected() async throws {
        let recording = Flag()
        let (u, builder, _) = make(recording: recording)
        builder.duringBuild = { recording.isSet = true }
        try await u.checkForUpdate()
        _ = try await u.startUpdate()
        recording.isSet = false
        do { _ = try await u.startUpdate(); XCTFail("should throw") } catch {
            XCTAssertEqual(error as? UpdateError, .updateInProgress)
        }
    }

    func testRollbackRestoresThePreviousVersion() async throws {
        let (u, _, installer) = make()
        try await u.rollback()
        XCTAssertEqual(installer.rollbacks, 1)
    }

    func testRollbackBlockedWhileRecording() async {
        let recording = Flag(); recording.isSet = true
        let (u, _, installer) = make(recording: recording)
        do { try await u.rollback(); XCTFail("should throw") } catch {
            XCTAssertEqual(error as? UpdateError, .recordingInProgress)
        }
        XCTAssertEqual(installer.rollbacks, 0)
    }
}
