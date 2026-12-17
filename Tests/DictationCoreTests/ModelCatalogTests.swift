import XCTest
@testable import DictationCore

final class ModelCatalogTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-models-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func catalog() -> ModelCatalog {
        ModelCatalog(baseDirectory: base, models: [
            ModelSpec(id: .parakeetV3, displayName: "Parakeet v3", repo: "x/y", files: [
                ModelFile(path: "a/weights.bin", size: 100),
                ModelFile(path: "b.json", size: 20),
            ]),
            ModelSpec(id: .parakeetUltra, displayName: "Parakeet Ultra", repo: nil, files: []),
        ])
    }

    private func write(_ id: ModelID, _ path: String, bytes: Int) throws {
        let url = catalog().directory(for: id).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    func testBundledManifestLoads() throws {
        let c = try ModelCatalog.loadDefault(baseDirectory: base)
        XCTAssertEqual(c.models.map(\.id), [.parakeetV3, .parakeetUltra])
        XCTAssertEqual(c.spec(for: .parakeetV3)?.repo, "FluidInference/parakeet-tdt-0.6b-v3-coreml")
    }

    func testBundledModelsShowAnApproximateSize() throws {
        let c = try ModelCatalog.loadDefault(baseDirectory: base)
        for id in ModelID.selectable {
            let bytes = try XCTUnwrap(c.spec(for: id)?.displayBytes, "\(id)")
            XCTAssertGreaterThan(bytes, 100_000_000)
        }
        XCTAssertEqual(c.spec(for: .parakeetUltra)?.repo, "FluidInference/parakeet-ultra-coreml")
    }

    func testDisplayBytesPrefersTheExactFileList() {
        let spec = catalog().spec(for: .parakeetV3)!
        XCTAssertEqual(spec.displayBytes, 120)
        XCTAssertNil(catalog().spec(for: .parakeetUltra)?.displayBytes)
    }

    func testEveryModelIDHasASpec() throws {
        let c = try ModelCatalog.loadDefault(baseDirectory: base)
        for id in ModelID.allCases { XCTAssertNotNil(c.spec(for: id), "\(id)") }
    }

    func testModelsLiveOutsideAnyAppBundlePathAndPerModelFolder() {
        XCTAssertEqual(catalog().directory(for: .parakeetV3), base.appendingPathComponent("parakeet-v3", isDirectory: true))
    }

    func testTotalBytes() {
        XCTAssertEqual(catalog().spec(for: .parakeetV3)?.totalBytes, 120)
    }

    func testNotDownloaded() {
        XCTAssertEqual(catalog().diskState(of: .parakeetV3), .notDownloaded)
    }

    func testReadyWhenAllFilesHaveTheExpectedSize() throws {
        try write(.parakeetV3, "a/weights.bin", bytes: 100)
        try write(.parakeetV3, "b.json", bytes: 20)
        XCTAssertEqual(catalog().diskState(of: .parakeetV3), .ready)
        XCTAssertEqual(catalog().status(of: .parakeetV3), .ready)
    }

    func testIncompleteWhenAFileIsMissing() throws {
        try write(.parakeetV3, "a/weights.bin", bytes: 100)
        XCTAssertEqual(catalog().diskState(of: .parakeetV3), .incomplete(bytesPresent: 100, bytesTotal: 120))
    }

    func testTruncatedFileCountsAsIncomplete() throws {
        try write(.parakeetV3, "a/weights.bin", bytes: 60)
        try write(.parakeetV3, "b.json", bytes: 20)
        XCTAssertEqual(catalog().diskState(of: .parakeetV3), .incomplete(bytesPresent: 80, bytesTotal: 120))
    }

    func testWrongSizeFileIsNotReady() throws {
        try write(.parakeetV3, "a/weights.bin", bytes: 100)
        try write(.parakeetV3, "b.json", bytes: 25)
        if case .ready = catalog().diskState(of: .parakeetV3) { XCTFail("oversized file must not be ready") }
    }

    func testEmptyManifestIsNeverReady() {
        XCTAssertEqual(catalog().diskState(of: .parakeetUltra), .manifestMissing)
        XCTAssertEqual(catalog().status(of: .parakeetUltra), .manifestMissing)
    }

    func testDownloadingStatusClampsTheFraction() {
        XCTAssertEqual(catalog().status(of: .parakeetV3, downloadFraction: 0.4), .downloading(fraction: 0.4))
        XCTAssertEqual(catalog().status(of: .parakeetV3, downloadFraction: 7), .downloading(fraction: 1))
    }

    func testDeleteFreesTheModelAndIsRepeatable() throws {
        try write(.parakeetV3, "a/weights.bin", bytes: 100)
        try write(.parakeetV3, "b.json", bytes: 20)
        try catalog().delete(.parakeetV3)
        XCTAssertEqual(catalog().diskState(of: .parakeetV3), .notDownloaded)
        XCTAssertNoThrow(try catalog().delete(.parakeetV3))
    }
}
