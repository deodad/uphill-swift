import Foundation
import XCTest
@testable import UphillSwift

final class StudyTests: XCTestCase {
  private let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  private var candidate: URL { root.appendingPathComponent("Input.app") }
  private var study: Study { Study(root: root.appendingPathComponent("study")) }

  override func setUpWithError() throws {
    try fm.createDirectory(at: candidate, withIntermediateDirectories: true)
    let info: [String: Any] = ["CFBundleExecutable": "Client", "CFBundleIdentifier": "example.client",
                               "CFBundleSupportedPlatforms": ["iPhoneSimulator"]]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: candidate.appendingPathComponent("Info.plist"))
    let file = candidate.appendingPathComponent("Client")
    try Data("original".utf8).write(to: file)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    try study.start(candidate, plan: plan)
    try Data("optimized".utf8).write(to: file)
  }

  override func tearDownWithError() throws { try fm.removeItem(at: root) }

  private func plan(_ hash: String) -> StudyPlan {
    StudyPlan(app: "example.client", baseSHA256: hash, simulator: "uuid", device: "Phone", build: "Xcode",
              metric: "Time / Search", match: ["Quality / IDs"], runs: 6, toleranceMS: 5, holdout: "rename")
  }

  private func sample(ms: Double = 80, edit: String? = nil, stale: Bool = false) throws -> ProbeRecording {
    try .collect(count: 6, app: "example.client", device: "Phone", build: "Xcode") { base in
      var values = [Metric("Time", "Search", base ? 100 : ms, "ms"),
                    Metric("Quality", "IDs", (!base && stale) ? [2, 1] : [1, 2], "id")]
      if let edit { values.append(Metric("Quality", "Case: \(edit)", 1, "count")) }
      return values
    }
  }

  @discardableResult private func explore(ms: Double = 80) throws -> Int32 {
    try study.run(candidate: candidate, selection: nil) { _, _, _, holdout in
      XCTAssertNil(holdout)
      return try self.sample(ms: ms)
    }
  }

  func testOneFreshConfirmationOfTheSelectedSnapshot() throws {
    XCTAssertEqual(try explore(ms: 98), 3)
    XCTAssertEqual(try explore(), 0)
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 1) { _, _, _, _ in throw Failure("not eligible") })
    try explore(ms: 120)
    try fm.removeItem(at: candidate)
    var calls = 0
    let code = try study.run(candidate: nil, selection: 2) { _, base, selected, holdout in
      calls += 1
      XCTAssertEqual(holdout, "rename")
      XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("Client")), Data("original".utf8))
      XCTAssertEqual(try Data(contentsOf: selected.appendingPathComponent("Client")), Data("optimized".utf8))
      return try self.sample(ms: 86, edit: holdout)
    }
    XCTAssertEqual(code, 0)
    XCTAssertEqual(try study.result(study.confirmation)?.comparison?.medianDelta, -14)
    XCTAssertEqual(try study.result(study.confirmation)?.decision, "accepted")
    XCTAssertEqual(try study.trials(), [1, 2, 3])
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 2) { _, _, _, _ in calls += 1; return try self.sample() })
    XCTAssertEqual(calls, 1)
    XCTAssertTrue(try study.history().contains { $0.contains("confirmation #2") })
  }

  func testWrongResultsCloseTheStudyEvenIfFaster() throws {
    try explore()
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 1) { _, _, _, name in
      try self.sample(edit: name, stale: true)
    })
    XCTAssertTrue(try XCTUnwrap(study.result(study.confirmation)?.error).contains("IDs differs"))
    XCTAssertTrue(fm.fileExists(atPath: study.confirmation.appendingPathComponent("pairs.json").path))
    XCTAssertThrowsError(try explore())
  }

  func testNoPoolingOrRetryForUnclearConfirmation() throws {
    try explore()
    let code = try study.run(candidate: nil, selection: 1) { _, _, _, name in try self.sample(ms: 99, edit: name) }
    XCTAssertEqual(code, 3)
    XCTAssertEqual(try study.result(study.confirmation)?.decision, "not accepted")
    XCTAssertThrowsError(try explore())
  }

  func testFailedCollectionCannotReopenConfirmation() throws {
    try explore()
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 1) { _, _, _, _ in throw Failure("interrupted") })
    XCTAssertEqual(try study.result(study.confirmation)?.decision, "invalid")
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 1) { _, _, _, name in try self.sample(edit: name) })
  }

  func testIgnoredHoldoutInvalidatesAWin() throws {
    let rules = plan("digest")
    XCTAssertThrowsError(try rules.evaluate(sample(), confirming: true))
    XCTAssertThrowsError(try rules.evaluate(sample(edit: "other"), confirming: true))
    XCTAssertNoThrow(try rules.evaluate(sample(edit: "rename"), confirming: true))
  }

  func testNoPlanOrBuildDrift() throws {
    XCTAssertThrowsError(try study.start(candidate, plan: plan))
    try explore()
    try Data("changed".utf8).write(to: study.trial(1).appendingPathComponent("Candidate.app/asset"))
    XCTAssertThrowsError(try study.run(candidate: nil, selection: 1) { _, _, _, _ in try self.sample() })
    XCTAssertFalse(fm.fileExists(atPath: study.confirmation.path))
    try Data("changed".utf8).write(to: study.base.appendingPathComponent("Client"))
    XCTAssertThrowsError(try explore())
    try Data("{}".utf8).write(to: study.root.appendingPathComponent("plan.json"))
    XCTAssertThrowsError(try study.load())
  }

  func testStudyCLIRejectsMissingChecksAndOverrides() throws {
    let args = ["start", "Base.app", "--metric", "Time / Open", "--tolerance-ms", "5"]
    XCTAssertNoThrow(try StudyCommand(args + ["--match", "Quality / IDs"], root: root))
    for bad in [args, args + ["--match", "Time / Open"], ["trial", "Fast.app", "--runs", "6"],
                ["confirm", "1", "--pairs", "pairs.json"], ["confirm", "0"], ["history", "--metric", "Other"]] {
      XCTAssertThrowsError(try StudyCommand(bad, root: root))
    }
  }
}
