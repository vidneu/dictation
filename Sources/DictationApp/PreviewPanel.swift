#if os(macOS)
import AppKit
import SwiftUI

/// What the overlay shows.
@MainActor
final class PreviewModel: ObservableObject {
    @Published var text = ""
    @Published var level: Float = 0
    @Published var inserted = false

    func reset() {
        text = ""
        level = 0
        inserted = false
    }
}

private struct PreviewView: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        HStack(spacing: 12) {
            Capsule()
                .fill(Color.red)
                .frame(width: 6, height: 10 + CGFloat(model.level) * 22)
                .animation(.easeOut(duration: 0.1), value: model.level)
            Text(model.text.isEmpty ? L10n.text("preview.listening") : String(model.text.suffix(220)))
                .font(.system(size: 18))
                .foregroundStyle(model.text.isEmpty ? .secondary : .primary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.inserted {
                Text(L10n.text("preview.inserted"))
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 640, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// F5: floating live preview near the bottom of the screen. Never takes focus.
final class PreviewPanel: NSPanel {
    init(model: PreviewModel) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: PreviewView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 90)
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showAtBottom() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = contentView?.fittingSize ?? NSSize(width: 640, height: 90)
        setFrame(
            NSRect(x: frame.midX - 320, y: frame.minY + 70, width: 640, height: max(size.height, 60)),
            display: true
        )
        orderFrontRegardless()   // never makeKey: keep focus in Word
    }

    func hide() { orderOut(nil) }
}
#endif
