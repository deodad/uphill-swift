import Foundation

// The evaluator can hand this file to an optimizer without exposing raw samples,
// app output, filesystem paths, simulator identifiers or the confirmation case.
struct TrialFeedback: Codable {
  struct Timing: Codable {
    let baseMS, candidateMS, pairedChangeMS: Double
    let pairs, faster, slower: Int
    let verdict: LaunchComparison.Verdict

    init(_ comparison: ProbeComparison) {
      baseMS = Metric("", "", comparison.base, "ms").median
      candidateMS = Metric("", "", comparison.candidate, "ms").median
      pairedChangeMS = comparison.medianDelta
      pairs = comparison.base.count
      faster = comparison.faster
      slower = comparison.slower
      verdict = comparison.verdict
    }
  }

  let trial: Int
  let candidateSHA256, planSHA256: String
  let decision: String
  let measured: Timing?
  let action: Timing?
  let blocked: Bool

  init(entry: Study.Entry, result: Study.Result) {
    trial = entry.trial
    candidateSHA256 = entry.candidateSHA256
    planSHA256 = entry.planSHA256
    decision = result.decision
    measured = result.comparison.map(Timing.init)
    action = result.gates?.action.map(Timing.init) ?? measured
    blocked = result.error != nil || result.gates?.reasons.isEmpty == false
  }
}
