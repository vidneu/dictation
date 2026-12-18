#if os(macOS)
import AppKit
import SwiftUI
import DictationCore

/// Progress and, on failure, the full build log with copy and save buttons.
/// The log holds compiler output only, never dictated text.
struct UpdateView: View {
    @ObservedObject var model: AppModel
    @State private var savedNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.updateState {
            case .failed(_, let log):
                failure(log: log)
            case .building:
                building(model.updateProgress ?? UpdateProgress(phase: .preparing))
            case .waitingForRecordingToStop:
                Text(L10n.text("update.waiting"))
            case .installed:
                Text(L10n.text("update.installed"))
            case .idle, .available:
                Text("")
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(L10n.text("update.close")) { model.closeWindow("update") }
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }

    /// A rough bar: the step name, and while compiling the share of compile steps done.
    private func building(_ progress: UpdateProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("update.building"))
            ProgressView(value: progress.overall)
            HStack {
                Text(UpdateProgressText.step(progress)).foregroundStyle(.secondary)
                Spacer()
                Text(UpdateProgressText.percent(progress)).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private func failure(log: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("update.failed.title")).font(.headline)
            ScrollView {
                Text(log)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
            HStack {
                Button(L10n.text("update.copyLog")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log, forType: .string)
                }
                Button(L10n.text("update.saveLog")) { save(log) }
                Button(L10n.text("update.retry")) { model.startUpdate() }
                    .disabled(model.isRecording)
                if let savedNote { Text(savedNote).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func save(_ log: String) {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let url = desktop.appendingPathComponent("Update-Protokoll.txt")
        if (try? log.write(to: url, atomically: true, encoding: .utf8)) != nil {
            savedNote = L10n.text("update.logSaved")
        }
    }
}
/// German wording for update progress, shared by the window and the menu.
enum UpdateProgressText {
    static func step(_ p: UpdateProgress) -> String {
        switch p.phase {
        case .preparing: return L10n.text("update.step.preparing")
        case .compiling: return L10n.text("update.step.compiling")
        case .finishing: return L10n.text("update.step.finishing")
        case .installing: return L10n.text("update.step.installing")
        }
    }

    static func percent(_ p: UpdateProgress) -> String { "\(Int((p.overall * 100).rounded())) %" }
}
#endif
