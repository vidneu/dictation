import XCTest
@testable import DictationCore

final class SmokeTests: XCTestCase {
    func testCoreLoads() {
        XCTAssertEqual(DictationCoreInfo.version, "0.0.0")
    }
}
