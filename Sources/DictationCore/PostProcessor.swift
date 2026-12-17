import Foundation

/// Rules shared with the Python harness (`text-rules.json`).
public struct TextRules: Codable, Equatable, Sendable {
    public var removeFillers: [String]
    public var commands: [String: String]
    public var capitalizeAfterParagraph: Bool
    public var joinSpace: String

    enum CodingKeys: String, CodingKey {
        case removeFillers = "remove_fillers"
        case commands
        case capitalizeAfterParagraph = "capitalize_after_paragraph"
        case joinSpace = "join_space"
    }

    public init(
        removeFillers: [String],
        commands: [String: String],
        capitalizeAfterParagraph: Bool,
        joinSpace: String
    ) {
        self.removeFillers = removeFillers
        self.commands = commands
        self.capitalizeAfterParagraph = capitalizeAfterParagraph
        self.joinSpace = joinSpace
    }

    public enum LoadError: Error { case resourceMissing }

    /// The rules bundled with the package.
    public static func loadDefault() throws -> TextRules {
        guard let url = Bundle.module.url(forResource: "text-rules", withExtension: "json") else {
            throw LoadError.resourceMissing
        }
        return try JSONDecoder().decode(TextRules.self, from: Data(contentsOf: url))
    }
}

/// Mirrors harness/postprocess.py step for step; both run the same fixtures.
///
/// Stateful: remembers whether the previous output ended in a word (so the
/// next one gets a leading space) or in a paragraph break (so the next one
/// is capitalised). Never stores or logs text beyond that flag.
public struct PostProcessor {
    private static let trailingPunct: Set<Character> = [".", ",", ";", ":", "!", "?"]
    private static let sentenceEnd: Set<Character> = [".", "!", "?"]
    private static let softEnd: Set<Character> = [",", ";", ":"]

    private struct Item {
        var isCommand: Bool
        var text: String
    }

    private let fillers: Set<String>
    private let capitalizeAfterParagraph: Bool
    private let joinSpace: String
    private let commands: [(words: [String], value: String)]
    private var needsSpace = false
    private var carryCap = false

    public init(rules: TextRules) {
        fillers = Set(rules.removeFillers.map { $0.lowercased() })
        capitalizeAfterParagraph = rules.capitalizeAfterParagraph
        joinSpace = rules.joinSpace
        let parsed = rules.commands.map { (key, value) in
            (words: key.lowercased().split(whereSeparator: \.isWhitespace).map(String.init), value: value)
        }
        // Longest command first so multi-word commands win.
        commands = parsed.sorted { $0.words.count > $1.words.count }
    }

    public mutating func reset() {
        needsSpace = false
        carryCap = false
    }

    private static func splitTrailingPunct(_ token: String) -> (core: String, punct: String) {
        var core = Substring(token)
        while let last = core.last, trailingPunct.contains(last) {
            core = core.dropLast()
        }
        return (String(core), String(token[core.endIndex...]))
    }

    private static func capitalizeFirst(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    /// Give `prev` the sentence-ending punctuation of a removed filler.
    private static func fixEnd(_ prev: String, _ ch: Character) -> String {
        guard let last = prev.last else { return prev + String(ch) }
        if softEnd.contains(last) { return String(prev.dropLast()) + String(ch) }
        if sentenceEnd.contains(last) { return prev }
        return prev + String(ch)
    }

    private func matchCommand(_ cores: [String], at i: Int) -> (count: Int, value: String)? {
        for command in commands {
            let n = command.words.count
            if n > 0, i + n <= cores.count, Array(cores[i..<(i + n)]) == command.words {
                return (n, command.value)
            }
        }
        return nil
    }

    public mutating func process(_ text: String) -> String {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let parts = tokens.map { Self.splitTrailingPunct($0) }
        let cores = parts.map { $0.core.lowercased() }

        var items: [Item] = []
        var capNext = carryCap
        var i = 0
        while i < tokens.count {
            if let match = matchCommand(cores, at: i) {
                items.append(Item(isCommand: true, text: match.value))
                if capitalizeAfterParagraph && match.value.hasSuffix("\n") {
                    capNext = true
                }
                i += match.count
                continue
            }

            let (core, punct) = parts[i]
            if fillers.contains(cores[i]) {
                if core.first?.isUppercase == true {
                    capNext = true
                }
                if let p = punct.last, Self.sentenceEnd.contains(p),
                   let lastIndex = items.indices.last, !items[lastIndex].isCommand {
                    items[lastIndex].text = Self.fixEnd(items[lastIndex].text, p)
                }
                i += 1
                continue
            }

            var word = tokens[i]
            if capNext {
                word = Self.capitalizeFirst(word)
                capNext = false
            }
            items.append(Item(isCommand: false, text: word))
            i += 1
        }

        guard let last = items.last else { return "" }

        var out = (needsSpace && !items[0].isCommand) ? joinSpace : ""
        var prevIsWord = false
        for item in items {
            if item.isCommand {
                out += item.text
                prevIsWord = false
            } else {
                if prevIsWord { out += joinSpace }
                out += item.text
                prevIsWord = true
            }
        }

        needsSpace = !last.isCommand
        carryCap = last.isCommand && capitalizeAfterParagraph && last.text.hasSuffix("\n")
        return out
    }
}
