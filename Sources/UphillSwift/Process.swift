import Foundation

var fm: FileManager { .default }
let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)

func execute(_ tool: String, _ args: [String], environment: [String: String] = [:], timeout: Double = 300,
         log: URL? = nil, includeDiagnostics: Bool = false) throws -> String {
  let out = log ?? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let err = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer {
    if log == nil { try? fm.removeItem(at: out) }
    try? fm.removeItem(at: err)
  }
  try Data().write(to: out)
  try Data().write(to: err)
  let stdout = try FileHandle(forWritingTo: out)
  let stderr = try FileHandle(forWritingTo: err)
  defer { try? stdout.close(); try? stderr.close() }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
  process.arguments = args
  process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
  process.standardOutput = stdout
  process.standardError = stderr
  process.standardInput = FileHandle.nullDevice
  let done = DispatchSemaphore(value: 0)
  process.terminationHandler = { _ in done.signal() }
  try process.run()
  if done.wait(timeout: .now() + timeout) == .timedOut {
    if process.isRunning { process.terminate() }
    if done.wait(timeout: .now() + 5) == .timedOut, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    throw Failure("\(tool) timed out after \(Int(timeout)) seconds.")
  }
  let output = String(decoding: try Data(contentsOf: out), as: UTF8.self)
  guard process.terminationStatus == 0 else {
    let detail = String(decoding: try Data(contentsOf: err), as: UTF8.self)
    let failures = (output + "\n" + detail).split(separator: "\n").filter { $0.contains("error:") || $0.contains("recorded an issue") }
    let reason = failures.isEmpty ? String((output + "\n" + detail).suffix(1400)) : failures.prefix(6).joined(separator: "\n")
    throw Failure("\(tool) exited \(process.terminationStatus). \(reason)")
  }
  if includeDiagnostics { return output + "\n" + String(decoding: try Data(contentsOf: err), as: UTF8.self) }
  return output
}

func simctl(_ args: [String], environment: [String: String] = [:]) throws -> String {
  try execute("xcrun", ["simctl"] + args, environment: environment)
}

struct Simulator: Decodable {
  let udid: String
  let name: String
  let state: String

  static func select(_ query: String?) throws -> (Simulator, String) {
    struct List: Decodable { let devices: [String: [Simulator]] }
    let data = try simctl(["list", "devices", "available", "--json"])
    let all = try JSONDecoder().decode(List.self, from: Data(data.utf8)).devices
    let versions = all.keys.filter { $0.contains(".iOS-") }.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    let choices = versions.flatMap { os in (all[os] ?? []).map { ($0, os) } }.filter { device, _ in
      if let query { return query == device.name || query == device.udid }
      return device.name.hasPrefix("iPhone")
    }
    guard let (device, os) = choices.first(where: { $0.0.state == "Booted" }) ?? choices.first else {
      throw Failure("No matching iPhone simulator. Check xcrun simctl list devices available.")
    }
    if device.state != "Booted" { _ = try simctl(["bootstatus", device.udid, "-b"]) }
    return (device, "\(device.name) · \(os.components(separatedBy: ".").last ?? os) · Simulator")
  }
}

final class SimulatorLock {
  private let descriptor: Int32

  init(_ simulator: Simulator) throws {
    let file = fm.temporaryDirectory.appendingPathComponent("uphill-swift-\(simulator.udid).lock")
    let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Failure("Can't open the simulator lock.") }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      throw Failure("Another Uphill run is using \(simulator.name). Choose a different simulator.")
    }
    descriptor = fd
  }

  deinit { close(descriptor) }
}
