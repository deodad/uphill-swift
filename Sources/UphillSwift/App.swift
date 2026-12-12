import Foundation

public struct App {
  let root: URL
  let scheme: String?
  let flags: [String]
  let environment: [String: String]
  let benchmarkID: String?
  let scenarios: [Scenario]

  public init(directory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
              scheme: String? = nil, flags: [String] = [], environment: [String: String] = [:],
              benchmarkID: String? = nil, scenarios: [Scenario] = []) {
    root = directory
    self.scheme = scheme
    self.flags = flags
    self.environment = environment
    self.benchmarkID = benchmarkID
    self.scenarios = scenarios
  }

  func build(_ options: Options, output: URL) throws -> URL {
    if let app = options.app { return app }
    let project = try options.project ?? Schemes.project(in: fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
    let kind = project.pathExtension == "xcworkspace" ? "-workspace" : "-project"
    let name: String
    if let explicit = options.scheme ?? scheme {
      name = explicit
    } else {
      let listing = try execute("xcodebuild", [kind, project.path, "-list", "-json"] + flags)
      let schemes = try JSONDecoder().decode(Schemes.self, from: Data(listing.utf8))
      name = try schemes.select(project.deletingPathExtension().lastPathComponent)
    }
    let derived = root.appendingPathComponent(".build/xcode")
    var args = [kind, project.path, "-scheme", name, "-configuration", "Release", "-destination",
                "generic/platform=iOS Simulator", "-derivedDataPath", derived.path,
                "CODE_SIGNING_ALLOWED=NO", "ARCHS=" + architecture] + flags
    if let target = options.deploymentTarget { args.append("IPHONEOS_DEPLOYMENT_TARGET=" + target) }
    let json = try execute("xcodebuild", args + ["-showBuildSettings", "-json"])
    let products = try JSONDecoder().decode([BuildTarget].self, from: Data(json.utf8))
      .map(\.buildSettings).filter { $0.PRODUCT_TYPE == "com.apple.product-type.application" && $0.PLATFORM_NAME == "iphonesimulator" }
    guard products.count == 1, let dir = products.first?.TARGET_BUILD_DIR, let file = products.first?.FULL_PRODUCT_NAME else {
      throw Failure("Expected one iOS simulator app in \(name). Choose --scheme <name> or pass --app <simulator.app>.")
    }
    if let target = products.first?.IPHONEOS_DEPLOYMENT_TARGET, let sdk = products.first?.SDKROOT,
       let minimum = BuildTarget.minimum(in: sdk) {
      try BuildTarget.checkDeployment(target, minimum: minimum)
    }
    if !options.compact { print("Building \(name) for Simulator…") }
    _ = try execute("xcodebuild", args + ["-quiet", "build"], timeout: 1800, log: output.appendingPathComponent("build.log"))
    return URL(fileURLWithPath: dir).appendingPathComponent(file)
  }

  func install(_ app: URL, simulator: Simulator, scratch: URL) throws -> (String, [Metric]) {
    let (id, executable) = try simulatorProduct(app)
    let measurements = try sizes(app, executable: executable)
    var installURL = app
    if let benchmarkID {
      installURL = scratch.appendingPathComponent(app.lastPathComponent)
      try fm.copyItem(at: app, to: installURL)
      for dir in ["PlugIns", "Extensions"] {
        let path = installURL.appendingPathComponent(dir)
        if fm.fileExists(atPath: path.path) { try fm.removeItem(at: path) }
      }
      let copied = installURL.appendingPathComponent("Info.plist").path
      _ = try execute("plutil", ["-replace", "CFBundleIdentifier", "-string", benchmarkID, copied])
      _ = try execute("codesign", ["-f", "-s", "-", installURL.path])
    }
    _ = try simctl(["install", simulator.udid, installURL.path])
    return (benchmarkID ?? id, measurements)
  }
}

func simulatorProduct(_ app: URL) throws -> (id: String, executable: String) {
  let plist = app.appendingPathComponent("Info.plist")
  guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
        let id = info["CFBundleIdentifier"] as? String, let executable = info["CFBundleExecutable"] as? String,
        info["DTPlatformName"] as? String == "iphonesimulator" ||
          (info["CFBundleSupportedPlatforms"] as? [String])?.contains("iPhoneSimulator") == true else {
    throw Failure("Use an iPhone simulator .app, not an archive or device build.")
  }
  guard !id.isEmpty, !executable.isEmpty, !executable.contains("/"),
        fm.isExecutableFile(atPath: app.appendingPathComponent(executable).path) else {
    throw Failure("Missing simulator app executable or bundle identifier.")
  }
  return (id, executable)
}

var architecture: String {
  #if arch(arm64)
  "arm64"
  #else
  "x86_64"
  #endif
}

func sizes(_ app: URL, executable: String) throws -> [Metric] {
  let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
  guard let items = fm.enumerator(at: app, includingPropertiesForKeys: Array(keys)) else { throw Failure("Cannot read \(app.path)") }
  var total = 0, binary = 0, assets = [(String, Int)]()
  for case let path as URL in items {
    let values = try path.resourceValues(forKeys: keys)
    guard values.isRegularFile == true, let size = values.fileSize else { continue }
    total += size
    if path == app.appendingPathComponent(executable) { binary = size }
    else { assets.append((String(path.path.dropFirst(app.path.count + 1)), size)) }
  }
  guard binary > 0 else { throw Failure("Missing app executable: \(executable)") }
  return [
    Metric("Footprint", "Simulator bundle", Double(total) / 1e6, "MB"),
    Metric("Footprint", "Executable", Double(binary) / 1e6, "MB"),
  ] + assets.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(5).map {
    Metric("Footprint", $0.0, Double($0.1) / 1e6, "MB")
  }
}
