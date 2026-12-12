import Foundation
import XCTest
@testable import UphillSwift

final class FirstRunTests: XCTestCase {
  func testCIAndExplicitCounts() throws {
    XCTAssertEqual(try Options([], root: cwd, environment: [:]).runs, 3)
    XCTAssertEqual(try Options([], root: cwd, environment: ["CI": "true"]).runs, 5)
    XCTAssertEqual(try Options([], root: cwd, environment: ["CI": "false"]).runs, 3)
    XCTAssertEqual(try Options(["--require-targets"], root: cwd, environment: [:]).runs, 5)
    XCTAssertEqual(try Options(["--runs", "1", "--require-targets"], root: cwd).runs, 1)
    XCTAssertFalse(try Options(["--no-default-budgets"], root: cwd).starterBudgets)
  }

  func testSchemes() throws {
    let list = Schemes(project: .init(schemes: ["Demo Mac", "Demo iOS", "Demo iOS Tests"]), workspace: nil)
    XCTAssertEqual(try list.select("Demo"), "Demo iOS")
    XCTAssertEqual(try list.select("Demo Mac"), "Demo Mac")
    let many = Schemes(project: nil, workspace: .init(schemes: ["First iOS", "Second iOS"]))
    XCTAssertThrowsError(try many.select("Unrelated"))
    let project = cwd.appendingPathComponent("Demo.xcodeproj")
    let workspace = cwd.appendingPathComponent("Demo.xcworkspace")
    XCTAssertEqual(try Schemes.project(in: [project, workspace]), workspace)
    XCTAssertThrowsError(try Schemes.project(in: [workspace, cwd.appendingPathComponent("Other.xcodeproj")]))
  }

  func testDeployment() throws {
    XCTAssertThrowsError(try BuildTarget.checkDeployment("13.4", minimum: "15.0")) { error in
      XCTAssertTrue(String(describing: error).contains("--deployment-target 15.0"))
    }
    XCTAssertNoThrow(try BuildTarget.checkDeployment("15.0", minimum: "15.0"))
    XCTAssertThrowsError(try Options(["--deployment-target", "15.0 invalid"], root: cwd))
    XCTAssertThrowsError(try Options(["--app", "Product.app", "--deployment-target", "15.0"], root: cwd))
    XCTAssertEqual(try Options(["--deployment-target", "15.0"], root: cwd).deploymentTarget, "15.0")
  }

  func testMixedSamplesAndOverrides() throws {
    var report = Report(app: "Example", device: "Simulator", build: "Release")
    try report.append([
      Metric("Startup", "Simulator first frame", [910, 950, 1300], "ms"),
      Metric("Efficiency", "Resume · CPU time", 140, "ms"),
      Metric("Efficiency", "Resume · peak memory", 200, "MB"),
      Metric("Footprint", "Simulator bundle", 110, "MB")
    ])
    try report.setBudgets(["Footprint / Simulator bundle": 120])
    report.applyStarterBudgets()
    XCTAssertEqual(report.metrics.map(\.target), [1000, 100, nil, 120])
    XCTAssertEqual(report.misses.map(\.name), ["Resume · CPU time"])
    XCTAssertEqual(report.metrics.filter(\.mixed).map(\.name), ["Simulator first frame"])
    XCTAssertTrue(report.html([:]).contains("3 samples · 910–1,300 ms"))
  }

  func testPartialAndUnrelatedLaunchMetricsStayUnscored() throws {
    let clock = Test.Run.Metric(identifier: "Clock.time.monotonic", displayName: "Clock", unitOfMeasurement: "s", measurements: [4, 5])
    let cpu = Test.Run.Metric(identifier: "CPU-foo.time", displayName: "CPU", unitOfMeasurement: "s", measurements: [0.1, 0.2])
    func test(_ name: String, _ metrics: [Test.Run.Metric]) -> Test {
      Test(testIdentifier: name, testRuns: [.init(device: .init(deviceName: "Phone"), metrics: metrics)])
    }
    let raw = [test("testLaunch", [clock, cpu]), test("testResume", [clock])]
    var report = Report(app: "Example", device: "Simulator", build: "Release")
    try report.addMeasurements(raw, expected: 2, scroll: false) { [400] }
    report.applyStarterBudgets()
    XCTAssertTrue(report.metrics.allSatisfy { $0.target == nil })
    XCTAssertTrue(report.html([:]).contains("First frame unavailable: 1/2"))
    var full = Report(app: "Example", device: "Simulator", build: "Release")
    try full.addMeasurements(raw, expected: 2, scroll: false) { [400, 500] }
    full.applyStarterBudgets()
    XCTAssertEqual(full.metrics.filter { $0.target != nil }.map(\.value), [450])
    let launch = Test.Run.Metric(identifier: "app.launch", displayName: "Application Launch", unitOfMeasurement: "s", measurements: [0.3, 0.4])
    var native = Report(app: "Example", device: "Simulator", build: "Release")
    try native.addMeasurements([test("testLaunch", [clock, launch]), test("testResume", [clock])],
                               expected: 2, scroll: false) { XCTFail("Unexpected fallback"); return [] }
    native.applyStarterBudgets()
    XCTAssertEqual(native.metrics.filter { $0.target != nil }.map(\.value), [350])
  }

  func testFirstFrameRequiresMatchedSignpostsInMeasuredWindow() throws {
    let begin = #"{"subsystem":"com.apple.app_launch_measurement","signpostName":"ApplicationFirstFramePresentation","signpostID":1,"processID":77,"signpostType":"begin","processImagePath":"/System/SpringBoard.app/SpringBoard","machTimestamp":110,"formatString":"%{public, signpost.description:begin_time}llu","eventMessage":"IsForeground=1 100"}"#
    let end = #"{"subsystem":"com.apple.app_launch_measurement","signpostName":"ApplicationFirstFramePresentation","signpostID":1,"processID":88,"signpostType":"end","processImagePath":"/Demo.app/Demo","machTimestamp":180}"#
    func samples(_ log: String, _ app: String = "/Demo.app/Demo", pid: Int = 88, since: UInt64 = 80) -> [Double] {
      var events = FrameEvents(executable: app)
      let data = Data((log + "\n").utf8)
      events.consume(data.prefix(50))
      events.consume(data.dropFirst(50))
      return [events.milliseconds(pid: pid, since: since)].compactMap { $0 }
    }
    XCTAssertTrue(samples(begin + "\n" + end, pid: 90).isEmpty)
    XCTAssertTrue(samples(begin + "\n" + end, since: 150).isEmpty)
    XCTAssertEqual(samples([begin, begin, end].joined(separator: "\n")).count, 1)
    XCTAssertTrue(samples(begin + "\n" + end, "/Unrelated").isEmpty)
    XCTAssertTrue(samples(begin + "\n" + end.replacingOccurrences(of: "180", with: "90")).isEmpty)
    XCTAssertTrue(samples(begin + "\n" + end.replacingOccurrences(of: "ID\":1", with: "ID\":9")).isEmpty)
    XCTAssertTrue(samples(begin + "\n" + end.replacingOccurrences(of: "Presentation", with: "PresentationResponsive")).isEmpty)
    XCTAssertTrue(samples([begin, end, begin, end].joined(separator: "\n")).isEmpty)
    XCTAssertTrue(samples("not an event\n" + end).isEmpty)
  }
}
