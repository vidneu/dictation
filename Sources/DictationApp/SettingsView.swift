#if os(macOS)
import SwiftUI
import DictationCore

/// A setting with its label, control and German explanation.
private struct SettingBlock<Control: View>: View {
    let key: SettingKey
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.text(key.labelKey)).font(.headline)
                Spacer()
                control
            }
            Text(L10n.text(key.helpKey))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row of the "Wartung" section: label, button and German explanation.
private struct ActionBlock<Control: View>: View {
    let label: String
    let help: String
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                control
            }
            Text(help)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var confirmRollback = false

    /// The previous version kept by the last update (see ApplicationsInstaller).
    private var hasBackup: Bool {
        let backup = AppPaths.backupDirectory.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent)
        return FileManager.default.fileExists(atPath: backup.path)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                modelSection

                SettingBlock(key: .previewRate) {
                    Picker("", selection: Binding(
                        get: { model.settings.previewRate },
                        set: { value in model.update { $0.previewRate = value } }
                    )) {
                        Text(L10n.text("settings.rate.quarter")).tag(PreviewRate.quarterSecond)
                        Text(L10n.text("settings.rate.half")).tag(PreviewRate.halfSecond)
                        Text(L10n.text("settings.rate.one")).tag(PreviewRate.oneSecond)
                        Text(L10n.text("settings.rate.two")).tag(PreviewRate.twoSeconds)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }

                SettingBlock(key: .launchAtLogin) {
                    Toggle("", isOn: Binding(
                        get: { model.settings.launchAtLogin },
                        set: { value in model.update { $0.launchAtLogin = value } }
                    ))
                    .labelsHidden()
                }

                SettingBlock(key: .commitSilence) {
                    Stepper(
                        value: Binding(
                            get: { model.settings.commitSilence },
                            set: { value in model.update { $0.commitSilence = (value * 10).rounded() / 10 } }
                        ),
                        in: 0.6...2.0, step: 0.1
                    ) {
                        Text(String(format: "%.1f s", model.settings.commitSilence)).monospacedDigit()
                    }
                }

                SettingBlock(key: .minSpeech) {
                    Stepper(
                        value: Binding(
                            get: { model.settings.minSpeech },
                            set: { value in model.update { $0.minSpeech = (value * 10).rounded() / 10 } }
                        ),
                        in: 0.2...1.5, step: 0.1
                    ) {
                        Text(String(format: "%.1f s", model.settings.minSpeech)).monospacedDigit()
                    }
                }

                SettingBlock(key: .restoreDelay) {
                    Stepper(
                        value: Binding(
                            get: { model.settings.restoreDelay },
                            set: { value in model.update { $0.restoreDelay = (value * 10).rounded() / 10 } }
                        ),
                        in: 0.1...2.0, step: 0.1
                    ) {
                        Text(String(format: "%.1f s", model.settings.restoreDelay)).monospacedDigit()
                    }
                }

                Divider()
                maintenanceSection
            }
            .padding(24)
        }
        .frame(width: 520, height: 640)
    }

    // MARK: Maintenance (moved here from the menu bar menu)

    private var maintenanceSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(L10n.text("settings.maintenance.title")).font(.title3.weight(.semibold))

            HStack {
                Text(L10n.text("settings.version.label")).font(.headline)
                Spacer()
                Text(model.appVersion).monospacedDigit().textSelection(.enabled)
            }

            ActionBlock(label: L10n.text("settings.setup.label"), help: L10n.text("settings.setup.help")) {
                Button(L10n.text("settings.setup.button")) { model.showSetup() }
            }

            ActionBlock(label: L10n.text("settings.rollback.label"), help: L10n.text("settings.rollback.help")) {
                Button(L10n.text("settings.rollback.button")) { confirmRollback = true }
                    .disabled(model.isRecording || !hasBackup)
            }
            .confirmationDialog(L10n.text("settings.rollback.confirm"), isPresented: $confirmRollback) {
                Button(L10n.text("settings.rollback.confirmButton"), role: .destructive) { model.rollbackUpdate() }
            }
        }
    }

    // MARK: Model picker (F11)

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text(SettingKey.model.labelKey)).font(.headline)
            Text(L10n.text(SettingKey.model.helpKey))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(ModelID.selectable, id: \.self) { id in
                modelRow(id)
            }
            if model.isRecording {
                Text(L10n.text("settings.model.lockedWhileRecording"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func modelRow(_ id: ModelID) -> some View {
        let status = model.modelStatus(id)
        let selected = model.settings.model == id
        return HStack(spacing: 10) {
            Button {
                model.selectModel(id)
            } label: {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
            }
            .buttonStyle(.plain)
            .disabled(model.isRecording)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(model.catalog.spec(for: id)?.displayName ?? id.rawValue)
                    if let bytes = model.modelBytes(id) {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(statusText(status)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            action(for: id, status: status, selected: selected)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }

    private func statusText(_ status: ModelStatus) -> String {
        switch status {
        case .ready: return L10n.text("settings.model.loaded")
        case .downloading(let fraction): return L10n.text("settings.model.downloading", Int(fraction * 100))
        default: return L10n.text("settings.model.notLoaded")
        }
    }

    @ViewBuilder
    private func action(for id: ModelID, status: ModelStatus, selected: Bool) -> some View {
        switch status {
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 90)
        case .ready:
            Button(L10n.text("settings.model.delete")) { model.deleteModel(id) }
                .disabled(model.isRecording && selected)
        default:
            Button(L10n.text("settings.model.download")) { Task { await model.download(id) } }
        }
    }
}
#endif
