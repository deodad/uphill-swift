import Foundation
import XCTest
@testable import UphillSwift

final class ReleaseTests: XCTestCase {
  func testLaunchDecisions() throws {
    func decision(_ times: [Double]) throws -> LaunchComparison.Verdict {
      try LaunchComparison(base: [100, 100, 100], candidate: times, toleranceMS: 50).verdict
    }
    XCTAssertEqual(try decision([151, 220, 300]), .slower)
    XCTAssertEqual(try decision([20, 30, 49]), .faster)
    XCTAssertEqual(try decision([50, 100, 150]), .withinTolerance)
    XCTAssertEqual(try decision([99, 151, 600]), .inconclusive)
    XCTAssertEqual(try decision([49, 101, 201]).exitCode, 3)
    XCTAssertEqual(LaunchComparison.Verdict.slower.exitCode, 2)
    XCTAssertEqual(LaunchComparison.Verdict.faster.exitCode, 0)
    XCTAssertThrowsError(try decision([50, 100]))
    XCTAssertThrowsError(try decision([50, 0, 100]))
    XCTAssertThrowsError(try decision([50, .infinity, 100]))
  }

  func testAlternatesAndKeepsPairsInOrder() throws {
    var report = Report(app: "Example", device: "Simulator", build: "Release")
    var order = [Bool]()
    try report.pairedLaunches(count: 4, toleranceMS: 50) { isBase in
      order.append(isBase)
      return Double(order.count) + (isBase ? 100 : 250)
    }
    XCTAssertEqual(order, [true, false, false, true, true, false, false, true])
    XCTAssertEqual(report.launchComparison?.deltasMS, [151, 149, 151, 149])
    XCTAssertTrue(report.html([:]).contains("Launch: slower"))
    let decoded = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
    XCTAssertEqual(decoded.launchComparison?.verdict, .slower)
    var attempts = 0
    var interrupted = Report(app: "Example", device: "Simulator", build: "Release")
    XCTAssertThrowsError(try interrupted.pairedLaunches(count: 3, toleranceMS: 0) { _ in
      attempts += 1
      if attempts == 3 { throw Failure("No sample") }
      return 200
    })
    XCTAssertNil(interrupted.launchComparison)
    XCTAssertTrue(interrupted.metrics.isEmpty)
  }

  func testRejectsIgnoredArguments() throws {
    let pair = ["--app", "New.app", "--compare-launch", "Old.app"]
    XCTAssertEqual(try Options(pair, root: cwd).runs, 6)
    for args in [["--runs", "2"], ["--require-targets"], ["--scroll", "id"], ["--baseline", "base.json"],
                 ["--tolerance-ms", "nan"], ["--tolerance-ms", "-1"], ["--metrickit", "field.json"]] {
      XCTAssertThrowsError(try Options(pair + args, root: cwd))
    }
    XCTAssertThrowsError(try Options(["--xcresult", "run", "--runs", "5"], root: cwd))
    XCTAssertThrowsError(try Options(["--tolerance-ms", "100"], root: cwd))
    XCTAssertThrowsError(try Options(["--only", "probe", "--ready", "inbox"], root: cwd))
  }

  func testGatesRequireEvidence() throws {
    var report = Report(app: "Example", device: "Simulator", build: "Release")
    try report.append([Metric("Field", "Draw", 40, "ms")])
    _ = report.validate(baseline: nil, requireTargets: true, requireSystem: false)
    XCTAssertTrue(report.errors.contains { $0.contains("No targets") })
    report.errors = []
    try report.setBudgets(["Field / Draw": 50])
    _ = report.validate(baseline: nil, requireTargets: true, requireSystem: false)
    XCTAssertTrue(report.errors.isEmpty)
    _ = report.validate(baseline: nil, requireTargets: true, requireSystem: true)
    XCTAssertTrue(report.errors.contains { $0.contains("Startup") })
  }

  func testNoSilentBaselineMismatch() throws {
    var base = Report(app: "Demo", device: "sim", build: "release")
    try base.append([Metric("Launch", "Open", 30, "ms", target: 50)])
    var current = Report(app: "Demo", device: "sim", build: "release")
    try current.append([Metric("Launch", "Open", [40, 45], "ms", target: 50)])
    XCTAssertTrue(current.validate(baseline: base, requireTargets: false, requireSystem: false).isEmpty)
    XCTAssertFalse(current.errors.isEmpty)
    current.errors = []
    let common = Metric("Bundle", "Size", 30, "MB")
    try base.append([common])
    try current.append([common])
    let matched = current.validate(baseline: base, requireTargets: true, requireSystem: false)
    XCTAssertEqual(matched, ["Bundle / Size": 0])
    XCTAssertFalse(current.errors.isEmpty)
    XCTAssertTrue(current.notes.contains { $0.contains("Launch / Open") })
  }
}
