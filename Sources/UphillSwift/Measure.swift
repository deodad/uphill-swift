import Foundation
import UphillProbe

public struct Failure: Error, CustomStringConvertible {
  public let description: String
  public init(_ description: String) { self.description = description }
}

public typealias Metric = UphillProbe.Metric

extension Metric {
  var key: String { "\(group) / \(name)" }
  var median: Double {
    let sorted = samples.sorted()
    guard !sorted.isEmpty else { return .nan }
    let low = sorted[(sorted.count - 1) / 2], high = sorted[sorted.count / 2]
    if low == high { return low }
    return low / 2 + high / 2
  }
  var value: Double { unit == "failures" ? samples.max() ?? .nan : median }
  var missed: Bool { target.map { value > $0 } ?? false }
  var score: Double? {
    guard let target else { return nil }
    if target == 0 { return value == 0 ? 100 : 0 }
    if value <= 0 { return 100 }
    return 50 * erfc(log2(value / (2 * target)) * 1.281551565545 / sqrt(2))
  }
}

public struct Scenario {
  let name: String
  let environment: [String: String]
  let marker: String
  let decode: (Data) throws -> [Metric]

  public init(_ name: String, environment: [String: String], marker: String = "UPHILL_RESULT ",
              decode: @escaping (Data) throws -> [Metric] = { try JSONDecoder().decode([Metric].self, from: $0) }) {
    self.name = name
    self.environment = environment
    self.marker = marker
    self.decode = decode
  }
}

struct Report: Codable {
  let app: String
  let device: String
  let build: String
  let measuredAt: Date
  var metrics: [Metric] = []
  var launchComparison: LaunchComparison?
  var probeComparison: ProbeComparison?
  var acceptedChanges: [String]?
  var score: Double?
  var ranked: [Opportunity]?
  var changes: [String: Double]?
  var notes: [String] = []
  var errors: [String] = []

  init(app: String, device: String, build: String) {
    self.app = app
    self.device = device
    self.build = build
    measuredAt = Date()
  }

  mutating func append(_ values: [Metric], repeatRun: Bool = false) throws {
    var seen = Set<String>()
    for m in values {
      guard seen.insert(m.key).inserted, !m.samples.isEmpty, m.samples.allSatisfy(\.isFinite),
            m.target.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw Failure("Invalid or duplicate metric: \(m.key)") }
      if let index = metrics.firstIndex(where: { $0.key == m.key }) {
        let old = metrics[index]
        guard repeatRun, old.unit == m.unit, old.target == m.target else { throw Failure("Inconsistent metric: \(m.key)") }
        metrics[index] = Metric(m.group, m.name, old.samples + m.samples, m.unit, target: m.target, advice: m.advice)
      } else {
        metrics.append(m)
      }
    }
  }

  func compare(_ baseline: Report) throws -> [String: Double] {
    guard app == baseline.app, device == baseline.device, build == baseline.build, baseline.errors.isEmpty else {
      throw Failure("Use a successful baseline for the same app, device, OS and build configuration.")
    }
    var changes = [String: Double]()
    for m in metrics {
      if let old = baseline.metrics.first(where: { $0.key == m.key && $0.unit == m.unit && $0.target == m.target }),
         old.value.isFinite, old.samples.count == m.samples.count {
        changes[m.key] = m.value - old.value
      }
    }
    return changes
  }
}

extension Report {
  mutating func setBudgets(_ limits: [String: Double]) throws {
    let unknown = Set(limits.keys).subtracting(metrics.map(\.key))
    if !unknown.isEmpty { throw Failure("No samples for these budgets. Check the metric names and collection errors: \(unknown.sorted().joined(separator: ", "))") }
    metrics = try metrics.map { m in
      guard let limit = limits[m.key] else { return m }
      guard limit >= 0, limit.isFinite else { throw Failure("Invalid budget for \(m.key)") }
      return Metric(m.group, m.name, m.samples, m.unit, target: limit, advice: m.advice)
    }
  }
}

extension Report {
  mutating func validate(baseline: Report?, requireTargets: Bool, requireSystem: Bool) -> [String: Double] {
    if requireTargets {
      let budgeted = Set(metrics.filter { $0.target != nil }.map(\.key))
      if budgeted.isEmpty { errors.append("No targets to check. Supply --budgets with the metrics you want to enforce.") }
      if requireSystem {
        var missing = ["Efficiency / Resume · CPU time", "Efficiency / Resume · peak memory",
                       "Footprint / Simulator bundle"].filter { !budgeted.contains($0) }
        if budgeted.isDisjoint(with: ["Startup / Simulator first frame", "Startup / XCTest launch"]) {
          missing.append("Startup / launch")
        }
        if !missing.isEmpty {
          errors.append("Missing required measurements: \(missing.joined(separator: ", ")). Use --no-default-budgets with explicit limits to check a subset.")
        }
      }
    }
    guard let baseline else { return [:] }
    do {
      let changes = try compare(baseline)
      if changes.isEmpty {
        errors.append("No comparable samples. Match the metrics, units, budgets and run counts of the baseline.")
      } else {
        let unpaired = Set((metrics + baseline.metrics).map(\.key)).subtracting(changes.keys)
        if !unpaired.isEmpty {
          notes.append("Not compared: " + unpaired.sorted().joined(separator: ", "))
          if requireTargets, (metrics + baseline.metrics).contains(where: { $0.target != nil && unpaired.contains($0.key) }) {
            errors.append("Some budgeted metrics did not match the baseline. Compare the same samples or omit --baseline.")
          }
        }
      }
      return changes
    } catch {
      errors.append("Baseline: \(error)")
      return [:]
    }
  }
}
