import Foundation
import XCTest
@testable import UphillSwift

final class ReportTests: XCTestCase {
  func testRoundsAndFailures() throws {
    var report = Report(app: "App", device: "VM", build: "Release")
    for (index, latency) in [100.0, 800, 120].enumerated() {
      try report.append([Metric("Tap", "Open", latency, "ms", target: 120),
                         Metric("Tap", "Landed", index == 1 ? 1 : 0, "failures", target: 0)], repeatRun: index != 0)
    }
    XCTAssertEqual(report.metrics.first?.value, 120)
    XCTAssertEqual(try XCTUnwrap(report.metrics.first?.score), 90, accuracy: 0.001)
    XCTAssertEqual(report.misses.map(\.name), ["Landed"])
    XCTAssertEqual(Metric("Tap", "Open", 240, "ms", target: 120).score, 50)
    XCTAssertThrowsError(try report.append([Metric("Tap", "Open", 1, "B")], repeatRun: true))
    XCTAssertThrowsError(try report.append([Metric("Tap", "Empty", [], "ms")]))
    XCTAssertThrowsError(try report.append([Metric("Tap", "Invalid", Double.nan, "ms")]))
  }

  func testComparableSamplesOnly() throws {
    var current = Report(app: "A", device: "iPhone", build: "Release")
    try current.append([Metric("Open", "Visible", [3, 7], "ms")])
    var old = Report(app: "A", device: "iPhone", build: "Release")
    try old.append([Metric("Open", "Visible", 10, "ms")])
    XCTAssertTrue(try current.compare(old).isEmpty)
    try old.append([Metric("Open", "Visible", 8, "ms")], repeatRun: true)
    XCTAssertEqual(try current.compare(old)["Open / Visible"], -4)
    old.errors.append("Incomplete")
    XCTAssertThrowsError(try current.compare(old))
    XCTAssertThrowsError(try current.compare(Report(app: "A", device: "iPad", build: "Release")))
  }

  func testEscapeHTMLAndReadJSON() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var report = Report(app: "<script>unsafe()</script>", device: "VM", build: "Debug")
    try report.append([Metric("Screen", "text <field>", [1, 2], "ms", target: 1, advice: "<img>")])
    try report.write(to: dir, changes: [:])
    let html = try String(contentsOf: dir.appendingPathComponent("report.html"), encoding: .utf8)
    XCTAssertFalse(html.contains("<script>"))
    XCTAssertFalse(html.contains("<img>"))
    XCTAssertTrue(html.contains("text &lt;field&gt;"))
    let data = try Data(contentsOf: dir.appendingPathComponent("report.json"))
    XCTAssertEqual(try JSONDecoder().decode(Report.self, from: data).metrics.first?.samples, [1, 2])
  }

  func testMetricKitBucketsAndMissingData() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let fixture = """
    {"networkTransferMetrics":{"cumulativeWifiDownload":"10,000 kB"},
     "applicationLaunchMetrics":{"histogrammedTimeToFirstDrawKey":{"histogramValue":{
       "1":{"bucketCount":2,"bucketEnd":"700 ms"},"0":{"bucketCount":8,"bucketEnd":"250 ms"}}}}}
    """
    try Data(fixture.utf8).write(to: path)
    let values = try importField(path).metrics
    XCTAssertEqual(values.first(where: { $0.name.contains("p90") })?.value, 700)
    XCTAssertEqual(values.first(where: { $0.name.contains("p50") })?.value, 250)
    XCTAssertEqual(values.first(where: { $0.unit == "kB" })?.value, 10000)
    try Data("{}".utf8).write(to: path)
    XCTAssertThrowsError(try importField(path))
  }

  func testArguments() throws {
    XCTAssertThrowsError(try Options(["--runs", "0"], root: cwd))
    XCTAssertThrowsError(try Options(["--app", "A.app", "--scheme", "Test"], root: cwd))
    XCTAssertThrowsError(try Options(["--baseline", ".uphill/report.json"], root: cwd))
    XCTAssertEqual(try Options(["--only", "work", "--only", "use"], root: cwd).only, ["use", "work"])
  }
}

extension ReportTests {
  func testBudgetRejectsTyposAndNegativeLimits() throws {
    var report = Report(app: "A", device: "VM", build: "Release")
    try report.append([Metric("Startup", "Ready", 101, "ms")])
    try report.setBudgets(["Startup / Ready": 100])
    XCTAssertEqual(report.misses.count, 1)
    XCTAssertThrowsError(try report.setBudgets(["Startup / Reday": 100]))
    XCTAssertThrowsError(try report.setBudgets(["Startup / Ready": -10]))
  }

  func testSimulatorRunsAreExclusive() throws {
    let simulator = Simulator(udid: UUID().uuidString, name: "Test", state: "Booted")
    let first = try SimulatorLock(simulator)
    try withExtendedLifetime(first) {
      XCTAssertThrowsError(try SimulatorLock(simulator))
    }
  }
}

extension ReportTests {
  func testGroupScoresUseOnlyBudgetedMetrics() throws {
    var report = Report(app: "App", device: "VM", build: "Release")
    try report.append([
      Metric("Startup", "First", 100, "ms", target: 100),
      Metric("Startup", "Ready", 200, "ms", target: 100),
      Metric("Startup", "Wait", 800, "ms"),
      Metric("Footprint", "Bundle", 0.0018, "MB")
    ])
    let html = report.html(["Startup / Ready": 40])
    XCTAssertTrue(html.contains("stroke-dasharray=\"70 100\""))
    XCTAssertTrue(html.contains("1 of 2 over budget"))
    XCTAssertTrue(html.contains("0.0018 MB"))
    XCTAssertTrue(html.contains("<td>+40</td>"))
    XCTAssertFalse(html.contains("href=\"#group-1\""))
    XCTAssertTrue(html.contains("id=\"group-1\""))
  }

  func testPartialReportWithoutBudgets() throws {
    var report = Report(app: "App", device: "VM", build: "Release")
    report.errors = ["No <data>"]
    try report.append([Metric("Network", "Bytes", 32, "B")])
    let html = report.html([:])
    XCTAssertTrue(html.contains("No &lt;data&gt;"))
    XCTAssertTrue(html.contains("No budgets set"))
    XCTAssertFalse(html.contains("<nav"))
    XCTAssertFalse(html.contains("<th>Change</th>"))
  }
}
