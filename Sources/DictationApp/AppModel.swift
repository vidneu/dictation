#if os(macOS)
import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI
import DictationCore
import FluidAudio

/// The state of the whole app and the glue between its parts.
@MainActor
final class AppModel: ObservableObject {
    enum RunState: Equatable {
        case idle
        case preparing          // loading / compiling the model
        case recording
        case error(String)
    }

    @Published private(set) var runState: RunState = .idle
    @Published private(set) var settings: AppSettings
    @Published private(set) var modelProgress: [ModelID: Double] = [:]
    @Published private(set) var updateState: UpdateState = .idle
    /// Rough progress of the running update build; nil when none is running.
    @Published private(set) var updateProgress: UpdateProgress?
    @Published private(set) var storeRevision = 0      // bumps when files appear or disappear

    let preview = PreviewModel()
    private(set) var catalog: ModelCatalog
    private(set) var store: ModelStore
    private let rules: TextRules
    private let settingsStorage = FileSettingsStorage(url: AppPaths.settingsFile)
    private let inserter = PasteInserter()
    private lazy var panel = PreviewPanel(model: preview)
    private let windows = WindowController()

    private var capture: AudioCapture?
    private var pipelineTask: Task<Void, Never>?
    private var loaded: LoadedModels?
    private var loadTask: Task<LoadedModels, Error>?
    private var updater: Updater?

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        let base = AppPaths.modelsDirectory
        let loadedSettings = AppSettings.load(from: settingsStorage)
        settings = loadedSettings
        let loadedCatalog = (try? ModelCatalog.loadDefault(baseDirectory: base))
            ?? ModelCatalog(baseDirectory: base, models: [])
        catalog = loadedCatalog
        store = ModelStore(catalog: loadedCatalog)
        rules = (try? TextRules.loadDefault())
            ?? TextRules(removeFillers: [], commands: [:], capitalizeAfterParagraph: true, joinSpace: " ")
        applyLaunchAtLogin()
        Task { await bootstrap() }
    }

    // MARK: Start-up

    private func bootstrap() async {
        if !store.isReady(settings.model) {
            await download(settings.model)           // first launch: fetch the default model
        }
        if store.isReady(settings.model) { _ = try? await ensureLoaded() }   // preload (F: Preload)
        configureUpdater()
        if !inserter.isTrusted || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            showSetup()
        }
    }

    // MARK: Status text for the menu

    var isRecording: Bool { runState == .recording }

    var statusText: String {
        if let progress = modelProgress[settings.model] {
            return L10n.text("status.downloadingModel", Int(progress * 100))
        }
        switch runState {
        case .idle: return L10n.text("status.ready")
        case .preparing: return L10n.text("status.preparingModel")
        case .recording: return L10n.text("status.recording")
        case .error(let message): return message
        }
    }

    var menuIconName: String { isRecording ? "mic.fill" : "mic" }

    // MARK: Start / stop (F3)

    func toggle() {
        if isRecording { stop() } else { Task { await start() } }
    }

    private func start() async {
        guard runState != .preparing else { return }
        guard await ensureMicrophone() else {
            runState = .error(L10n.text("error.micDenied"))
            showSetup()
            return
        }
        guard inserter.isTrusted else {
            runState = .error(L10n.text("error.accessibility"))
            showSetup()
            return
        }

        runState = .preparing
        if !store.isReady(settings.model) { await download(settings.model) }
        guard store.isReady(settings.model) else {
            runState = .error(L10n.text("error.download"))
            return
        }
        let models: LoadedModels
        do { models = try await ensureLoaded() } catch {
            runState = .error(L10n.text("error.model"))
            return
        }

        let capture = AudioCapture()
        capture.onLevel = { [weak self] level in
            Task { @MainActor in self?.preview.level = level }
        }
        let chunks: AsyncStream<[Float]>
        do { chunks = try capture.start() } catch {
            runState = .error(L10n.text("error.audio"))
            return
        }
        self.capture = capture
        preview.reset()
        panel.showAtBottom()
        runState = .recording

        let pipeline = DictationPipeline(models: models, settings: settings, rules: rules)
        pipelineTask = Task { [weak self] in
            await pipeline.run(
                chunks: chunks,
                onPreview: { text in self?.preview.text = text },
                onCommit: { text in self?.insert(text) ?? false },
                onError: { message in self?.runState = .error(message) }
            )
            await self?.finishRecording()
        }
    }

    private func stop() {
        capture?.stop()      // ends the chunk stream; the pipeline flushes the open sentence
        capture = nil
    }

    private func finishRecording() async {
        pipelineTask = nil
        panel.hide()
        if case .error = runState {} else { runState = .idle }
        if let updater { _ = await updater.recordingStopped(); await syncUpdateState() }
    }

    private func insert(_ text: String) -> Bool {
        let ok = inserter.paste(text, restoreDelay: settings.restoreDelay)
        if ok {
            preview.text = ""
            preview.inserted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.preview.inserted = false }
        } else {
            runState = .error(L10n.text("error.accessibility"))
            showSetup()
        }
        return ok
    }

    private func ensureMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    // MARK: Models (F11)

    private func ensureLoaded() async throws -> LoadedModels {
        if let loaded, loaded.id == settings.model { return loaded }
        if let loadTask { return try await loadTask.value }
        let id = settings.model
        let wasIdle = runState == .idle
        if wasIdle { runState = .preparing }
        let task = Task { try await LoadedModels.load(id, store: store, vadThreshold: DictationPipeline.vadThreshold) }
        loadTask = task
        defer {
            loadTask = nil
            if wasIdle, runState == .preparing { runState = .idle }
        }
        let models = try await task.value
        loaded = models
        return models
    }

    func modelStatus(_ id: ModelID) -> ModelStatus {
        _ = storeRevision
        if let fraction = modelProgress[id] { return .downloading(fraction: fraction) }
        return store.isReady(id) ? .ready : .notDownloaded   // FluidAudio's own check decides
    }

    func modelBytes(_ id: ModelID) -> Int64? {
        _ = storeRevision
        if store.isReady(id) { return store.bytesOnDisk(id) }
        return catalog.spec(for: id)?.displayBytes
    }

    func download(_ id: ModelID) async {
        guard modelProgress[id] == nil else { return }
        modelProgress[id] = 0
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        do {
            try await store.download(id) { fraction in
                Task { @MainActor [weak self] in self?.modelProgress[id] = fraction }
            }
        } catch {
            if runState != .recording { runState = .error(L10n.text("error.download")) }
        }
        modelProgress[id] = nil
        storeRevision += 1
    }

    func deleteModel(_ id: ModelID) {
        guard !(isRecording && settings.model == id) else { return }
        if loaded?.id == id { loaded = nil }
        try? store.delete(id)
        storeRevision += 1
    }

    // MARK: AppSettings

    func update(_ change: (inout AppSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let launchChanged = next.launchAtLogin != settings.launchAtLogin
        settings = next
        try? settings.save(to: settingsStorage)
        if launchChanged { applyLaunchAtLogin() }
    }

    func selectModel(_ id: ModelID) {
        var next = settings
        guard (try? next.selectModel(id, isRecording: isRecording)) != nil, next != settings else { return }
        settings = next
        try? settings.save(to: settingsStorage)
        Task {
            if !store.isReady(id) { await download(id) }
            if store.isReady(id) { _ = try? await ensureLoaded() }
        }
    }

    private func applyLaunchAtLogin() {
        do {
            if settings.launchAtLogin { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            // Unsigned or moved apps cannot register; the toggle simply has no effect.
        }
    }

    // MARK: Updates

    /// The installed version, from the newest git tag at build time (see build-app.sh).
    let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"

    private func configureUpdater() {
        updater = Updater(
            currentVersion: appVersion,
            source: GitHubUpdateSource(),
            builder: ScriptAppBuilder(),
            installer: ApplicationsInstaller(),
            isRecording: { [weak self] in await MainActor.run { self?.isRecording ?? false } }
        )
        Task { [weak self] in
            while !Task.isCancelled {
                if let updater = self?.updater { _ = try? await updater.checkForUpdate(); await self?.syncUpdateState() }
                try? await Task.sleep(nanoseconds: 24 * 3600 * 1_000_000_000)
            }
        }
    }

    private func syncUpdateState() async {
        guard let updater else { return }
        let state = await updater.state
        updateState = state
        if case .installed = state { relaunch() }
    }

    func startUpdate() {
        guard let updater else { return }
        showUpdate()
        Task {
            updateState = .building(tag: "")
            updateProgress = UpdateProgress(phase: .preparing)
            _ = try? await updater.startUpdate { [weak self] progress in
                Task { @MainActor in
                    // A late report must not bring back a finished update's bar.
                    if case .building = self?.updateState { self?.updateProgress = progress }
                }
            }
            await syncUpdateState()
            updateProgress = nil
            if case .failed = updateState { showUpdate() }
        }
    }

    func rollbackUpdate() {
        guard let updater else { return }
        Task {
            do { try await updater.rollback(); relaunch() } catch {
                runState = .error(L10n.text("update.rollback.failed"))
            }
        }
    }

    private func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        }
    }

    // MARK: Windows

    func showSettings() { windows.show(id: "settings", title: L10n.text("settings.title"), size: NSSize(width: 520, height: 640)) { SettingsView(model: self) } }
    func showSetup() { windows.show(id: "setup", title: L10n.text("setup.title"), size: NSSize(width: 480, height: 420)) { SetupView(model: self) } }
    func showUpdate() { windows.show(id: "update", title: L10n.text("update.title"), size: NSSize(width: 560, height: 420)) { UpdateView(model: self) } }
    func closeWindow(_ id: String) { windows.close(id: id) }
}
#endif
