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

/// Overlay geometry: the text box grows from one to `maxLines` lines, then scrolls.
private enum PreviewMetrics {
    static let width: CGFloat = 640
    static let fontSize: CGFloat = 18
    static let maxLines: CGFloat = 3
    static let verticalPadding: CGFloat = 12
    static let meterHeight: CGFloat = 32    // the level meter's full height; reserved so it never resizes the box
    static let lineHeight: CGFloat = ceil(NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: fontSize)))
    static let maxTextHeight: CGFloat = lineHeight * maxLines
    /// One line of text (or the meter, if taller) plus padding: the size before anything is said.
    static let minHeight: CGFloat = max(lineHeight, meterHeight) + 2 * verticalPadding
}

/// The text's natural height, to know whether older lines are hidden.
private struct TextHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The whole overlay's height, which the panel follows.
private struct OverlayHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    let onHeight: (CGFloat) -> Void
    @State private var overflowing = false

    var body: some View {
        HStack(spacing: 12) {
            Capsule()
                .fill(Color.red)
                .frame(width: 6, height: 10 + CGFloat(model.level) * 22)
                .animation(.easeOut(duration: 0.1), value: model.level)
                .frame(height: PreviewMetrics.meterHeight)
            // Like subtitles: the box grows with the text up to maxLines; beyond that the
            // newest words stay at the bottom and older lines move up out of view (with a
            // short fade). Empty again after pasting, so it shrinks back to one line.
            Text(model.text.isEmpty ? L10n.text("preview.listening") : String(model.text.suffix(600)))
                .font(.system(size: PreviewMetrics.fontSize))
                .foregroundStyle(model.text.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.preference(key: TextHeightKey.self, value: g.size.height)
                })
                .frame(maxWidth: .infinity, maxHeight: PreviewMetrics.maxTextHeight, alignment: .bottomLeading)
                .clipped()
                .mask(
                    LinearGradient(stops: [.init(color: overflowing ? .clear : .black, location: 0),
                                           .init(color: .black, location: overflowing ? 0.2 : 0)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .onPreferenceChange(TextHeightKey.self) { overflowing = $0 > PreviewMetrics.maxTextHeight + 1 }
            if model.inserted {
                Text(L10n.text("preview.inserted"))
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, PreviewMetrics.verticalPadding)
        .frame(width: PreviewMetrics.width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .fixedSize(horizontal: false, vertical: true)       // its own height, not the window's
        .background(GeometryReader { g in
            Color.clear.preference(key: OverlayHeightKey.self, value: g.size.height)
        })
        .frame(maxHeight: .infinity, alignment: .bottom)    // sits on the bottom edge while the panel catches up
        .onPreferenceChange(OverlayHeightKey.self) { onHeight($0) }
    }
}

/// F5: floating live preview near the bottom of the screen. Never takes focus.
/// It grows upwards from a fixed bottom edge and shrinks back when the text is pasted.
final class PreviewPanel: NSPanel {
    private var contentHeight = PreviewMetrics.minHeight

    init(model: PreviewModel) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PreviewMetrics.width, height: PreviewMetrics.minHeight),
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
        let host = NSHostingView(rootView: PreviewView(model: model) { [weak self] height in
            // Resize after SwiftUI's layout pass, not inside it.
            DispatchQueue.main.async { self?.setContentHeight(height) }
        })
        host.sizingOptions = []   // the panel sizes itself from the reported height (setContentHeight)
        host.frame = NSRect(x: 0, y: 0, width: PreviewMetrics.width, height: PreviewMetrics.minHeight)
        contentView = host
    }

    /// Resizes to the overlay's height, keeping the bottom edge where it is
    /// (AppKit frames grow upwards from their origin).
    private func setContentHeight(_ height: CGFloat) {
        let h = ceil(max(height, PreviewMetrics.minHeight))
        contentHeight = h
        guard abs(frame.height - h) > 0.5 else { return }
        var f = frame
        f.size.height = h
        setFrame(f, display: true)
        invalidateShadow()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showAtBottom() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        setFrame(
            NSRect(x: frame.midX - PreviewMetrics.width / 2, y: frame.minY + 70,
                   width: PreviewMetrics.width, height: contentHeight),
            display: true
        )
        orderFrontRegardless()   // never makeKey: keep focus in Word
    }

    func hide() { orderOut(nil) }
}
#endif
