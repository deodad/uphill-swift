import Foundation
import XCTest
@testable import UphillSwift

final class ClimbTests: XCTestCase {
  private let key = "Responsiveness / Open"
  private func recording(_ differences: [Double], mismatch: Bool = false, failed: Bool = false) -> ProbeRecording {
    func row(_ value: Double, candidate: Bool) -> [Metric] {
      [Metric("Responsiveness", "Open", value, "ms", target: 100),
       Metric("Quality", "Order", [1, 2, candidate && mismatch ? 4 : 3], "byte"),
       Metric("Quality", "Failed", candidate && failed ? 1 : 0, "failures", target: 0)]
    }
    return ProbeRecording(app: "App", device: "Phone", build: "Release", pairs: differences.enumerated().map { i, delta in
      .init(first: i.isMultiple(of: 2) ? "base" : "candidate", base: row(120, candidate: false),
            candidate: row(120 + delta, candidate: true))
    })
  }

  func testAlternatingProbeCaptureAndReplay() throws {
    var order: [Bool] = []
    let recording = try ProbeRecording.collect(count: 8, app: "App", device: "Phone", build: "B") { base in
      order.append(base)
      return [Metric("Responsiveness", "Open", base ? 160 : 100, "ms")]
    }
    XCTAssertEqual(order, Array(repeating: [true, false, false, true], count: 4).flatMap { $0 })
    let replay = try JSONDecoder().decode(ProbeRecording.self, from: readableJSON(recording))
    let report = try replay.analyze(metric: key, match: [], tolerance: 10)
    XCTAssertEqual(report.probeComparison?.verdict, .faster)
    XCTAssertEqual(report.probeComparison?.medianDelta, -60)
    XCTAssertEqual(report.changes?[key], -60)
    XCTAssertTrue(report.markdown().contains("160 → 100 ms"))
  }

  func testTimingVerdictsAreConservative() throws {
    func result(_ diff: [Double]) throws -> LaunchComparison.Verdict? {
      try recording(diff).analyze(metric: key, match: ["Quality / Order"], tolerance: 5).probeComparison?.verdict
    }
    XCTAssertEqual(try result([5, -5, 1, 3, 4, 0]), .withinTolerance)
    XCTAssertEqual(try result([6, 6, 6, 6, 6, 6]), .slower)
    XCTAssertEqual(try result([-10, -10, -10, -10, -10, 0]), .inconclusive)
    XCTAssertEqual(try result(Array(repeating: -8, count: 14) + [12, 30]), .faster)
    XCTAssertEqual(try result(Array(repeating: [-20, 15], count: 8).flatMap { $0 }), .inconclusive)
    XCTAssertThrowsError(try result([12, 12, 12]))
  }

  func testQualityInvalidatesAnApparentWin() throws {
    let diff = Array(repeating: -20.0, count: 8)
    let checks: Set<String> = ["Quality / Order"]
    XCTAssertThrowsError(try recording(diff, mismatch: true).analyze(metric: key, match: checks, tolerance: 0))
    XCTAssertThrowsError(try recording(diff, failed: true).analyze(metric: key, match: [], tolerance: 0))
    XCTAssertThrowsError(try recording(diff).analyze(metric: key, match: ["missing"], tolerance: 0))
    XCTAssertThrowsError(try recording(diff).analyze(metric: "Quality / Order", match: [], tolerance: 0))
    var pairs = recording(diff).pairs
    pairs[1] = pairs[0]
    let wrong = ProbeRecording(app: "App", device: "Phone", build: "B", pairs: pairs)
    XCTAssertThrowsError(try wrong.analyze(metric: key, match: [], tolerance: 0))
  }

  func testPointsAreProjectGainsNotRawMetricGaps() throws {
    var report = Report(app: "App", device: "Phone", build: "B")
    try report.append([Metric("A", "First", 200, "ms", target: 100),
                       Metric("A", "Second", 100, "ms", target: 100),
                       Metric("B", "Third", 200, "ms", target: 100), Metric("C", "Extra", 1, "B")])
    XCTAssertEqual(try XCTUnwrap(report.projectScore), 60, accuracy: 0.001)
    XCTAssertEqual(report.opportunities.map(\.key), ["B / Third", "A / First"])
    XCTAssertEqual(try XCTUnwrap(report.opportunities.first?.points), 20, accuracy: 0.001)
    report.errors.append("Missing result")
    XCTAssertNil(report.projectScore)
    XCTAssertTrue(report.brief[0].contains("No verdict"))
  }

  func testExactValuesNeverFreezeTimings() throws {
    var report = Report(app: "App", device: "Phone", build: "B")
    try report.append([Metric("Startup", "First draw", 123, "ms", target: 100)])
    XCTAssertThrowsError(try Accepted(report))
    try report.append([Metric("Footprint", "Executable", 1.000002, "MB")])
    let a = try Accepted(report)
    XCTAssertEqual(a.values, ["Footprint / Executable (bytes)": 1_000_002])
    report.metrics[0] = Metric("Startup", "First draw", 99, "ms")
    XCTAssertTrue(try Accepted(report).differences(from: a).isEmpty)
    report.metrics[1] = Metric("Footprint", "Executable", 1.000003, "MB")
    XCTAssertEqual(try Accepted(report).differences(from: a).count, 1)
    report.errors.append("Missing")
    XCTAssertThrowsError(try Accepted(report))
  }

  func testProjectConfigurationAndOverrides() throws {
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try ProjectSettings.create(in: root)
    XCTAssertThrowsError(try ProjectSettings.create(in: root))
    let url = root.appendingPathComponent("uphill.json")
    try readableJSON(ProjectSettings(scheme: "Client", ready: "inbox", scroll: "feed", runs: 7)).write(to: url)
    let options = try Options(["--runs", "4", "--ready", "home"], root: root)
    XCTAssertEqual(options.runs, 4)
    XCTAssertEqual(options.scheme, "Client")
    XCTAssertEqual(options.ready, "home")
    XCTAssertEqual(options.scroll, "feed")
    XCTAssertEqual(try Options(["check"], root: root).runs, 1)
    XCTAssertNil(try Options(["--pairs", "data", "--metric", key], root: root).scroll)
    try Data(#"{"budgtes": {}}"#.utf8).write(to: url)
    XCTAssertThrowsError(try Options([], root: root))
  }

  func testInvalidCombinations() {
    for args in [["--update", "--require-baseline"], ["--update", "--only", "probe"],
                 ["--metric", "name"], ["check", "--runs", "5"], ["check", "--require-targets"],
                 ["--pairs", "file", "--metric", key, "--device", "name"],
                 ["--compare-probe", "Old.app", "--app", "New.app", "--runs", "3", "--metric", key]] {
      XCTAssertThrowsError(try Options(args, root: cwd), "\(args)")
    }
  }
}

extension ClimbTests {
  func testProbeRejectsMissingOrDuplicateRecords() throws {
    let scenario = Scenario("probe", environment: [:])
    let value = Metric("Responsiveness", "Load", 42, "ms")
    let record = "UPHILL_RESULT " + String(decoding: try JSONEncoder().encode([value]), as: UTF8.self)
    XCTAssertEqual(try scenario.parse("loading…\n" + record + "\n").first?.value, 42)
    XCTAssertThrowsError(try scenario.parse(record + "\n" + record))
    XCTAssertThrowsError(try scenario.parse("unrelated output"))
    XCTAssertThrowsError(try scenario.parse("UPHILL_RESULT []"))
  }

  func testComparisonKeepsMissedTargetsAndEscapesUntrustedText() throws {
    let source = recording(Array(repeating: -10, count: 6))
    let report = try source.analyze(metric: key, match: ["Quality / Order"], tolerance: 0)
    XCTAssertEqual(report.probeComparison?.verdict, .faster)
    XCTAssertTrue(report.brief.contains { $0.contains("Still over budget") })
    XCTAssertFalse(report.metrics.contains { $0.name == "Order" })
    var named = Report(app: "A", device: "B", build: "C")
    try named.append([Metric("Action", "<b>|[name](@someone)", 2, "ms", target: 1)])
    XCTAssertFalse(named.markdown().contains("[name]"))
    XCTAssertFalse(named.markdown().contains("@someone"))
    XCTAssertFalse(named.html([:]).contains("<b>|"))
  }
}
