import Foundation
#if os(iOS)
import UIKit
#endif

@MainActor public final class Trace: NSObject {
  private let start = ProcessInfo.processInfo.systemUptime
  private var metrics: [Metric] = []
  private var starts: [String: TimeInterval] = [:]
  private var transactions = 0, hits = 0
  private var received: Int64 = 0, sent: Int64 = 0
  private var requests: [Double] = []
  #if os(iOS)
  @MainActor private final class Observer: NSObject {
    weak var owner: Trace?
    @objc func tick(_ link: CADisplayLink) {
      guard let owner else { link.invalidate(); return }
      owner.tick(link)
    }
  }
  private var display: CADisplayLink?
  private var previous: CFTimeInterval?
  private var activeTime = 0.0, late = 0.0, longest = 0.0
  private var stalls = 0
  #endif

  public override init() {
    super.init()
    #if os(iOS)
    let observer = Observer()
    observer.owner = self
    let link = CADisplayLink(target: observer, selector: #selector(Observer.tick))
    display = link
    link.add(to: .main, forMode: .common)
    #endif
  }

  public static func ifEnabled() -> Trace? {
    ProcessInfo.processInfo.environment["UPHILL_TRACE"] == "1" ? Trace() : nil
  }

  public func mark(_ name: String, budgetMS: Double? = nil) {
    metrics.append(Metric("Startup", name, (ProcessInfo.processInfo.systemUptime - start) * 1000, "ms", target: budgetMS))
  }

  public func begin(_ name: String) { starts[name] = ProcessInfo.processInfo.systemUptime }

  public func end(_ name: String, budgetMS: Double? = nil) {
    guard let began = starts.removeValue(forKey: name) else {
      metrics.append(Metric("Quality", "Missing start: \(name)", 1, "failures", target: 0))
      return
    }
    metrics.append(Metric("Responsiveness", name, (ProcessInfo.processInfo.systemUptime - began) * 1000, "ms", target: budgetMS))
  }

  public func recordCase(_ name: String) {
    record(Metric("Quality", "Case: \(name)", 1, "count"))
  }

  public func record(_ metric: Metric) { metrics.append(metric) }

  public func record(_ task: URLSessionTaskMetrics) {
    requests.append(task.taskInterval.duration * 1000)
    for item in task.transactionMetrics {
      transactions += 1
      if item.resourceFetchType == .localCache { hits += 1 }
      received += item.countOfResponseBodyBytesReceived
      sent += item.countOfRequestBodyBytesSent
    }
  }

  #if os(iOS)
  private func tick(_ link: CADisplayLink) {
    guard UIApplication.shared.applicationState == .active else { previous = nil; return }
    defer { previous = link.timestamp }
    guard let previous else {
      if activeTime == 0, !metrics.contains(where: { $0.name == "First active display callback" }) {
        mark("First active display callback")
      }
      return
    }
    let interval = link.timestamp - previous, budget = link.targetTimestamp - link.timestamp
    guard budget > 0, interval > 0 else { return }
    activeTime += interval
    longest = max(longest, interval)
    if interval > 1.5 * budget { late += interval - budget }
    if interval >= 0.25 { stalls += 1 }
  }
  #endif

  public func finish() -> [Metric] {
    var result = metrics
    #if os(iOS)
    display?.invalidate()
    display = nil
    if activeTime > 0 {
      result.append(Metric("Smoothness", "Display callback delay", 1000 * late / activeTime, "ms/s", target: 5))
      result.append(Metric("Smoothness", "Longest callback interval", 1000 * longest, "ms"))
      result.append(Metric("Quality", "Display gaps ≥250 ms", Double(stalls), "failures", target: 0))
    }
    #endif
    if !requests.isEmpty {
      result.append(Metric("Network", "Request duration", requests, "ms"))
      result.append(Metric("Network", "Bodies received", Double(received), "B"))
      result.append(Metric("Network", "Bodies sent", Double(sent), "B"))
      if transactions > 0 { result.append(Metric("Network", "Local cache hits", Double(hits) * 100 / Double(transactions), "%")) }
    }
    for name in starts.keys.sorted() { result.append(Metric("Quality", "Unfinished: \(name)", 1, "failures", target: 0)) }
    return result
  }

  public func finishBenchmarkAndExit() throws -> Never {
    guard ProcessInfo.processInfo.environment["UPHILL_TRACE"] == "1" else { throw CocoaError(.featureUnsupported) }
    let json = try JSONEncoder().encode(finish())
    FileHandle.standardOutput.write(Data("UPHILL_RESULT ".utf8) + json + Data([10]))
    exit(0)
  }
}
