import Foundation

private struct ProbeConfiguration: Encodable {
  let bundle: String
  let runs: Int
  let environment: [String: String]
  let ready: String?
  let scroll: String?
}

extension Report {
  mutating func systemTests(simulator: Simulator, config: App, options: Options, scratch: URL) throws {
    let resources = Bundle.module.resourceURL!.appendingPathComponent("Resources")
    let project = scratch.appendingPathComponent("Runner.xcodeproj")
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    try fm.copyItem(at: resources.appendingPathComponent("project.pbxproj"), to: project.appendingPathComponent("project.pbxproj"))
    let settings = ProbeConfiguration(bundle: app, runs: options.runs, environment: config.environment,
                                      ready: options.ready, scroll: options.scroll)
    let code = try String(contentsOf: resources.appendingPathComponent("Probe.swift"), encoding: .utf8)
      .replacingOccurrences(of: "UPHILL_CONFIGURATION", with: JSONEncoder().encode(settings).base64EncodedString())
    try code.write(to: scratch.appendingPathComponent("Probe.swift"), atomically: true, encoding: .utf8)
    let result = scratch.appendingPathComponent("Probe.xcresult")
    let log = try execute("xcodebuild", ["-project", project.path, "-scheme", "UphillTests",
      "-destination", "platform=iOS Simulator,id=\(simulator.udid)", "-derivedDataPath", scratch.appendingPathComponent("Build").path,
      "-parallel-testing-enabled", "NO", "-resultBundlePath", result.path, "test"],
      timeout: 300 + Double(options.runs) * 60, log: options.output.appendingPathComponent("xctest.log"))
    let raw = try testMetrics(result)
    var seen = Set<String>()
    for test in raw {
      let launch = test.testIdentifier.contains("testLaunch")
      let scroll = test.testIdentifier.contains("testScroll")
      let context = launch ? "Launch" : scroll ? "Scroll" : "Resume"
      for metric in test.testRuns.flatMap(\.metrics) where !metric.measurements.isEmpty {
        let id = metric.identifier ?? ""
        let unit = metric.unitOfMeasurement
        let samples = metric.measurements
        if id.contains("Clock.time.monotonic") {
          seen.insert(context)
          try append([Metric(launch ? "Startup" : "Responsiveness", context + " · XCTest wall time", samples.map { $0 * 1000 }, "ms")])
        } else if launch && unit == "s" {
          try append([Metric("Startup", metric.displayName, samples.map { $0 * 1000 }, "ms")])
          seen.insert("First frame")
        } else if id.contains("CPU-") && id.hasSuffix(".time") {
          try append([Metric("Efficiency", context + " · CPU time", samples.map { $0 * 1000 }, "ms")])
        } else if id.hasSuffix(".physical_peak") || id.hasSuffix(".physical") || id.hasSuffix(".logical_writes") {
          let label = id.hasSuffix(".physical_peak") ? "peak memory" : id.hasSuffix(".physical") ? "memory change" : "disk writes"
          try append([Metric("Efficiency", context + " · " + label, samples, unit)])
        } else if id.localizedCaseInsensitiveContains("hitch") {
          try append([Metric("Smoothness", context + " · " + metric.displayName, samples, unit)])
        }
      }
    }
    notes.append("XCTest wall time includes automation and waiting for idle. It is not time to first frame.")
    if !seen.contains("First frame") { notes.append("XCTest returned no first-frame sample on this simulator.") }
    let marker = "UPHILL_AUDIT "
    guard let record = log.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(marker) }),
          let data = Data(base64Encoded: String(record.dropFirst(marker.count))) else { throw Failure("Accessibility audit did not finish.") }
    let issues = try JSONDecoder().decode([String: Int].self, from: data)
    try append([Metric("Quality", "Initial screen accessibility issues", Double(issues.values.reduce(0, +)), "failures",
                            target: 0, advice: "Review Dynamic Type, contrast, clipped text and labels in Accessibility Inspector.")])
    for (name, count) in issues.sorted(by: { $0.key < $1.key }) {
      try append([Metric("Quality", name, Double(count), "issues")])
    }
    for key in ["Launch", "Resume"] + (options.scroll == nil ? [] : ["Scroll"]) where !seen.contains(key) {
      throw Failure("No XCTest \(key) measurements. See xctest.log.")
    }
  }
}

struct Test: Decodable {
  struct Run: Decodable {
    struct Device: Decodable { let deviceName: String }
    struct Metric: Decodable {
      let identifier: String?
      let displayName, unitOfMeasurement: String
      let measurements: [Double]
    }
    let device: Device
    let metrics: [Metric]
  }
  let testIdentifier: String
  let testRuns: [Run]
}

func testMetrics(_ result: URL) throws -> [Test] {
  let json = try execute("xcrun", ["xcresulttool", "get", "test-results", "metrics", "--path", result.path])
  return try JSONDecoder().decode([Test].self, from: Data(json.utf8))
}

func importTests(_ result: URL) throws -> Report {
  let tests = try testMetrics(result)
  let devices = Set(tests.flatMap(\.testRuns).map(\.device.deviceName))
  guard devices.count == 1, let device = devices.first else { throw Failure("Use an XCTest performance result for one device.") }
  var report = Report(app: result.deletingPathExtension().lastPathComponent, device: device, build: "Imported XCTest")
  for test in tests {
    for item in test.testRuns.flatMap(\.metrics) where !item.measurements.isEmpty {
      try report.append([Metric("XCTest", test.testIdentifier + " · " + item.displayName, item.measurements, item.unitOfMeasurement)], repeatRun: true)
    }
  }
  guard !report.metrics.isEmpty else { throw Failure("No performance metrics in result.") }
  return report
}
