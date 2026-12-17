#if os(macOS)
import AppKit
import ApplicationServices

/// F7: save the clipboard, paste with Cmd+V, restore the clipboard afterwards.
/// Needs the Accessibility permission to post key events.
@MainActor
final class PasteInserter {
    private typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// Pastes `text` at the cursor of the app in front. Returns false when the
    /// Accessibility permission is missing (nothing is touched then).
    @discardableResult
    func paste(_ text: String, restoreDelay: TimeInterval) -> Bool {
        guard isTrusted else { return false }
        let pasteboard = NSPasteboard.general
        let saved = Self.snapshot(of: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Ask clipboard managers not to keep this entry.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ourChange = pasteboard.changeCount

        Self.postCommandV()

        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
            // Leave it alone if something else wrote to the clipboard meanwhile.
            guard pasteboard.changeCount == ourChange else { return }
            Self.restore(saved, to: pasteboard)
        }
        return true
    }

    private static func snapshot(of pasteboard: NSPasteboard) -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { entry[type] = data }
            }
            return entry
        }
    }

    private static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let items = snapshot.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9   // physical V key; Cmd+V also on QWERTZ
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
#endif
