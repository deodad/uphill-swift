import Foundation

extension Report {
  mutating func packageQuality(at root: URL) throws {
    struct Package: Decodable {
      struct Target: Decodable {
        let path, type: String
        let sources: [String]?
      }
      let targets: [Target]
    }
    let locked = fm.fileExists(atPath: root.appendingPathComponent("Package.resolved").path) ? ["--only-use-versions-from-resolved-file"] : []
    let flags = ["--package-path", root.path] + locked
    let json = try execute("swift", ["package"] + flags + ["describe", "--type", "json"])
    let package = try JSONDecoder().decode(Package.self, from: Data(json.utf8))
    let files = package.targets.filter { ["library", "regular", "macro", "executable"].contains($0.type) }.flatMap { target in
      (target.sources ?? []).filter { $0.hasSuffix(".swift") }.map {
        root.appendingPathComponent(target.path).appendingPathComponent($0).resolvingSymlinksInPath().path
      }
    }
    guard !files.isEmpty else { throw Failure("No production sources in Package.swift.") }
    let rules = ["NeverForceUnwrap", "NeverUseForceTry"]
    let config = #"{"rules":{"NeverForceUnwrap":true,"NeverUseForceTry":true}}"#
    var findings = [String: [String]]()
    for start in stride(from: 0, to: files.count, by: 80) {
      let batch = Array(files[start..<min(files.count, start + 80)])
      let diagnostics = try execute("swift", ["format", "lint", "--no-color-diagnostics", "--configuration", config] + batch,
                                    includeDiagnostics: true)
      for line in diagnostics.split(whereSeparator: \.isNewline) {
        if line.contains(": error:") { throw Failure(String(line)) }
        for rule in rules where line.contains("[\(rule)]") {
          let location = line.components(separatedBy: ": warning:").first ?? ""
          findings[rule, default: []].append(location.replacingOccurrences(of: root.path + "/", with: ""))
        }
      }
    }
    for rule in rules {
      let locations = findings[rule] ?? []
      try append([Metric("Quality", rule, Double(locations.count), "findings", target: 0,
                              advice: locations.prefix(5).joined(separator: ", "))])
    }

    let command = ["test"] + flags
    let location = try execute("swift", command + ["--show-codecov-path"]).trimmingCharacters(in: .whitespacesAndNewlines)
    let url = URL(fileURLWithPath: location)
    let before = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    _ = try execute("swift", command + ["--enable-code-coverage"], timeout: 1800)
    guard let after = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, before != after else {
      throw Failure("SwiftPM wrote no new coverage data.")
    }
    struct Coverage: Decodable {
      struct Section: Decodable {
        struct File: Decodable {
          struct Counter: Decodable { let count, covered: Int }
          let filename: String
          let summary: [String: Counter]
        }
        let files: [File]
      }
      let data: [Section]
    }
    let sources = Set(files)
    let entries = try JSONDecoder().decode(Coverage.self, from: Data(contentsOf: url)).data.flatMap(\.files)
      .filter { sources.contains(URL(fileURLWithPath: $0.filename).resolvingSymlinksInPath().path) }
    for key in ["lines", "functions"] {
      let rows = entries.compactMap { $0.summary[key] }
      let count = rows.reduce(0) { $0 + $1.count }
      guard count > 0 else { throw Failure("No linked SwiftPM production \(key) in coverage.") }
      let covered = rows.reduce(0) { $0 + $1.covered }
      try append([Metric("Quality", "Uncovered \(key) · host", 100 * Double(count - covered) / Double(count), "%", target: 20)])
    }
  }
}
