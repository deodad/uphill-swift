import Foundation

struct ProbeRecording: Codable {
  struct Pair: Codable {
    let first: String
    let base, candidate: [Metric]
  }

  let app, device, build: String
  let pairs: [Pair]
  var warmup: Pair?

  static func collect(count: Int, app: String, device: String, build: String,
                      measure: (Bool) throws -> [Metric]) throws -> ProbeRecording {
    var pairs: [Pair] = []
    for index in 0..<count {
      let first = index.isMultiple(of: 2)
      let a = try measure(first)
      let b = try measure(!first)
      pairs.append(Pair(first: first ? "base" : "candidate", base: first ? a : b, candidate: first ? b : a))
    }
    return ProbeRecording(app: app, device: device, build: build, pairs: pairs)
  }

  static func validateIdentity(_ metric: Metric) throws {
    if metric.unit.lowercased() == "id", metric.samples.contains(where: { abs($0) >= 9_007_199_254_740_992 || $0.rounded() != $0 }) {
      throw Failure("\(metric.key): use a byte fingerprint for IDs outside the exact integer range.")
    }
  }

  func validateWarmup(_ pair: Pair, metric: String, checks: [String]) throws {
    guard pair.first == "candidate", let reference = pairs.first?.base else { throw Failure("Invalid warm-up order.") }
    for rows in [pair.base, pair.candidate] {
      var run = Report(app: app, device: device, build: build)
      try run.append(rows)
      let failures = rows.filter { $0.unit == "failures" }
      guard failures.allSatisfy({ $0.samples.allSatisfy { $0 == 0 } }),
            Set(failures.map(\.key)) == Set(reference.filter { $0.unit == "failures" }.map(\.key)),
            let clock = rows.first(where: { $0.key == metric }), clock.unit == "ms",
            clock.samples.count == 1, clock.samples[0] > 0,
            clock.target == reference.first(where: { $0.key == metric })?.target else {
        throw Failure("Warm-up failed or its measurements differ from the study.")
      }
      for key in checks {
        guard let m = rows.first(where: { $0.key == key }),
              let other = pair.base.first(where: { $0.key == key }),
              m.samples == other.samples, m.unit == other.unit else { throw Failure("Warm-up: \(key) differs or is missing.") }
        try Self.validateIdentity(m)
      }
    }
  }

  func analyze(metric: String, match: Set<String>, tolerance: Double) throws -> Report {
    guard !app.isEmpty, !device.isEmpty, !build.isEmpty, (6...30).contains(pairs.count),
          tolerance.isFinite, tolerance >= 0, !match.contains(metric) else {
      throw Failure("Use 6–30 alternating pairs, labeled with app, device and build. Match only independent correctness checks.")
    }
    var base: [Double] = [], candidate: [Double] = []
    var linked: [String: [Metric]] = [:]
    var target: Double?
    var qualityKeys: Set<String>?
    let checksToMatch = match.sorted()
    if let warmup {
      try validateWarmup(warmup, metric: metric, checks: checksToMatch)
    }
    for (i, pair) in pairs.enumerated() {
      let label = "Pair \(i + 1)"
      guard pair.first == (i.isMultiple(of: 2) ? "base" : "candidate") else {
        throw Failure("\(label): expected alternating order (base first, candidate first, …).")
      }
      var checks: [String: Metric] = [:]
      for (side, rows) in [("base", pair.base), ("candidate", pair.candidate)] {
        var run = Report(app: app, device: device, build: build)
        try run.append(rows)
        let failures = rows.filter { $0.unit == "failures" }
        let keys = Set(failures.map(\.key))
        if let qualityKeys, qualityKeys != keys { throw Failure("\(label): different failure checks on \(side).") }
        qualityKeys = keys
        if let bad = failures.first(where: { $0.samples.contains(where: { $0 != 0 }) }) {
          throw Failure("\(label): \(side) failed \(bad.key). Fix correctness before comparing speed.")
        }
        for key in checksToMatch {
          guard let current = rows.first(where: { $0.key == key }) else { throw Failure("\(label): missing \(key) on \(side).") }
          try Self.validateIdentity(current)
          if let ref = checks[key], ref.unit != current.unit || ref.samples != current.samples {
            throw Failure("\(label): \(key) differs. The builds did not do the same work.")
          }
          checks[key] = current
        }
        guard let row = rows.first(where: { $0.key == metric }), row.unit == "ms",
              row.samples.count == 1, row.samples[0] > 0 else {
          throw Failure("\(label): expected one positive ms reading for \(metric) on \(side). Available: " +
                        rows.filter { $0.unit == "ms" }.map(\.key).sorted().joined(separator: ", "))
        }
        if i == 0 && side == "base" { target = row.target }
        guard target == row.target else { throw Failure("\(label): the primary budget changed between runs.") }
        if side == "base" { base.append(row.samples[0]) } else { candidate.append(row.samples[0]) }
        for item in rows where !match.contains(item.key) { linked[item.key, default: []].append(item) }
      }
    }
    let analysis = ProbeComparison(key: metric, base: base, candidate: candidate, toleranceMS: tolerance, checks: checksToMatch)
    var report = Report(app: app, device: device, build: build)
    report.probeComparison = analysis
    var missing: [String] = []
    var changes: [String: Double] = [:]
    for name in linked.keys.sorted() {
      guard let rows = linked[name], let first = rows.first, rows.count == 2 * pairs.count,
            rows.allSatisfy({ $0.samples.count == 1 && $0.unit == first.unit && $0.target == first.target }) else {
        missing.append(name)
        continue
      }
      let old = rows.indices.filter { $0.isMultiple(of: 2) }.map { rows[$0].value }
      let new = rows.indices.filter { !$0.isMultiple(of: 2) }.map { rows[$0].value }
      let item = Metric(first.group, first.name, new, first.unit, target: first.target, advice: first.advice)
      try report.append([item])
      let delta = item.value - Metric(first.group, first.name, old, first.unit).value
      guard delta.isFinite else { throw Failure("Invalid difference for \(name).") }
      changes[name] = delta
    }
    report.changes = changes
    if !missing.isEmpty { report.notes.append("Not compared: " + missing.joined(separator: ", ")) }
    report.notes.append("Only the selected interaction decides the verdict. The table shows candidate values and changes in per-build summaries, not paired deltas. Inspect other metrics before accepting a change.")
    report.notes.append("A direction requires a two-sided sign test at 0.05 beyond the tolerance and matching medians in both orders. Repeated runs on one device can be correlated. Within tolerance requires every pair inside the band.")
    return report
  }
}

struct ProbeComparison: Codable {
  let key: String
  let base, candidate: [Double]
  let toleranceMS: Double
  let checks: [String]
  let verdict: LaunchComparison.Verdict
  let deltas: [Double]
  let faster, slower: Int

  init(key: String, base: [Double], candidate: [Double], toleranceMS: Double, checks: [String]) {
    self.key = key
    self.base = base
    self.candidate = candidate
    self.toleranceMS = toleranceMS
    self.checks = checks
    let differences = zip(candidate, base).map(-)
    deltas = differences
    let wins = differences.filter { $0 < -toleranceMS }.count
    let losses = differences.filter { $0 > toleranceMS }.count
    faster = wins
    slower = losses
    let medians = [true, false].map { even in
      Metric("", "", differences.indices.filter { $0.isMultiple(of: 2) == even }.map { differences[$0] }, "ms").median
    }
    let threshold = Self.requiredWins(differences.count)
    if wins + losses == 0 { verdict = .withinTolerance }
    else if wins >= threshold && medians.allSatisfy({ $0 < -toleranceMS }) { verdict = .faster }
    else if losses >= threshold && medians.allSatisfy({ $0 > toleranceMS }) { verdict = .slower }
    else { verdict = .inconclusive }
  }

  static func requiredWins(_ n: Int) -> Int {
    var term = 1.0, sum = 1.0
    for misses in 0...n {
      if 2 * sum / exp2(Double(n)) > 0.05 { return n - misses + 1 }
      term *= Double(n - misses) / Double(misses + 1)
      sum += term
    }
    return n + 1
  }

  var byOrder: String {
    let summaries = [0, 1].map { offset in
      let values = stride(from: offset, to: deltas.count, by: 2).map { deltas[$0] }
      return "\(offset == 0 ? "base" : "candidate") first \(number(Metric("", "", values, "ms").median)) ms"
    }
    return "Paired change by order: " + summaries.joined(separator: ", ") + ". Direction needs \(Self.requiredWins(deltas.count))/\(deltas.count) and agreement in both orders."
  }

  var medianDelta: Double { Metric("", "", deltas, "ms").median }
  var headline: String {
    let a = Metric("", "", base, "ms").median, b = Metric("", "", candidate, "ms").median
    return "\(key): \(verdict.rawValue) · \(number(a)) → \(number(b)) ms"
  }
  var detail: String {
    "Median paired change \(number(medianDelta)) ms · \(faster) faster, \(slower) slower, \(base.count - faster - slower) within ±\(number(toleranceMS)) ms"
  }
}

extension Uphill {
  static func interaction(_ options: Options, app: App) throws -> Report {
    guard let metric = options.metric else { throw Failure("Select a --metric 'Group / Name' in ms.") }
    let recording: ProbeRecording
    if let file = options.pairs {
      recording = try JSONDecoder().decode(ProbeRecording.self, from: Data(contentsOf: file))
    } else {
      guard let base = options.compareProbe, let candidate = options.app else { throw Failure("Provide two benchmark apps.") }
      let id = try simulatorProduct(base).id
      guard try simulatorProduct(candidate).id == id else { throw Failure("Compare two simulator builds with the same bundle ID.") }
      let (sim, label) = try Simulator.select(options.device)
      let lock = try SimulatorLock(sim)
      defer { withExtendedLifetime(lock) {} }
      recording = try collectProbes(base, candidate, appID: id, simulator: sim, label: label, build: probeBuild(),
                                    runs: options.runs, environment: app.environment, compact: options.compact)
      try readableJSON(recording).write(to: options.output.appendingPathComponent("pairs.json"), options: .atomic)
    }
    var report = try recording.analyze(metric: metric, match: options.match, tolerance: options.toleranceMS ?? 0)
    if options.pairs != nil {
      report.notes.append("Replayed a recording. Device, build and order labels come from the recording, not a new run.")
    } else {
      report.notes.append("Both simulator builds share app data. There is one fresh process per observation and no unmeasured warmup.")
    }
    return report
  }
}

func probeBuild() throws -> String {
  let version = try execute("xcodebuild", ["-version"]).split(separator: "\n").joined(separator: " ")
  return "Paired probes · \(architecture) · \(version)"
}

func collectProbes(_ base: URL, _ candidate: URL, appID: String, simulator: Simulator, label: String,
                   build: String, runs: Int, environment: [String: String], compact: Bool, warmup: Bool = false) throws -> ProbeRecording {
  let scenario = Scenario("probe", environment: ["UPHILL_TRACE": "1"])
  func launch(_ isBase: Bool) throws -> [Metric] {
    _ = try simctl(["install", simulator.udid, (isBase ? base : candidate).path])
    return try scenario.measure(appID: appID, simulator: simulator, base: environment)
  }
  var first: ProbeRecording.Pair?
  if warmup {
    let b = try launch(false)
    first = try .init(first: "candidate", base: launch(true), candidate: b)
  }
  var launches = 0
  var recording = try ProbeRecording.collect(count: runs, app: appID, device: label, build: build) { isBase in
    if !compact { print("Pair \(launches / 2 + 1)/\(runs) · \(isBase ? "base" : "candidate")") }
    launches += 1
    return try launch(isBase)
  }
  recording.warmup = first
  return recording
}
