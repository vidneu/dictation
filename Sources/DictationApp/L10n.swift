#if os(macOS)
import DictationCore
import Foundation

/// SwiftUI has its own `Settings` scene type, so the app says `AppSettings`.
typealias AppSettings = DictationCore.Settings

/// All user-facing text comes from de.lproj/Localizable.strings.
enum L10n {
    static func text(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }

    static func text(_ key: String, _ args: CVarArg...) -> String {
        String(format: NSLocalizedString(key, bundle: .module, comment: ""), arguments: args)
    }
}
#endif
