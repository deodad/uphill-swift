import Foundation

struct Opportunity: Codable {
  let key: String
  let value, target, points: Double
  let unit, advice: String
  let mixed: Bool
}

extension Report {
  var groupScores: [String: Double] {
    Dictionary(grouping: metrics, by: \.group).compactMapValues { group in
      let scores = group.compactMap(\.score)
      return scores.isEmpty ? nil : scores.reduce(0, +) / Double(scores.count)
    }
  }

  var projectScore: Double? {
    let scores = groupScores
    guard !scores.isEmpty, errors.isEmpty else { return nil }
    return scores.keys.sorted().compactMap { scores[$0] }.reduce(0, +) / Double(scores.count)
  }

  var opportunities: [Opportunity] {
    let groups = Dictionary(grouping: metrics.filter { $0.target != nil }, by: \.group)
    return misses.compactMap { m -> Opportunity? in
      guard let target = m.target, let score = m.score, let group = groups[m.group] else { return nil }
      let gain = ((target == 0 ? 100.0 : 90.0) - score) / Double(group.count * groups.count)
      return Opportunity(key: m.key, value: m.value, target: target, points: max(0, gain),
                         unit: m.unit, advice: m.nextStep, mixed: m.mixed)
    }.sorted { $0.points == $1.points ? $0.key < $1.key : $0.points > $1.points }
  }

  var brief: [String] {
    if !errors.isEmpty { return ["Collection incomplete. No verdict."] + errors.map { "Failed: " + $0 } }
    if let probeComparison {
      var lines = [probeComparison.headline, probeComparison.detail, probeComparison.byOrder]
      if !probeComparison.checks.isEmpty { lines.append("Matched: " + probeComparison.checks.joined(separator: ", ")) }
      for item in opportunities.prefix(3) {
        lines.append("Still over budget: \(item.key) · \(number(item.value)) \(item.unit) vs \(number(item.target)). \(item.advice)")
      }
      return lines
    }
    if let launchComparison {
      return ["Launch: \(launchComparison.verdict.rawValue) · \(launchComparison.deltasMS.count) pairs · ±\(number(launchComparison.toleranceMS)) ms"]
    }
    let score = projectScore.map { "\(number($0))/100" } ?? "No budgets set"
    let targeted = metrics.filter { $0.target != nil }.count
    var lines = ["\(score) · \(misses.count) of \(targeted) over budget"]
    for item in opportunities.prefix(3) {
      let label = item.mixed ? "Mixed · " : ""
      lines.append("\(label)+\(number(item.points)) pts · \(item.key): \(number(item.value)) → \(number(item.target)) \(item.unit). \(item.advice)")
    }
    if let drift = acceptedChanges, !drift.isEmpty { lines += drift }
    return lines
  }

  func markdown() -> String {
    func safe(_ s: String) -> String {
      let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ")
      return flat.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "|", with: "&#124;")
        .replacingOccurrences(of: "[", with: "&#91;").replacingOccurrences(of: "`", with: "&#96;")
        .replacingOccurrences(of: "@", with: "&#64;")
    }
    var lines = ["# Uphill Swift · " + safe(app), "", safe(device) + " · " + safe(build), ""]
    lines += brief.map { "- " + safe($0) }
    if let pair = probeComparison {
      lines += ["", "| Pair | First | Base (ms) | Candidate (ms) | Change (ms) |", "|---:|---|---:|---:|---:|"]
      for i in pair.base.indices {
        lines.append("| \(i+1) | \(i.isMultiple(of: 2) ? "Base" : "Candidate") | \(number(pair.base[i])) | \(number(pair.candidate[i])) | \(number(pair.deltas[i])) |")
      }
    }
    lines += ["", "| Measurement | Value | Budget | Change | Samples |", "|---|---:|---:|---:|---:|"]
    for m in metrics {
      let status = m.mixed ? " (mixed)" : ""
      let delta = changes?[m.key].map(number) ?? "—"
      lines.append("| \(safe(m.key))\(status) | \(number(m.value)) \(safe(m.unit)) | \(m.target.map(number) ?? "—") | \(delta) | \(m.samples.count) |")
    }
    return (lines + [""] + notes.map { "- " + safe($0) }).joined(separator: "\n") + "\n"
  }
}

extension Metric {
  var nextStep: String {
    if !advice.isEmpty { return advice }
    switch group {
    case "Startup": return "Record a launch with App Launch in Instruments. Separate first draw from content readiness."
    case "Smoothness": return "Record this interaction in Animation Hitches. Display-link gaps alone don’t prove a visible hitch."
    case "Efficiency" where unit.lowercased().hasSuffix("b"):
      return "Compare Allocations generations across repeated visits, then check retained objects."
    case "Field": return "Compare the same device class, OS and usage window in MetricKit or Organizer."
    case "Network": return "Inspect URLSession task metrics for duplicate transfers and cache misses."
    case "Footprint": return "Inspect the largest bundle files and compare a thinned archive."
    case "Quality": return "Fix the failed check before optimizing its timing."
    default: return "Profile this interval with Time Profiler. Recheck the same interaction in alternating pairs."
    }
  }
}
