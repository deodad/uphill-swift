import XCTest

final class Probe: XCTestCase {
  struct Configuration: Decodable {
    let bundle: String
    let runs: Int
    let environment: [String: String]
    let ready: String?
    let scroll: String?
  }

  private var config: Configuration {
    get throws {
      let data = try XCTUnwrap(Data(base64Encoded: "UPHILL_CONFIGURATION"))
      return try JSONDecoder().decode(Configuration.self, from: data)
    }
  }

  @MainActor func setupApp() throws -> (XCUIApplication, XCTMeasureOptions) {
    continueAfterFailure = false
    let settings = try config
    let app = XCUIApplication(bundleIdentifier: settings.bundle)
    app.launchEnvironment = settings.environment
    let options = XCTMeasureOptions()
    options.iterationCount = settings.runs
    return (app, options)
  }

  @MainActor func testLaunch() throws {
    let (app, options) = try setupApp()
    let ready = try config.ready
    options.invocationOptions = [.manuallyStart]
    measure(metrics: [XCTApplicationLaunchMetric(), XCTClockMetric()], options: options) {
      app.terminate()
      startMeasuring()
      app.launch()
      if let ready {
        XCTAssertTrue(app.descendants(matching: .any)[ready].waitForExistence(timeout: 10), "Waiting for \(ready) after launch")
      }
    }
  }

  @MainActor func resources(_ app: XCUIApplication) -> [XCTMetric] {
    var result: [XCTMetric] = [XCTClockMetric(), XCTCPUMetric(application: app),
                               XCTMemoryMetric(application: app), XCTStorageMetric(application: app)]
    if #available(iOS 26, *) { result.append(XCTHitchMetric(application: app)) }
    return result
  }

  @MainActor func testResume() throws {
    let (app, options) = try setupApp()
    app.launch()
    options.invocationOptions = [.manuallyStart]
    measure(metrics: resources(app), options: options) {
      XCUIDevice.shared.press(.home)
      startMeasuring()
      app.activate()
    }
  }

  @MainActor func testScroll() throws {
    guard let scroll = try config.scroll else { throw XCTSkip("No scroll identifier configured.") }
    let (app, options) = try setupApp()
    app.launch()
    let element = app.descendants(matching: .any)[scroll]
    XCTAssertTrue(element.waitForExistence(timeout: 10), "Waiting for scroll view \(scroll)")
    measure(metrics: resources(app), options: options) {
      element.swipeUp()
      element.swipeDown()
    }
  }

  @MainActor func testAudit() throws {
    let (app, _) = try setupApp()
    app.launch()
    var issues = [String: Int]()
    try app.performAccessibilityAudit { issue in
      issues[issue.compactDescription, default: 0] += 1
      return true
    }
    print("UPHILL_AUDIT " + (try JSONEncoder().encode(issues)).base64EncodedString())
  }
}
