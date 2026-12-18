import Foundation

/// Rough progress of an update build, for the update window and the menu.
public struct UpdateProgress: Equatable, Sendable {
    public enum Phase: Int, Comparable, Sendable {
        case preparing    // fetch the tag, check it out, resolve packages
        case compiling    // swift build: the long part
        case finishing    // assemble the .app and sign it
        case installing   // swap the app (done by the Updater, not the script)

        public static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    public var phase: Phase
    /// 0...1 while compiling, once the compiler has reported its first step; nil otherwise.
    public var fraction: Double?

    public init(phase: Phase, fraction: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
    }

    /// One rough figure for a single progress bar: compiling fills 5–90 %.
    public var overall: Double {
        switch phase {
        case .preparing: return 0.02
        case .compiling: return 0.05 + 0.85 * (fraction ?? 0)
        case .finishing: return 0.92
        case .installing: return 0.97
        }
    }
}

/// Turns the update script's output, line by line, into `UpdateProgress`.
///
/// It recognises the `== …` step markers that `scripts/update.sh` and
/// `scripts/build-app.sh` print, and SwiftPM's `[done/total] …` lines. SwiftPM
/// can raise the total while it plans the build, so the fraction never goes
/// backwards. It never moves to an earlier phase either: build-app.sh calls
/// `swift build` a second time just to print the binary path.
public struct UpdateProgressParser: Sendable {
    public private(set) var progress = UpdateProgress(phase: .preparing)

    public init() {}

    /// Returns the new progress when this line changed it, nil otherwise.
    public mutating func consume(_ line: Substring) -> UpdateProgress? {
        let text = line.trimmingCharacters(in: .whitespaces)
        var next = progress
        if text.hasPrefix("== ") {
            let step = text.dropFirst(3)
            if step.hasPrefix("swift build") {
                next.phase = .compiling
            } else if step.hasPrefix("assembling") || step.hasPrefix("codesign") {
                next = UpdateProgress(phase: .finishing)
            }
        } else if let counter = Self.stepCounter(text), next.phase <= .compiling {
            next.phase = .compiling
            let value = min(1, Double(counter.done) / Double(counter.total))
            next.fraction = max(value, next.fraction ?? 0)
        }
        guard next.phase >= progress.phase, next != progress else { return nil }
        progress = next
        return next
    }

    /// "[12/345] Compiling …" -> (12, 345)
    static func stepCounter(_ text: String) -> (done: Int, total: Int)? {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return nil }
        let inner = text[text.index(after: text.startIndex)..<close].split(separator: "/")
        guard inner.count == 2, let done = Int(inner[0]), let total = Int(inner[1]), total > 0 else { return nil }
        return (done, total)
    }
}
