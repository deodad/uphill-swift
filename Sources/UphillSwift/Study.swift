import CryptoKit
import Foundation

struct StudyPlan: Codable {
  let app, baseSHA256, simulator, device, build, metric: String
  let match: [String]
  let runs: Int
  let toleranceMS: Double
  let holdout: String?

  func evaluate(_ recording: ProbeRecording, confirming: Bool) throws -> Report {
    guard recording.app == app, recording.device == device, recording.build == build,
          recording.pairs.count == runs else { throw Failure("The measurements don't match the study plan.") }
    if confirming, let holdout {
      for pair in recording.pairs {
        for rows in [pair.base, pair.candidate] {
          guard rows.contains(where: { $0.key == "Quality / Case: \(holdout)" && $0.samples == [1] && $0.unit == "count" }) else {
            throw Failure("The benchmark didn't acknowledge the holdout. Call trace.recordCase(\"\(holdout)\") after running it.")
          }
        }
      }
    }
    return try recording.analyze(metric: metric, match: Set(match), tolerance: toleranceMS)
  }
}

struct Study {
  struct Entry: Codable {
    let trial: Int
    let candidateSHA256: String
    let planSHA256: String
    let started: Date
  }

  struct Result: Codable {
    let decision: String
    let comparison: ProbeComparison?
    let error: String?

    var summary: String {
      if let error { return "invalid — \(error)" }
      guard let comparison else { return "incomplete" }
      return "\(decision) · \(comparison.headline) · median paired change \(number(comparison.medianDelta)) ms"
    }
  }

  let root: URL
  var base: URL { root.appendingPathComponent("Base.app") }
  var confirmation: URL { root.appendingPathComponent("confirmation") }
  func trial(_ id: Int) -> URL { root.appendingPathComponent("trial-\(id)") }

  static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  static func fingerprint(_ bundle: URL) throws -> String {
    var hash = SHA256()
    func visit(_ dir: URL) throws {
      for name in try fm.contentsOfDirectory(atPath: dir.path).sorted() {
        let file = dir.appendingPathComponent(name)
        let attrs = try fm.attributesOfItem(atPath: file.path)
        let path = String(file.path.dropFirst(bundle.path.count))
        hash.update(data: Data("\(path.utf8.count):\(path)".utf8))
        switch attrs[.type] as? FileAttributeType {
        case .typeDirectory:
          hash.update(data: Data("d".utf8))
          try visit(file)
        case .typeRegular:
          let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
          hash.update(data: Data("f\(bytes.count):".utf8))
          hash.update(data: bytes)
        default: throw Failure("Study snapshots require regular files and directories. Check \(path).")
        }
      }
    }
    try visit(bundle)
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  func snapshot(_ source: URL, at destination: URL) throws -> String {
    let path = source.resolvingSymlinksInPath().path
    guard !destination.resolvingSymlinksInPath().path.hasPrefix(path + "/"),
          try fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType == .typeDirectory else {
      throw Failure("Keep the study outside the .app and supply a real app directory.")
    }
    try fm.copyItem(at: source, to: destination)
    return try Self.fingerprint(destination)
  }

  func start(_ source: URL, plan: (String) -> StudyPlan) throws {
    try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard mkdir(root.path, 0o700) == 0 else {
      throw Failure("Can't create \(root.path). Use a new --study directory, never overwrite an existing study.")
    }
    do {
      let data = try readableJSON(plan(snapshot(source, at: base)))
      try data.write(to: root.appendingPathComponent("plan.json"), options: .atomic)
      try Data(Self.digest(data).utf8).write(to: root.appendingPathComponent("plan.sha256"), options: .atomic)
    } catch {
      try? fm.removeItem(at: root)
      throw error
    }
  }

  func load() throws -> (StudyPlan, String) {
    let file = root.appendingPathComponent("plan.json")
    guard fm.fileExists(atPath: file.path) else { throw Failure("No study at \(root.path). Run start first.") }
    let data = try Data(contentsOf: file)
    let digest = Self.digest(data)
    guard try Data(contentsOf: root.appendingPathComponent("plan.sha256")) == Data(digest.utf8) else {
      throw Failure("The study plan changed. Restore the original or start a separate study.")
    }
    return (try JSONDecoder().decode(StudyPlan.self, from: data), digest)
  }

  func trials() throws -> [Int] {
    try fm.contentsOfDirectory(atPath: root.path).compactMap {
      $0.hasPrefix("trial-") ? Int($0.dropFirst(6)) : nil
    }.sorted()
  }

  func entry(_ dir: URL) throws -> Entry {
    try JSONDecoder().decode(Entry.self, from: Data(contentsOf: dir.appendingPathComponent("entry.json")))
  }

  func result(_ dir: URL) throws -> Result? {
    let file = dir.appendingPathComponent("result.json")
    guard fm.fileExists(atPath: file.path) else { return nil }
    return try JSONDecoder().decode(Result.self, from: Data(contentsOf: file))
  }

  func history() throws -> [String] {
    let (plan, digest) = try load()
    var lines = ["\(plan.app) · \(plan.metric) · \(plan.runs) pairs · ±\(number(plan.toleranceMS)) ms · \(plan.device)",
                 "Match: \(plan.match.joined(separator: ", ")) · Holdout: \(plan.holdout ?? "fresh samples only")"]
    let ids = try trials()
    let closed = fm.fileExists(atPath: confirmation.path)
    for dir in ids.map(trial) + (closed ? [confirmation] : []) {
      let label = dir.lastPathComponent
      guard fm.fileExists(atPath: dir.appendingPathComponent("entry.json").path) else {
        lines.append("\(label): incomplete")
        continue
      }
      let item = try entry(dir)
      guard item.planSHA256 == digest else { throw Failure("Study plan differs from \(label).") }
      let summary = try result(dir)?.summary ?? "incomplete"
      lines.append("\(label) #\(item.trial) \(item.candidateSHA256.prefix(12)): \(summary)")
    }
    lines.append(closed ? "Closed. Confirmation used." : "Open. One confirmation available.")
    return lines
  }

  func run(candidate: URL?, selection: Int?, measure: (StudyPlan, URL, URL, String?) throws -> ProbeRecording) throws -> Int32 {
    let (plan, digest) = try load()
    let fd = open(root.appendingPathComponent(".lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Failure("Can't open the study lock.") }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure("Another process is running this study.") }
    guard !fm.fileExists(atPath: confirmation.path) else {
      throw Failure("This study is closed. Read history. Confirmation can't be repeated.")
    }
    guard try Self.fingerprint(base) == plan.baseSHA256 else { throw Failure("The reference app changed.") }
    let confirming = selection != nil
    let id: Int, dir: URL, build: URL, fingerprint: String
    if let selection {
      id = selection
      let source = trial(id)
      guard fm.fileExists(atPath: source.path), let previous = try result(source),
            previous.decision == "provisional", previous.comparison?.verdict == .faster else {
        throw Failure("Select a faster trial from history.")
      }
      let chosen = try entry(source)
      build = source.appendingPathComponent("Candidate.app")
      fingerprint = try Self.fingerprint(build)
      guard chosen.planSHA256 == digest, chosen.trial == id, chosen.candidateSHA256 == fingerprint else {
        throw Failure("The selected build or plan changed.")
      }
      dir = confirmation
      guard mkdir(dir.path, 0o700) == 0 else { throw Failure("Can't reserve confirmation.") }
    } else {
      guard let candidate, try simulatorProduct(candidate).id == plan.app else {
        throw Failure("Use a simulator app with the reference bundle identifier.")
      }
      id = (try trials().last ?? 0) + 1
      dir = trial(id)
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      build = dir.appendingPathComponent("Candidate.app")
      fingerprint = try snapshot(candidate, at: build)
    }
    let item = Entry(trial: id, candidateSHA256: fingerprint, planSHA256: digest, started: Date())
    try readableJSON(item).write(to: dir.appendingPathComponent("entry.json"), options: .atomic)
    let phase = confirming ? "Confirmation of trial \(id)" : "Trial \(id)"
    print("\(phase) · \(dir.path)")
    let file = dir.appendingPathComponent("result.json")
    do {
      let recording = try measure(plan, base, build, confirming ? plan.holdout : nil)
      try readableJSON(recording).write(to: dir.appendingPathComponent("pairs.json"), options: .atomic)
      guard try load().1 == digest, try Self.fingerprint(base) == plan.baseSHA256,
            try Self.fingerprint(build) == fingerprint else { throw Failure("The plan or a build changed during measurement.") }
      var report = try plan.evaluate(recording, confirming: confirming)
      guard let comparison = report.probeComparison else { throw Failure("Missing comparison.") }
      let won = comparison.verdict == .faster
      let decision = confirming ? (won ? "accepted" : "not accepted") : (won ? "provisional" : "not selected")
      report.notes.insert("\(phase): \(decision). See result.json for the study decision.", at: 0)
      try report.write(to: dir, changes: report.changes ?? [:], compact: true)
      try readableJSON(Result(decision: decision, comparison: comparison, error: nil)).write(to: file, options: .atomic)
      print("\(phase): \(decision).")
      if !confirming && !won { try? fm.removeItem(at: build) }
      return won ? 0 : (comparison.verdict == .slower ? 2 : 3)
    } catch {
      try readableJSON(Result(decision: "invalid", comparison: nil, error: String(describing: error)))
        .write(to: file, options: .atomic)
      if !confirming { try? fm.removeItem(at: build) }
      throw error
    }
  }
}
