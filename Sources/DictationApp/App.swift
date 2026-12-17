#if os(macOS)
import SwiftUI
import DictationCore

/// F1: menu-bar-only app. The icon is filled while recording (F4).
public struct DictationMenuBarApp: App {
    @StateObject private var model = AppModel()

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.menuIconName)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button(model.isRecording ? L10n.text("menu.stop") : L10n.text("menu.start")) {
            model.toggle()
        }
        .disabled(model.runState == .preparing)

        Text(model.statusText)

        Divider()

        updateItems

        Button(L10n.text("menu.settings")) { model.showSettings() }
        Button(L10n.text("menu.setup")) { model.showSetup() }

        Divider()

        Button(L10n.text("menu.quit")) { NSApplication.shared.terminate(nil) }
    }

    @ViewBuilder private var updateItems: some View {
        switch model.updateState {
        case .available(let tag):
            Button(L10n.text("menu.update.available", tag.hasPrefix("v") ? String(tag.dropFirst()) : tag)) {
                model.startUpdate()
            }
            .disabled(model.isRecording)
        case .building:
            Button(L10n.text("menu.update.building")) { model.showUpdate() }
        case .waitingForRecordingToStop:
            Button(L10n.text("menu.update.waiting")) { model.showUpdate() }
        case .failed:
            Button(L10n.text("menu.update.failed")) { model.showUpdate() }
        case .idle, .installed:
            EmptyView()
        }
        Button(L10n.text("menu.update.rollback")) { model.rollbackUpdate() }
            .disabled(model.isRecording)
    }
}
#endif
