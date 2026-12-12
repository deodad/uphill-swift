import Foundation

extension ProbeRecording {
  var allPairs: [Pair] { (warmup.map { [$0] } ?? []) + pairs }
}

struct StudyGates: Codable {
  var action: ProbeComparison?
  var reasons: [String] = []
  var regressed = false

  init(plan: StudyPlan, recording: ProbeRecording) throws {
    if let key = plan.action {
      let report = try recording.analyze(metric: key, match: Set(plan.match), tolerance: plan.toleranceMS)
      guard let comparison = report.probeComparison else { throw Failure("Missing action: \(key).") }
      action = comparison
      if comparison.verdict != .faster {
        reasons.append("Whole action must also improve. \(comparison.headline)")
        regressed = comparison.verdict == .slower
      }
    }
    // A component win cannot override a budgeted end-to-end interaction.
    var clocks = Set<String>()
    for pair in recording.allPairs {
      for row in pair.base + pair.candidate {
        if row.group == "Responsiveness", row.unit == "ms", row.target != nil {
          clocks.insert(row.key)
        }
      }
    }
    for key in clocks.sorted() {
      guard let budget = recording.pairs.first?.base.first(where: { $0.key == key })?.target else {
        throw Failure("Missing reference budget: \(key).")
      }
      func time(_ rows: [Metric]) throws -> Double {
        guard let m = rows.first(where: { $0.key == key }), m.unit == "ms", m.target == budget,
              m.samples.count == 1, m.samples[0] > 0 else {
          throw Failure("Missing or changed interaction budget or measurement: \(key).")
        }
        return m.samples[0]
      }
      if let first = recording.warmup {
        _ = try time(first.base)
        _ = try time(first.candidate)
      }
      let base = try recording.pairs.map { try time($0.base) }
      let candidate = try recording.pairs.map { try time($0.candidate) }
      let median = Metric("", "", candidate, "ms").median
      let change = ProbeComparison(key: key, base: base, candidate: candidate, toleranceMS: plan.toleranceMS, checks: [])
      if median > budget {
        reasons.append("\(key) took \(number(median)) ms, over its \(number(budget)) ms budget.")
        regressed = true
      } else if change.verdict == .slower {
        reasons.append("Budgeted interaction regressed. \(change.headline)")
        regressed = true
      }
    }
  }
}
