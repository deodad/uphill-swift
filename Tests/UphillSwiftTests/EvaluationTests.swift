import Foundation
import XCTest
@testable import UphillSwift

final class EvaluationTests: XCTestCase {
  let metric = "Responsiveness / Search"
  let action = "Responsiveness / Action"

  func plan() -> StudyPlan {
    StudyPlan(app: "example", baseSHA256: "hash", simulator: "sim", device: "phone", build: "build",
              metric: metric, match: ["Quality / IDs"], runs: 6, toleranceMS: 5, holdout: "edit")
  }

  func sample(actionMS: Double = 110, budget: Double? = 120, missing: Bool = false) throws -> ProbeRecording {
    try .collect(count: 6, app: "example", device: "phone", build: "build") { base in
      var rows = [Metric("Responsiveness", "Search", base ? 40 : 10, "ms"),
                  Metric("Quality", "IDs", [1, 2], "id")]
      if !missing || base {
        rows.append(Metric("Responsiveness", "Action", base ? 90 : actionMS, "ms", target: budget))
      }
      return rows
    }
  }

  func testProcessExitMustBeKnownAndSuccessful() {
    XCTAssertNoThrow(try ProbeExit.validate(0))
    XCTAssertThrowsError(try ProbeExit.validate(17 << 8)) { XCTAssertTrue(String(describing: $0).contains("17")) }
    XCTAssertThrowsError(try ProbeExit.validate(9))
    XCTAssertThrowsError(try ProbeExit.wait(pid: Int32.max, timeout: 0.01))
  }

  func testMovingCostOutsideTheTimerCannotWin() throws {
    let recording = try sample(actionMS: 180)
    let report = try plan().evaluate(recording, confirming: false)
    XCTAssertEqual(report.probeComparison?.verdict, .faster)
    let gates = try StudyGates(plan: plan(), recording: recording)
    XCTAssertTrue(gates.regressed)
    XCTAssertTrue(gates.reasons.joined().contains("120 ms"))
    XCTAssertTrue(try StudyGates(plan: plan(), recording: sample()).regressed)
    XCTAssertThrowsError(try StudyGates(plan: plan(), recording: sample(missing: true)))
    XCTAssertTrue(try StudyGates(plan: plan(), recording: sample(actionMS: 50)).reasons.isEmpty)
  }

  func testUnbudgetedActionMustAlsoWinWhenSelected() throws {
    var rules = plan()
    rules.action = action
    let unclear = try StudyGates(plan: rules, recording: sample(actionMS: 88, budget: nil))
    XCTAssertFalse(unclear.regressed)
    XCTAssertFalse(unclear.reasons.isEmpty)
    XCTAssertEqual(unclear.action?.verdict, .withinTolerance)
    XCTAssertThrowsError(try StudyGates(plan: rules, recording: sample(budget: nil, missing: true)))
    XCTAssertTrue(try StudyGates(plan: rules, recording: sample(actionMS: 60, budget: nil)).reasons.isEmpty)
  }

  func testWarmupDoesNotVoteButMustBeValid() throws {
    var rules = plan()
    rules.warmup = true
    var recording = try sample()
    XCTAssertThrowsError(try rules.evaluate(recording, confirming: false))
    let p = recording.pairs[0]
    recording.warmup = .init(first: "candidate", base: p.candidate, candidate: p.base)
    let result = try rules.evaluate(recording, confirming: false)
    XCTAssertEqual(result.probeComparison?.faster, 6)
    XCTAssertEqual(result.probeComparison?.base.count, 6)
    recording.warmup = .init(first: "candidate", base: p.base, candidate: p.candidate + [Metric("Quality", "Failed", 1, "failures")])
    XCTAssertThrowsError(try rules.evaluate(recording, confirming: false))
  }

  func testExtraCaseAndUnsafeIDRejected() throws {
    let source = try sample()
    let rows = [Metric("Quality", "Case: edit", 1, "count"), Metric("Quality", "Case: original", 1, "count")]
    let recorded = try ProbeRecording.collect(count: 6, app: "example", device: "phone", build: "build") { _ in
      source.pairs[0].base + rows
    }
    XCTAssertThrowsError(try plan().evaluate(recorded, confirming: true))
    XCTAssertThrowsError(try ProbeRecording.validateIdentity(Metric("Quality", "IDs", 9_007_199_254_740_992, "id")))
    XCTAssertNoThrow(try ProbeRecording.validateIdentity(Metric("Quality", "IDs", 9_007_199_254_740_991, "id")))
  }

  func testOrderAndNoisePlanning() throws {
    XCTAssertEqual([6, 8, 9, 12, 16, 30].map(ProbeComparison.requiredWins), [6, 8, 8, 10, 13, 21])
    func baseline(_ delta: [Double]) -> ProbeComparison {
      ProbeComparison(key: metric, base: Array(repeating: 100, count: 12),
                      candidate: delta.map { 100 + $0 }, toleranceMS: 5, checks: [])
    }
    let quiet = baseline(Array(repeating: 0, count: 12))
    let shifted = baseline(Array(repeating: [20.0, -20.0], count: 6).flatMap { $0 })
    let clean = try Calibration(baseline: quiet, effectMS: 15)
    let noisy = try Calibration(baseline: shifted, effectMS: 15)
    XCTAssertTrue((12...30).contains(clean.runs))
    XCTAssertGreaterThan(clean.estimatedChance, noisy.estimatedChance)
    XCTAssertTrue(shifted.byOrder.contains("candidate first -20"))
    XCTAssertThrowsError(try Calibration(baseline: baseline(Array(repeating: 20, count: 12)), effectMS: 15))
    XCTAssertThrowsError(try Calibration(baseline: quiet, effectMS: 5))
  }

  func testStudyOptionsAreFrozen() throws {
    let args = ["start", "Base.app", "--action", action, "--match", "Quality / IDs", "--tolerance-ms", "5"]
    let warmed = try StudyCommand(args, root: cwd)
    XCTAssertEqual(warmed.metric, action)
    XCTAssertTrue(warmed.warmup)
    let both = try StudyCommand(args + ["--metric", metric, "--include-first"], root: cwd)
    XCTAssertFalse(both.warmup)
    XCTAssertEqual(both.action, action)
    XCTAssertThrowsError(try StudyCommand(args + ["--runs", "6", "--calibrate-ms", "10"], root: cwd))
    XCTAssertThrowsError(try StudyCommand(["confirm", "1", "--action", action], root: cwd))
    XCTAssertThrowsError(try StudyCommand(args + ["--match", action], root: cwd))
  }

  func testInvalidFeedbackOmitsAppDiagnostics() throws {
    let entry = Study.Entry(trial: 1, candidateSHA256: "candidate", planSHA256: "plan", started: Date())
    let result = Study.Result(decision: "invalid", comparison: nil, error: "Private fixture and path")
    let feedback = TrialFeedback(entry: entry, result: result)
    XCTAssertTrue(feedback.blocked)
    XCTAssertFalse(String(decoding: try readableJSON(feedback), as: UTF8.self).contains("Private"))
  }
}
