# Uphill Swift

Measure an iOS app, find interactions that miss a budget, and compare the next build against the same workload. Uphill Swift is an independent Swift package inspired by [Uphill](https://github.com/wevm/uphill). It uses Xcode and XCTest directly. It doesn't require the upstream CLI, Node.js, or Python.

## Try it

Use a Mac with Xcode 26 or later, an installed iPhone simulator, and a test account. The runner installs the app under its bundle identifier. Use a dedicated simulator if that could replace an app you use.

Clone the runner once, then run it **from the app directory**:

```sh
git clone https://github.com/deodad/uphill-swift.git "$HOME/uphill-swift"
cd /path/to/MyApp
swift run --package-path "$HOME/uphill-swift" uphill-swift
open .uphill/report.html
```

The default looks for a single Xcode project or workspace and a scheme with the same name. For a different scheme or an existing simulator build:

```sh
swift run --package-path "$HOME/uphill-swift" uphill-swift \
  --project MyApp.xcodeproj --scheme MyApp --device "iPhone 17 Pro"

swift run --package-path "$HOME/uphill-swift" uphill-swift \
  --app /path/to/MyApp.app --ready inbox --scroll feed --runs 5
```

Use the accessibility identifiers of a ready element and a scrollable view in your app. Without `--scroll`, the swipe test skips. Run with `--help` for all options.

## What you get

- A temporary XCTest runner launches and resumes the app, audits the initial screen for accessibility issues, and optionally swipes a view. It does not modify your project.
- A self-contained HTML report and machine-readable JSON contain measurements, samples, and budget misses. The default is three repetitions. Times use the median. Failure counts use the worst run.
- Bundle and executable sizes refer to the simulator build, not App Store downloads. XCTest wall time includes automation and idle waits. It is not time to first frame. Unavailable first-frame data is called out rather than estimated.
- `--quality` adds Swift Format checks and host test coverage when the app directory contains a Swift package. It runs the package's tests.
- `--xcresult path/to/Run.xcresult` imports existing XCTest performance measurements. `--metrickit path/to/payload.json` reads an exported MXMetricPayload. Each runs instead of building the app.

## Compare builds

Run both builds on the same Mac, same simulator and OS, with the same data and number of samples. Changes are differences between measurements, not significance tests.

```sh
swift run --package-path "$HOME/uphill-swift" uphill-swift --output .uphill/base
# Make a change, then compare.
swift run --package-path "$HOME/uphill-swift" uphill-swift \
  --baseline .uphill/base/report.json --output .uphill/head
```

Supply a JSON file with `--budgets budgets.json` to set upper bounds using the exact group and metric names and the units in the report. For example, a simulator bundle budget in MB:

```json
{ "Footprint / Simulator bundle": 50 }
```

With `--require-targets`, the process exits 2 if a budget is missed. Collection errors exit 1. Reports and logs may contain local paths or app-specific data. Review them before sharing.

## Measure an app-specific interaction

For a dedicated benchmark build, add the package's **UphillProbe** product to the app. Keep the trace alive for the scenario. Start it on the main actor and finish only after the last event:

```swift
import UphillProbe

@MainActor
final class InboxBenchmark {
  let trace = Trace.ifEnabled()

  func refreshStarted() {
    trace?.begin("Refresh")
  }

  func inboxRendered() throws {
    trace?.end("Refresh", budgetMS: 150)
    try trace?.finishBenchmarkAndExit()
  }
}
```

Drive the interaction in the benchmark build and run the CLI with `--only probe`. Finishing writes metrics and **exits the benchmark app**. The trace is disabled without the runner's opt-in environment variable. Use `mark` for milestones since trace creation, or `record` for URLSessionTaskMetrics and custom metrics. Display-link gaps are not render-server hitch measurements.

For a custom Mac runner, depend on **UphillSwift** and pass scenarios to `Uphill.run`.

## Development

From this repository:

```sh
swift test
swift build -c release
swift run uphill-swift --help
```
