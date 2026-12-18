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

/// Fixed overlay geometry: the text box holds `visibleLines` lines and never grows.
private enum PreviewMetrics {
    static let width: CGFloat = 640
    static let fontSize: CGFloat = 18
    static let visibleLines: CGFloat = 3
    static let verticalPadding: CGFloat = 12
    static let textHeight: CGFloat = {
        let font = NSFont.systemFont(ofSize: fontSize)
        return ceil(NSLayoutManager().defaultLineHeight(for: font) * visibleLines)
    }()
    static let height: CGFloat = textHeight + 2 * verticalPadding
}

private struct PreviewView: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        HStack(spacing: 12) {
            Capsule()
                .fill(Color.red)
                .frame(width: 6, height: 10 + CGFloat(model.level) * 22)
                .animation(.easeOut(duration: 0.1), value: model.level)
            // Follows the speaker like subtitles: the text is pinned to the bottom of a
            // fixed box, so the newest words stay visible and older lines move up out
            // of view (clipped, with a short fade) instead of the box growing.
            Text(model.text.isEmpty ? L10n.text("preview.listening") : String(model.text.suffix(600)))
                .font(.system(size: PreviewMetrics.fontSize))
                .foregroundStyle(model.text.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: PreviewMetrics.textHeight,
                       maxHeight: PreviewMetrics.textHeight, alignment: .bottomLeading)
                .clipped()
                .mask(
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .black, location: 0.15)],
                                   startPoint: .top, endPoint: .bottom)
                )
            if model.inserted {
                Text(L10n.text("preview.inserted"))
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, PreviewMetrics.verticalPadding)
        .frame(width: PreviewMetrics.width, height: PreviewMetrics.height, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// F5: floating live preview near the bottom of the screen. Never takes focus.
final class PreviewPanel: NSPanel {
    init(model: PreviewModel) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PreviewMetrics.width, height: PreviewMetrics.height),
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
        host.frame = NSRect(x: 0, y: 0, width: PreviewMetrics.width, height: PreviewMetrics.height)
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showAtBottom() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        setFrame(
            NSRect(x: frame.midX - PreviewMetrics.width / 2, y: frame.minY + 70,
                   width: PreviewMetrics.width, height: PreviewMetrics.height),
            display: true
        )
        orderFrontRegardless()   // never makeKey: keep focus in Word
    }

    func hide() { orderOut(nil) }
}
#endif
