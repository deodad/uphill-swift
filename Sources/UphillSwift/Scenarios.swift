import Foundation

extension Scenario {
  func measure(appID: String, simulator: Simulator, base: [String: String]) throws -> [Metric] {
    let child = base.merging(environment) { _, new in new }
    let env = Dictionary(uniqueKeysWithValues: child.map { ("SIMCTL_CHILD_" + $0.key, $0.value) })
    // Large reports can block the simulator console while the app writes its final record.
    // simctl resolves /var inside the simulator, including the host's default temporary directory.
    let folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/uphill-" + UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: folder) }
    let log = folder.appendingPathComponent("stdout")
    let launch = try simctl(["launch", "--stdout=" + log.path, "--terminate-running-process", simulator.udid, appID], environment: env)
    guard let pid = Int32(launch.split(separator: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""), pid > 0 else {
      throw Failure("Could not identify the process for \(name).")
    }
    let done = DispatchSemaphore(value: 0)
    let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
    source.setEventHandler { done.signal() }
    source.setRegistrationHandler { if kill(pid, 0) != 0 { done.signal() } }
    source.activate()
    defer { source.cancel() }
    if kill(pid, 0) == 0, done.wait(timeout: .now() + 300) == .timedOut {
      _ = try? simctl(["terminate", simulator.udid, appID])
      throw Failure("\(name) timed out. Finish the trace and exit in your benchmark build.")
    }
    guard fm.fileExists(atPath: log.path) else { throw Failure("No simulator output for \(name). Check simulator log access.") }
    let data = try Data(contentsOf: log)
    return try parse(String(decoding: data, as: UTF8.self))
  }

  func parse(_ text: String) throws -> [Metric] {
    let records = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix(marker) }
    guard records.count == 1, let line = records.first else {
      throw Failure("\(name) expected one \(marker)record, got \(records.count). Check the benchmark build flags.")
    }
    let metrics = try decode(Data(line.dropFirst(marker.count).utf8))
    guard !metrics.isEmpty else { throw Failure("No measurements in \(name).") }
    return metrics
  }
}
