import Foundation

extension Report {
  mutating func applyStarterBudgets() {
    let limits: [String: (unit: String, value: Double, advice: String)] = [
      "Startup / Simulator first frame": ("ms", 1000, "Use the App Launch instrument to find work before the first frame. Defer work the first screen doesn’t need."),
      "Startup / XCTest launch": ("ms", 1000, "Profile launch and any registered extended launch tasks in Instruments."),
      "Efficiency / Resume · CPU time": ("ms", 100, "Use Time Profiler to check for repeated decoding or layout when the app returns to the foreground."),
      "Efficiency / Resume · peak memory": ("kB", 150_000, "Compare retained images and caches in Allocations before and after resuming."),
      "Footprint / Simulator bundle": ("MB", 100, "Inspect the largest files below. Check a thinned archive before judging download size.")
    ]
    var applied: [String] = []
    metrics = metrics.map { metric in
      guard metric.target == nil, let limit = limits[metric.key], metric.unit == limit.unit else { return metric }
      applied.append(metric.key)
      return Metric(metric.group, metric.name, metric.samples, metric.unit, target: limit.value, advice: limit.advice)
    }
    if !applied.isEmpty {
      notes.append("Starter budgets are editable simulator guidelines, not platform limits. Applied to: " + applied.joined(separator: ", ") + ".")
    }
  }
}

extension Metric {
  var mixed: Bool {
    guard let target, let low = samples.min(), let high = samples.max() else { return false }
    return low <= target && high > target
  }
}
