import SwiftUI
import UphillProbe
import Darwin

@main struct Fixture: App {
  init() {
    #if DELAY
    usleep(1_000_000)
    #endif
  }

  var body: some Scene {
    WindowGroup { TrailView() }
  }
}

struct TrailView: View {
  @State private var trails: [String] = []
  @State private var started = false

  var body: some View {
    VStack {
      Text("Trail conditions").font(.title).accessibilityIdentifier("trail")
      List(trails, id: \.self) { Text($0) }.accessibilityIdentifier("feed")
    }.task {
      guard !started, let trace = Trace.ifEnabled() else { return }
      started = true
      try? await Task.sleep(for: .milliseconds(250))
      trace.begin("Open list")
      #if MOVED
      try? await Task.sleep(for: .milliseconds(460))
      #endif
      trace.begin("Load trails")
      #if SLOW
      try? await Task.sleep(for: .milliseconds(350))
      #else
      try? await Task.sleep(for: .milliseconds(80))
      #endif
      var ids = Array(1...40)
      if ProcessInfo.processInfo.environment["UPHILL_CASE"] == "reorder" {
        ids.swapAt(0, 1)
        trace.recordCase("reorder")
      }
      trails = ids.map { "Trail \($0)" }
      trace.end("Load trails", budgetMS: 150)
      trace.end("Open list", budgetMS: 400)
      let shown = trails.compactMap { Double($0.dropFirst(6)) }
      trace.record(Metric("Quality", "Trail IDs", shown, "id"))
      trace.record(Metric("Quality", "Trail count", Double(trails.count), "count"))
      trace.record(Metric("Quality", "Missing trails", trails.count == 40 ? 0 : 1, "failures", target: 0))
      #if FAILED
      if let json = try? JSONEncoder().encode(trace.finish()) {
        FileHandle.standardOutput.write(Data("UPHILL_RESULT ".utf8) + json + Data([10]))
      }
      exit(17)
      #else
      try? trace.finishBenchmarkAndExit()
      #endif
    }
  }
}
