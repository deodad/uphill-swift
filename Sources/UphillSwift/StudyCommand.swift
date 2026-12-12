import Foundation

struct StudyCommand {
  static let commands = ["start", "trial", "confirm", "history"]
  let command: String
  let study: Study
  var product: URL?
  var selected: Int?
  var metric, action: String?
  var warmup = true
  var checks: [String] = []
  var runs = 12
  var tolerance, effect: Double?
  var device, holdout: String?

  init(_ arguments: [String], root: URL) throws {
    guard let first = arguments.first, Self.commands.contains(first) else { throw Failure("Unknown study command.") }
    command = first
    var args = arguments.dropFirst().makeIterator()
    func value(_ flag: String) throws -> String {
      guard let v = args.next(), !v.hasPrefix("--"), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Failure("Missing value for \(flag).")
      }
      return v
    }
    func url(_ flag: String) throws -> URL { URL(fileURLWithPath: try value(flag), relativeTo: cwd).standardizedFileURL }
    if first == "trial" || first == "start" { product = try url(first) }
    if first == "confirm" {
      guard let n = Int(try value("confirm")), n > 0 else { throw Failure("Use confirm with a positive trial number.") }
      selected = n
    }
    var path = root.appendingPathComponent(".uphill/study")
    var seen = Set<String>()
    while let flag = args.next() {
      guard flag == "--match" || seen.insert(flag).inserted else { throw Failure("Duplicate option \(flag).") }
      if flag == "--study" { path = try url(flag); continue }
      guard first == "start" else { throw Failure("Only --study is allowed after \(first). The plan is fixed.") }
      switch flag {
      case "--device": device = try value(flag)
      case "--metric": metric = try value(flag)
      case "--action": action = try value(flag)
      case "--include-first": warmup = false
      case "--match": checks.append(try value(flag))
      case "--calibrate-ms":
        guard let n = Double(try value(flag)), n.isFinite, n > 0 else { throw Failure("Use a positive expected saving.") }
        effect = n
      case "--runs":
        guard let n = Int(try value(flag)), (6...30).contains(n) else { throw Failure("Use 6–30 pairs.") }
        runs = n
      case "--tolerance-ms":
        guard let n = Double(try value(flag)), n.isFinite && n >= 0 else { throw Failure("Use a nonnegative tolerance.") }
        tolerance = n
      case "--holdout": holdout = try value(flag)
      default: throw Failure("Unknown study option: \(flag).")
      }
    }
    if first == "start" {
      if let effect, seen.contains("--runs") || effect <= (tolerance ?? 0) {
        throw Failure("Use --runs or --calibrate-ms, not both. Expected savings must exceed the tolerance.")
      }
      if metric == nil { metric = action }
      if action == metric { action = nil }
      if let action, checks.contains(action) { throw Failure("Choose an independent check for the action.") }
      guard let metric, tolerance != nil, !checks.isEmpty, !checks.contains(metric),
            Set(checks).count == checks.count else {
        throw Failure("Choose --action, at least one independent --match and --tolerance-ms before starting.")
      }
    }
    study = Study(root: path)
  }

  func executeCommand() throws -> Int32 {
    if command == "history" {
      for line in try study.history() { print(line) }
      return 0
    }
    if command == "start", let product, let metric, let tolerance {
      let app = try simulatorProduct(product).id
      let (sim, label) = try Simulator.select(device)
      let build = try probeBuild()
      try study.start(product) { hash in
        var plan = StudyPlan(app: app, baseSHA256: hash, simulator: sim.udid, device: label, build: build,
                  metric: metric, match: checks.sorted(), runs: runs, toleranceMS: tolerance, holdout: holdout, action: action, warmup: warmup)
        if let effect {
          let lock = try SimulatorLock(sim)
          defer { withExtendedLifetime(lock) {} }
          let recording = try collectProbes(study.base, study.base, appID: app, simulator: sim, label: label,
                                            build: build, runs: 12, environment: ["UPHILL_CASE": ""], compact: true, warmup: warmup)
          let report = try plan.evaluate(recording, confirming: false)
          let gates = try StudyGates(plan: plan, recording: recording)
          guard let comparison = gates.action ?? report.probeComparison,
                try Study.fingerprint(study.base) == hash else { throw Failure("Invalid reference calibration.") }
          let calibration = try Calibration(baseline: comparison, effectMS: effect)
          try readableJSON(recording).write(to: study.root.appendingPathComponent("calibration.json"), options: .atomic)
          plan.calibration = calibration
          plan.runs = calibration.runs
          print(calibration.summary)
        }
        return plan
      }
      print("Study saved at \(study.root.path). Run trial with a candidate .app.")
      return 0
    }
    let (plan, _) = try study.load()
    let (sim, label) = try Simulator.select(plan.simulator)
    guard label == plan.device, try probeBuild() == plan.build else {
      throw Failure("Use the original simulator, runtime and Xcode version.")
    }
    let lock = try SimulatorLock(sim)
    defer { withExtendedLifetime(lock) {} }
    return try study.run(candidate: product, selection: selected) { plan, base, candidate, holdout in
      let environment = ["UPHILL_CASE": holdout ?? ""]
      return try collectProbes(base, candidate, appID: plan.app, simulator: sim, label: plan.device, build: plan.build,
                               runs: plan.runs, environment: environment, compact: true, warmup: plan.warmup ?? false)
    }
  }
}
