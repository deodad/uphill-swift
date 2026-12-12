import Foundation

struct LaunchComparison: Codable {
  enum Verdict: String, Codable {
    case slower, faster, withinTolerance = "within tolerance", inconclusive

    var exitCode: Int32 {
      switch self {
      case .slower: 2
      case .inconclusive: 3
      case .withinTolerance, .faster: 0
      }
    }
  }

  let toleranceMS: Double
  let deltasMS: [Double]
  let verdict: Verdict

  init(base: [Double], candidate: [Double], toleranceMS: Double) throws {
    guard (3...30).contains(base.count), base.count == candidate.count,
          (base + candidate).allSatisfy({ $0.isFinite && $0 > 0 }),
          toleranceMS.isFinite, toleranceMS >= 0 else {
      throw Failure("Expected 3–30 complete pairs of positive launch times and a nonnegative tolerance.")
    }
    self.toleranceMS = toleranceMS
    deltasMS = zip(candidate, base).map(-)
    if deltasMS.allSatisfy({ $0 > toleranceMS }) { verdict = .slower }
    else if deltasMS.allSatisfy({ $0 < -toleranceMS }) { verdict = .faster }
    else if deltasMS.allSatisfy({ abs($0) <= toleranceMS }) { verdict = .withinTolerance }
    else { verdict = .inconclusive }
  }
}

extension Report {
  mutating func pairedLaunches(count: Int, toleranceMS: Double, measure: (Bool) throws -> Double) throws {
    var base: [Double] = [], candidate: [Double] = []
    for index in 0..<count {
      let first = index.isMultiple(of: 2)
      for isBase in [first, !first] {
        let sample = try measure(isBase)
        if isBase { base.append(sample) } else { candidate.append(sample) }
      }
    }
    let comparison = try LaunchComparison(base: base, candidate: candidate, toleranceMS: toleranceMS)
    try append([
      Metric("Startup", "Base first frame", base, "ms"),
      Metric("Startup", "Candidate first frame", candidate, "ms"),
      Metric("Startup", "Paired difference", comparison.deltasMS, "ms")
    ])
    launchComparison = comparison
    notes.append("Each pair alternates which build starts first. The difference is candidate minus base. Each install discards one warm-up launch. App data is shared, not reset.")
    notes.append("All pairs must agree on slower, faster or within tolerance. Any disagreement is inconclusive. This rule is not a statistical significance test.")
  }
}

extension Uphill {
  static func compareLaunches(_ base: URL, _ candidate: URL, _ options: Options, app: App) throws -> Report {
    let identity = try simulatorProduct(base)
    guard try simulatorProduct(candidate).id == identity.id else {
      throw Failure("Compare two simulator builds of the same bundle ID.")
    }
    let (simulator, label) = try Simulator.select(options.device)
    let lock = try SimulatorLock(simulator)
    defer { withExtendedLifetime(lock) {} }
    let xcode = try execute("xcodebuild", ["-version"]).split(separator: "\n").joined(separator: " ")
    var report = Report(app: identity.id, device: label, build: "Paired launches · " + architecture + " · " + xcode)
    if !options.compact { print("Comparing \(options.runs) launch pairs on \(label)…") }
    do {
      try report.pairedLaunches(count: options.runs, toleranceMS: options.toleranceMS ?? 50) { isBase in
        let url = isBase ? base : candidate
        _ = try simctl(["install", simulator.udid, url.path])
        let samples = try simulatorFrames(simulator, bundle: identity.id, environment: app.environment, runs: 1)
        guard samples.count == 1, let sample = samples.first else {
          throw Failure("No matching simulator first-frame event for \(isBase ? "base" : "candidate"). No verdict.")
        }
        if !options.compact { print("  \(isBase ? "Base" : "Candidate"): \(sample.formatted()) ms") }
        return sample
      }
    } catch { report.errors.append("Launch comparison: \(error)") }
    return report
  }
}
