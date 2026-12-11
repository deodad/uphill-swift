import Foundation

func importField(_ path: URL) throws -> Report {
  typealias Object = [String: Any]
  guard let payload = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? Object else {
    throw Failure("Expected one exported MXMetricPayload JSON object.")
  }
  let metadata = payload["metaData"] as? Object ?? [:]
  var report = Report(app: "MetricKit " + (payload["latestApplicationVersion"] as? String ?? path.lastPathComponent),
                      device: metadata["deviceType"] as? String ?? "Field", build: metadata["osVersion"] as? String ?? "Export")
  report.notes.append("One MetricKit reporting period. Cumulative values depend on usage. CPU and GPU time are not battery drain.")
  report.notes.append("Histogram percentiles are bucket upper bounds. Absent signals are not zero.")
  let groups = ["cpuMetrics", "gpuMetrics", "applicationTimeMetrics", "memoryMetrics", "diskIOMetrics",
                "networkTransferMetrics", "animationMetrics", "applicationExitMetrics", "applicationLaunchMetrics",
                "applicationResponsivenessMetrics"]
  func quantity(_ raw: Any) -> (Double, String)? {
    if let number = raw as? NSNumber { return (number.doubleValue, "count") }
    guard let text = raw as? String else { return nil }
    let fields = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
    guard let value = fields.first, let amount = Double(value.replacingOccurrences(of: ",", with: "")) else { return nil }
    return (amount, fields.count == 2 ? String(fields[1]) : "count")
  }
  func parse(_ object: Object, name: String) throws {
    if let buckets = object["histogramValue"] as? [String: Object] {
      var rows: [(Double, Int)] = []
      var unit: String?
      for bucket in buckets.values {
        guard let n = bucket["bucketCount"] as? Int, n >= 0, let raw = bucket["bucketEnd"],
              let (end, suffix) = quantity(raw), unit == nil || unit == suffix else { throw Failure("Invalid histogram in \(name).") }
        rows.append((end, n))
        unit = suffix
      }
      let total = rows.reduce(0) { $0 + $1.1 }
      guard total > 0, let unit else { return }
      try report.append([Metric("Field", name + " · samples", Double(total), "count")])
      for p in [50, 90] {
        var remaining = Int(ceil(Double(total) * Double(p) / 100))
        for (end, n) in rows.sorted(by: { $0.0 < $1.0 }) {
          remaining -= n
          if remaining <= 0 {
            try report.append([Metric("Field", "\(name) · p\(p) ≤", end, unit)])
            break
          }
        }
      }
      return
    }
    for key in object.keys.sorted() {
      guard let raw = object[key] else { continue }
      if let sub = raw as? Object {
        try parse(sub, name: name + "." + key)
      } else if let (value, unit) = quantity(raw) {
        try report.append([Metric("Field", name + "." + key, value, unit)])
      }
    }
  }
  for group in groups {
    if let object = payload[group] as? Object { try parse(object, name: group) }
  }
  guard !report.metrics.isEmpty else { throw Failure("No supported MetricKit measurements in \(path.lastPathComponent).") }
  return report
}
