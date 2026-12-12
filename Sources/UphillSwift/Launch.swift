import Foundation

struct FrameEvents {
  private struct Event: Decodable {
    let signpostID, machTimestamp: UInt64
    let signpostType, signpostName, processImagePath, subsystem: String
    let processID: Int
    let formatString, eventMessage: String?
  }

  private var starts: [UInt64: UInt64] = [:]
  private var intervals: [Int: [(start: UInt64, end: UInt64)]] = [:]
  private var buffer = Data()
  let executable: String

  init(executable: String) { self.executable = executable }

  mutating func consume(_ data: Data) {
    buffer.append(data)
    let decoder = JSONDecoder()
    while let newline = buffer.firstIndex(of: 10) {
      let line = buffer[..<newline]
      buffer.removeSubrange(...newline)
      guard let event = try? decoder.decode(Event.self, from: line),
            event.subsystem == "com.apple.app_launch_measurement",
            event.signpostName == "ApplicationFirstFramePresentation" else { continue }
      let id = event.signpostID
      if event.signpostType == "begin", event.processImagePath.hasSuffix("/SpringBoard.app/SpringBoard") {
        guard event.formatString?.hasSuffix("%{public, signpost.description:begin_time}llu") == true,
              let field = event.eventMessage?.split(separator: " ").last,
              let start = UInt64(field), start > 0, start <= event.machTimestamp else { continue }
        starts[id] = start
      } else if event.signpostType == "end", event.processImagePath == executable,
                let start = starts.removeValue(forKey: id), start < event.machTimestamp {
        intervals[event.processID, default: []].append((start, event.machTimestamp))
      }
    }
  }

  func milliseconds(pid: Int, since: UInt64) -> Double? {
    guard let pairs = intervals[pid], pairs.count == 1, let pair = pairs.first, pair.start >= since else { return nil }
    var timebase = mach_timebase_info_data_t()
    guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return nil }
    return Double(pair.end - pair.start) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000
  }
}

func simulatorFrames(_ simulator: Simulator, bundle: String, environment: [String: String], runs: Int) throws -> [Double] {
  let path = try simctl(["get_app_container", simulator.udid, bundle, "app"])
    .trimmingCharacters(in: .whitespacesAndNewlines)
  let container = URL(fileURLWithPath: path, isDirectory: true)
  let data = try Data(contentsOf: container.appendingPathComponent("Info.plist"))
  guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        let name = info["CFBundleExecutable"] as? String else { throw Failure("Cannot identify the installed app.") }
  var events = FrameEvents(executable: container.appendingPathComponent(name).path)
  let process = Process()
  let pipe = Pipe()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
  process.arguments = ["simctl", "spawn", simulator.udid, "log", "stream", "--style", "ndjson",
    "--level", "debug", "--signpost", "--timeout", String(30 + 15 * runs), "--predicate",
    "subsystem == 'com.apple.app_launch_measurement' AND signpostName == 'ApplicationFirstFramePresentation'"]
  process.standardOutput = pipe
  process.standardError = FileHandle.nullDevice
  process.standardInput = FileHandle.nullDevice
  try process.run()
  defer { if process.isRunning { process.interrupt() } }
  let reader = pipe.fileHandleForReading
  func receive(timeout: Int32) -> Data? {
    var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
    guard poll(&fd, 1, timeout) > 0 else { return nil }
    let data = reader.availableData
    return data.isEmpty ? nil : data
  }
  if let initial = receive(timeout: 2000) { events.consume(initial) }
  let child = Dictionary(uniqueKeysWithValues: environment.map { ("SIMCTL_CHILD_" + $0.key, $0.value) })
  var samples: [Double] = []
  for index in 0...runs {
    guard process.isRunning else { break }
    let start = mach_absolute_time()
    let output = try simctl(["launch", "--terminate-running-process", simulator.udid, bundle], environment: child)
    guard let pid = Int(output.split(separator: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") else {
      throw Failure("Could not identify the simulator launch process.")
    }
    let deadline = ProcessInfo.processInfo.systemUptime + 10
    while events.milliseconds(pid: pid, since: start) == nil {
      let remaining = deadline - ProcessInfo.processInfo.systemUptime
      guard remaining > 0, let chunk = receive(timeout: Int32(remaining * 1000)) else { return samples }
      events.consume(chunk)
    }
    if index > 0, let time = events.milliseconds(pid: pid, since: start) { samples.append(time) }
  }
  return samples
}
