import XCTest
@testable import DictationCore

final class SmokeTests: XCTestCase {
    func testCoreLoads() {
        XCTAssertEqual(DictationCore.version, "0.0.0")
    }
}
