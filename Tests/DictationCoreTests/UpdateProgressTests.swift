import XCTest
@testable import DictationCore

final class UpdateProgressTests: XCTestCase {
    /// Feeds lines as update.sh / build-app.sh / SwiftPM print them.
    private func run(_ lines: [String]) -> (UpdateProgressParser, [UpdateProgress]) {
        var parser = UpdateProgressParser()
        var changes: [UpdateProgress] = []
        for line in lines { if let p = parser.consume(Substring(line)) { changes.append(p) } }
        return (parser, changes)
    }

    func testStartsPreparing() {
        XCTAssertEqual(UpdateProgressParser().progress, UpdateProgress(phase: .preparing))
    }

    func testFetchAndCheckoutStayInPreparing() {
        let (p, changes) = run(["== git fetch", "From github.com:x/y", "== checkout v0.1.3", "== build v0.1.3"])
        XCTAssertEqual(p.progress.phase, .preparing)
        XCTAssertTrue(changes.isEmpty)
    }

    func testSwiftBuildMarkerStartsCompilingWithoutAFraction() {
        let (p, _) = run(["== swift build (release), version 0.1.3", "Building for production..."])
        XCTAssertEqual(p.progress, UpdateProgress(phase: .compiling))
    }

    func testStepCounterGivesTheFraction() {
        let (p, _) = run(["== swift build (release), version 0.1.3", "[1/4] Compiling A", "[3/4] Compiling B"])
        XCTAssertEqual(p.progress, UpdateProgress(phase: .compiling, fraction: 0.75))
    }

    func testFractionNeverGoesBackwardsWhenTheTotalGrows() {
        let (p, _) = run(["[5/10] Planning", "[6/40] Compiling X"])
        XCTAssertEqual(p.progress.fraction, 0.5)
    }

    func testAssemblingAndSigningAreFinishing() {
        let (p, _) = run(["[40/40] Linking Dictation", "== assembling /x/Dictation.app", "== codesign (Dictation Local Signing)"])
        XCTAssertEqual(p.progress, UpdateProgress(phase: .finishing))
    }

    func testNeverMovesBackToAnEarlierPhase() {
        let (p, _) = run(["== assembling /x", "[1/2] Compiling late output", "== swift build again"])
        XCTAssertEqual(p.progress.phase, .finishing)
    }

    func testIgnoresOrdinaryAndMalformedLines() {
        XCTAssertNil(UpdateProgressParser.stepCounter("Compiling [module]"))
        XCTAssertNil(UpdateProgressParser.stepCounter("[a/b] x"))
        XCTAssertNil(UpdateProgressParser.stepCounter("[3/0] x"))
        XCTAssertEqual(UpdateProgressParser.stepCounter("[12/345] Compiling Foo.swift")?.0, 12)
        let (_, changes) = run(["warning: something", "", "   "])
        XCTAssertTrue(changes.isEmpty)
    }

    func testOverallIsMonotonicAcrossPhases() {
        let steps = [
            UpdateProgress(phase: .preparing),
            UpdateProgress(phase: .compiling),
            UpdateProgress(phase: .compiling, fraction: 0.5),
            UpdateProgress(phase: .compiling, fraction: 1),
            UpdateProgress(phase: .finishing),
            UpdateProgress(phase: .installing),
        ]
        for (a, b) in zip(steps, steps.dropFirst()) { XCTAssertLessThanOrEqual(a.overall, b.overall) }
    }
}
