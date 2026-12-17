import XCTest
@testable import DictationCore

final class PostProcessorTests: XCTestCase {
    private struct Case: Decodable {
        let name: String
        let inputs: [String]
        let expected: [String]
    }

    private func loadCases() throws -> [Case] {
        // Tests/DictationCoreTests/PostProcessorTests.swift -> Tests/fixtures/
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures/postprocess-cases.json")
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    func testRulesLoadFromBundle() throws {
        let rules = try TextRules.loadDefault()
        XCTAssertTrue(rules.removeFillers.contains("ähm"))
        XCTAssertEqual(rules.commands["neuer absatz"], "\n\n")
        XCTAssertTrue(rules.capitalizeAfterParagraph)
        XCTAssertEqual(rules.joinSpace, " ")
    }

    func testSharedFixtures() throws {
        let cases = try loadCases()
        XCTAssertGreaterThanOrEqual(cases.count, 30)
        let rules = try TextRules.loadDefault()
        for c in cases {
            var processor = PostProcessor(rules: rules)
            let actual = c.inputs.map { processor.process($0) }
            XCTAssertEqual(actual, c.expected, "case: \(c.name)")
        }
    }
}
