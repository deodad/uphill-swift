import Foundation

struct Options {
  var project, app, baseline, field, result, budgets: URL?
  var scheme, device, ready, scroll, deploymentTarget: String?
  var compareLaunch: URL?
  var toleranceMS: Double?
  var starterBudgets = true
  var runs = 3
  var output: URL
  var only = Set<String>()
  var gate = false
  var quality = false

  init(_ arguments: [String], root: URL, environment: [String: String] = ProcessInfo.processInfo.environment) throws {
    let ci = environment["CI"]?.lowercased() ?? ""
    if arguments.contains("--require-targets") || !["", "false", "0", "no"].contains(ci) { runs = 5 }
    if arguments.contains("--compare-launch") { runs = 6 }
    output = root.appendingPathComponent(".uphill")
    var it = arguments.makeIterator()
    while let flag = it.next() {
      func value() throws -> String {
        guard let value = it.next(), !value.hasPrefix("--"), !value.isEmpty else { throw Failure("Missing value for \(flag)") }
        return value
      }
      func path() throws -> URL { URL(fileURLWithPath: try value(), relativeTo: cwd).standardizedFileURL }
      switch flag {
      case "--compare-launch": compareLaunch = try path()
      case "--tolerance-ms":
        guard let limit = Double(try value()), limit.isFinite, limit >= 0 else {
          throw Failure("Use a nonnegative --tolerance-ms value.")
        }
        toleranceMS = limit
      case "--project": project = try path()
      case "--scheme": scheme = try value()
      case "--app": app = try path()
      case "--device": device = try value()
      case "--output": output = try path()
      case "--budgets": budgets = try path()
      case "--baseline": baseline = try path()
      case "--ready": ready = try value()
      case "--scroll": scroll = try value()
      case "--only": only.insert(try value())
      case "--require-targets": gate = true
      case "--quality": quality = true
      case "--no-default-budgets": starterBudgets = false
      case "--deployment-target":
        let target = try value()
        guard target.range(of: #"^[0-9]{1,2}(\.[0-9]{1,2}){0,2}$"#, options: .regularExpression) != nil else {
          throw Failure("Use a numeric iOS version, for example --deployment-target 15.0.")
        }
        deploymentTarget = target
      case "--metrickit": field = try path()
      case "--xcresult": result = try path()
      case "--runs":
        guard let n = Int(try value()), (1...30).contains(n) else { throw Failure("Choose 1–30 runs.") }
        runs = n
      default: throw Failure("Unknown option: \(flag). Try --help.")
      }
    }
    guard !(field != nil && result != nil) else { throw Failure("Import one data source at a time.") }
    if field != nil || result != nil {
      guard app == nil, project == nil, scheme == nil, device == nil, ready == nil, scroll == nil,
            !quality, only.isEmpty, !arguments.contains("--runs") else {
        throw Failure("Import a saved result or run simulator tests, not both.")
      }
    }
    if compareLaunch != nil {
      guard app != nil, runs >= 3, baseline == nil, budgets == nil, starterBudgets,
            only.isEmpty, !gate, !quality, ready == nil, scroll == nil else {
        throw Failure("Use --compare-launch Base.app --app Candidate.app with 3–30 pairs, optionally --tolerance-ms, --output and --device.")
      }
    } else if toleranceMS != nil { throw Failure("--tolerance-ms needs --compare-launch.") }
    if !only.isEmpty && !only.contains("system") && (ready != nil || scroll != nil) {
      throw Failure("--ready and --scroll require the system suite.")
    }
    guard !(app != nil && (project != nil || scheme != nil)) else { throw Failure("Choose --app or --project, not both.") }
    if deploymentTarget != nil && (app != nil || field != nil || result != nil) {
      throw Failure("--deployment-target only applies when building an Xcode project or workspace.")
    }
    if let baseline, baseline.standardizedFileURL == output.appendingPathComponent("report.json").standardizedFileURL {
      throw Failure("Keep the baseline separate from the output. Use --output <new directory>.")
    }
  }
}

public enum Uphill {
  public static func run(_ app: App = App()) {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.contains("--help") || args.contains("-h") {
      print("""
      uphill-swift [--project App.xcodeproj --scheme App | --app path/to/App.app]
      Run from an app directory on a Mac with Xcode 26+ and an iPhone simulator.
      Builds Release and installs on a simulator. Use a test simulator and account.
      --device NAME|UDID     Choose a simulator (default: booted iPhone or newest available)
      --runs N               Samples per scenario (3 locally, 5 in CI or with --require-targets)
      --deployment-target V  Override the iOS deployment target for this build only
      --no-default-budgets   Skip starter limits (explicit and probe budgets still apply)
      --ready ID             Wait for an accessibility identifier after launch
      --scroll ID            Measure a swipe up and down on this element
      --only NAME            Select a suite, repeatable: \((["system"] + app.scenarios.map(\.name)).joined(separator: ", "))
      --only probe           Run an instrumented app with UphillProbe.Trace.ifEnabled()
      --quality              Also lint SwiftPM sources and run host tests with coverage
      --budgets PATH         JSON of "Group / Name" to upper bound in displayed units
      --compare-launch APP   Compare --app against this simulator build, alternating order (6 pairs)
      --tolerance-ms N       Per-pair launch tolerance (50 ms). Exit 2 slower, 3 inconclusive
      --baseline PATH        Compare with another report.json from this device and build mode
      --output DIRECTORY     Write report.json and report.html (default .uphill)
      --require-targets      Exit 2 for missed budgets, 1 for errors
      --xcresult PATH        Read existing device XCTest performance results instead of building
      --metrickit PATH       Read an exported MetricKit JSON payload instead of building
      """)
      return
    }
    do {
      let options = try Options(args, root: app.root)
      let baseline = try options.baseline.map { try JSONDecoder().decode(Report.self, from: Data(contentsOf: $0)) }
      var report = try measure(app, options)
      if let path = options.budgets {
        let budgets = try JSONDecoder().decode([String: Double].self, from: Data(contentsOf: path))
        do { try report.setBudgets(budgets) }
        catch { report.errors.append("Budgets: \(error)") }
      }
      if options.compareLaunch == nil && options.starterBudgets && options.field == nil && options.result == nil &&
          (options.only.isEmpty || options.only.contains("system")) {
        report.applyStarterBudgets()
      }
      let changes = report.validate(baseline: baseline, requireTargets: options.gate,
                                    requireSystem: options.starterBudgets && options.field == nil &&
                                      options.result == nil && (options.only.isEmpty || options.only.contains("system")))
      try report.write(to: options.output, changes: changes)
      if !report.errors.isEmpty { exit(1) }
      if let comparison = report.launchComparison { exit(comparison.verdict.exitCode) }
      if options.gate && !report.misses.isEmpty { exit(2) }
    } catch {
      FileHandle.standardError.write(Data("uphill-swift: \(error)\n".utf8))
      exit(1)
    }
  }

  static func measure(_ app: App, _ options: Options) throws -> Report {
    var scenarios = app.scenarios
    if options.only.contains("probe") { scenarios.append(Scenario("probe", environment: ["UPHILL_TRACE": "1"])) }
    let names = Set(["system"] + scenarios.map(\.name))
    guard options.only.isSubset(of: names) else { throw Failure("Choose a suite: \(names.sorted().joined(separator: ", ")).") }
    try fm.createDirectory(at: options.output, withIntermediateDirectories: true)
    if let base = options.compareLaunch, let candidate = options.app {
      return try compareLaunches(base, candidate, options, app: app)
    }
    if let result = options.result {
      guard options.field == nil else { throw Failure("Analyze field and lab results separately.") }
      return try importTests(result)
    }
    if let field = options.field { return try importField(field) }
    let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }
    let (simulator, label) = try Simulator.select(options.device)
    let lock = try SimulatorLock(simulator)
    defer { withExtendedLifetime(lock) {} }
    let product = try app.build(options, output: options.output)
    print("Installing \(product.lastPathComponent) on \(label)…")
    let (id, sizes) = try app.install(product, simulator: simulator, scratch: scratch)
    let xcode = try execute("xcodebuild", ["-version"]).split(separator: "\n").joined(separator: " ")
    let build = (options.app == nil ? "Release" : "Prebuilt") + " · " + architecture + " · " + xcode
    let override = options.deploymentTarget.map { " · deployment target \($0)" } ?? ""
    var report = Report(app: id, device: label, build: build + override)
    try report.append(sizes)
    report.notes.append("Simulator values are for same-host comparisons, not device timings or App Store download sizes.")
    if options.runs == 1 { report.notes.append("One sample. Repeat before drawing conclusions.") }
    if options.only.isEmpty || options.only.contains("system") {
      print("Running XCTest launch, resume and accessibility checks…")
      do { try report.systemTests(simulator: simulator, config: app, options: options, scratch: scratch) }
      catch { report.errors.append("XCTest: \(error)") }
    }
    for scenario in scenarios where options.only.isEmpty || options.only.contains(scenario.name) {
      do {
        var keys: Set<String>?
        for index in 1...options.runs {
          print("\(scenario.name) · \(index)/\(options.runs)")
          let rows = try scenario.measure(appID: id, simulator: simulator, base: app.environment)
          let current = Set(rows.map(\.key))
          if let keys, keys != current {
            throw Failure("Measurements changed on run \(index). Missing: \(keys.subtracting(current).sorted()). Added: \(current.subtracting(keys).sorted()).")
          }
          keys = current
          try report.append(rows, repeatRun: index > 1)
        }
      } catch { report.errors.append("\(scenario.name): \(error)") }
    }
    if options.quality {
      do { try report.packageQuality(at: app.root) }
      catch { report.errors.append("SwiftPM: \(error)") }
    }
    return report
  }
}
