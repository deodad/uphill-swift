import Foundation

extension Scenario {
  func measure(appID: String, simulator: Simulator, base: [String: String]) throws -> [Metric] {
    let child = base.merging(environment) { _, new in new }
    let env = Dictionary(uniqueKeysWithValues: child.map { ("SIMCTL_CHILD_" + $0.key, $0.value) })
    let result = try simctl(["launch", "--console-pty", "--terminate-running-process", simulator.udid, appID], environment: env)
    guard let line = result.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(marker) }) else {
      throw Failure("\(name) exited without a \(marker)record. Check the benchmark build flags.")
    }
    let metrics = try decode(Data(line.dropFirst(marker.count).utf8))
    guard !metrics.isEmpty else { throw Failure("No measurements in \(name).") }
    return metrics
  }
}
