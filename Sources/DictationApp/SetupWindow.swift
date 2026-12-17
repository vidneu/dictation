#if os(macOS)
import AppKit
import AVFoundation
import ApplicationServices
import SwiftUI

/// F13: German guide for the two permissions, with buttons that open the right System Settings pages.
struct SetupView: View {
    @ObservedObject var model: AppModel
    @State private var micGranted = false
    @State private var accessibilityGranted = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("setup.intro"))
                .fixedSize(horizontal: false, vertical: true)

            step(
                title: L10n.text("setup.mic.title"),
                detail: L10n.text("setup.mic.detail"),
                granted: micGranted,
                buttonTitle: AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
                    ? L10n.text("setup.mic.allow") : L10n.text("setup.openSettings")
            ) {
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in }
                } else {
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
                }
            }

            step(
                title: L10n.text("setup.accessibility.title"),
                detail: L10n.text("setup.accessibility.detail"),
                granted: accessibilityGranted,
                buttonTitle: L10n.text("setup.openSettings")
            ) {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
                open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            }

            Spacer()
            HStack {
                Spacer()
                Button(L10n.text("setup.done")) { model.closeWindow("setup") }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480, height: 420)
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in refresh() }
    }

    private func refresh() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityGranted = AXIsProcessTrusted()
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }

    private func step(title: String, detail: String, granted: Bool, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(granted ? .green : .orange)
                Text(title).font(.headline)
                Spacer()
                Text(granted ? L10n.text("setup.granted") : L10n.text("setup.missing"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !granted {
                Button(buttonTitle, action: action)
            }
        }
    }
}
#endif
