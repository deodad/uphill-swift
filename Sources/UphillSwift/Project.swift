import Foundation

struct ProjectSettings: Codable {
  var project: String?
  var scheme: String?
  var ready: String?
  var scroll: String?
  var runs: Int?
  var budgets: [String: Double]?

  static func create(in root: URL) throws {
    let url = root.appendingPathComponent("uphill.json")
    guard !fm.fileExists(atPath: url.path) else { throw Failure("uphill.json already exists. Edit it instead.") }
    let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    let detected = try? Schemes.project(in: files)
    let settings = ProjectSettings(project: detected?.lastPathComponent,
                                   budgets: ["Footprint / Simulator bundle": 100])
    let data = try readableJSON(settings)
    try data.write(to: url, options: .withoutOverwriting)
    print("Created uphill.json. Set your scheme, ready and scroll identifiers and budgets. Run uphill-swift check for a one-sample smoke test.")
  }

  static func load(in root: URL) throws -> ProjectSettings? {
    let url = root.appendingPathComponent("uphill.json")
    guard fm.fileExists(atPath: url.path) else { return nil }
    do {
      let data = try Data(contentsOf: url)
      guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure("Expected an object.") }
      let unknown = Set(object.keys).subtracting(["project", "scheme", "ready", "scroll", "runs", "budgets"])
      guard unknown.isEmpty else { throw Failure("Unknown settings: " + unknown.sorted().joined(separator: ", ")) }
      let value = try JSONDecoder().decode(ProjectSettings.self, from: data)
      guard [value.project, value.scheme, value.ready, value.scroll].compactMap({ $0 }).allSatisfy({ !$0.isEmpty }),
            value.runs.map({ (1...30).contains($0) }) ?? true,
            (value.budgets ?? [:]).values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw Failure("Check names, runs (1–30) and nonnegative budgets.") }
      return value
    } catch { throw Failure("uphill.json: \(error)") }
  }
}

func readableJSON(_ value: some Encodable) throws -> Data {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
  return try encoder.encode(value) + Data([10])
}

struct Accepted: Codable {
  let app, build, device: String
  let values: [String: Double]

  init(_ report: Report) throws {
    guard report.errors.isEmpty else { throw Failure("Cannot accept an incomplete run.") }
    app = report.app
    build = report.build
    device = report.device
    var saved: [String: Double] = [:]
    for m in report.metrics {
      switch (m.key, m.unit) {
      case ("Footprint / Simulator bundle", "MB"), ("Footprint / Executable", "MB"):
        saved[m.key + " (bytes)"] = (m.value * 1_000_000).rounded()
      case ("Quality / NeverForceUnwrap", "findings"), ("Quality / NeverUseForceTry", "findings"):
        saved[m.key] = m.value
      default: break
      }
    }
    guard !saved.isEmpty else { throw Failure("No exact measurements. Use a simulator build to record sizes.") }
    values = saved
  }

  func differences(from old: Accepted) throws -> [String] {
    guard app == old.app, build == old.build, device == old.device else {
      throw Failure("The accepted values belong to a different app, build configuration or simulator.")
    }
    return Set(old.values.keys).union(values.keys).sorted().compactMap { key in
      guard old.values[key] != values[key] else { return nil }
      return "\(key): \(old.values[key].map(number) ?? "new") → \(values[key].map(number) ?? "missing")"
    }
  }
}
