<p align="center">
  <img src=".github/mark.svg" width="76" alt="">
</p>

<h1 align="center">Uphill Swift</h1>

<p align="center">
  Find slow interactions in your iOS app. Measure what your fix changed.
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#measurements">Measurements</a> ·
  <a href="#compare-builds">Compare builds</a> ·
  <a href="#custom-interactions">Custom interactions</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/report-dark.png">
  <img width="100%" src=".github/report-light.png" alt="Uphill Swift report for a SwiftUI feed. The refresh takes longer than its 150 ms budget.">
</picture>

*Example: a SwiftUI feed with a deliberately slow refresh, measured in Simulator with custom budgets.*

## Quick start

From your iOS app’s directory, run:

```sh
git clone https://github.com/deodad/uphill-swift.git "$HOME/uphill-swift"
swift run --package-path "$HOME/uphill-swift" uphill-swift
open .uphill/report.html
```

You’ll need Xcode 26 or later and an iPhone simulator. Use a test account and a dedicated simulator. Installing the build can replace an app with the same bundle ID.

Uphill Swift builds your app in Release, installs it, and runs a temporary XCTest suite. No edits to your project, no extra runtime, and no server. Open the HTML report offline or read `.uphill/report.json` in CI.

For repeat runs, build the CLI once and add it to your shell’s path:

```sh
swift build -c release --package-path "$HOME/uphill-swift"
export PATH="$HOME/uphill-swift/.build/release:$PATH"
```

By default, Uphill Swift looks for one Xcode project or workspace and a scheme of the same name. To choose a scheme or use a prebuilt simulator app:

```sh
uphill-swift --project MyApp.xcodeproj --scheme MyApp --device "iPhone 17 Pro"
uphill-swift --app /path/to/MyApp.app --ready inbox --scroll feed --runs 5
```

## Measurements

| Question | How to measure it |
| --- | --- |
| How long does launch take? | The default suite measures launch and resume. Add `--ready inbox` to wait for an element with that accessibility identifier. |
| Does scrolling hitch? | Use `--scroll feed` to swipe a view up and down. XCTest reports CPU, memory, storage and hitch metrics where available. |
| What makes the app large? | Inspect the simulator bundle, executable and largest items. These are not App Store download sizes. |
| What did the accessibility audit catch? | The default suite audits the first screen. Expand a measurement to see its samples. |
| How long does a specific action take? | [Time an interaction](#custom-interactions) inside a benchmark build with the optional Swift probe. |
| What happens on real devices? | Import existing XCTest measurements with `--xcresult Run.xcresult` or a MetricKit export with `--metrickit payload.json`. Neither command rebuilds the app. |

**Read the numbers in context.** XCTest wall time includes automation and idle waits. It isn’t time to first frame. Compare simulator results on the same Mac, simulator and OS. Use the same data and number of runs. The default is three runs. The report shows medians, except for failure counts, which show the worst run.

For Swift packages, `--quality` also checks formatting and runs host tests with coverage. See `uphill-swift --help` for all options.

## Compare builds

Save a baseline, change one thing, then measure again:

```sh
uphill-swift --output .uphill/base

# After the change
uphill-swift --baseline .uphill/base/report.json --output .uphill/head
open .uphill/head/report.html
```

**Change** is the new value minus the baseline, in the metric’s units. A negative time means the new build was faster. Only measurements with matching units, budgets and sample counts are compared.

### Set a budget

Copy a group and metric name from the report into `budgets.json`. Use the units shown in the report. For example, to cap the simulator bundle at 50 MB:

```json
{ "Footprint / Simulator bundle": 50 }
```

```sh
uphill-swift --budgets budgets.json --require-targets
```

Each group score averages only metrics with budgets. Hitting a positive budget scores 90, and taking twice the budget scores 50. The exact limits decide whether the build passes, not the rounded scores.

With `--require-targets`, a missed budget exits with code 2. Collection errors exit with code 1. Review reports and logs for local paths and app data before sharing.

## Custom interactions

To time a refresh from the tap to the updated screen, add the **UphillProbe** package product to a dedicated benchmark build. Keep one instance alive for the interaction:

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

Have the benchmark build drive the refresh and call these methods at the start and end. Then run:

```sh
uphill-swift --only probe
```

The trace is disabled unless the runner enables it. Finishing writes the measurements and **exits the benchmark app**. Use `mark` for milestones since trace creation or `record` for URLSession task metrics and custom values. Display-link gaps measure callback delays, not render-server hitches.

## Development

From this repository, run `swift test` and `swift build -c release`. To build your own Mac runner, depend on **UphillSwift** and pass an app with custom scenarios to `Uphill.run`.

---

Uphill Swift is an independent Swift package inspired by [Uphill](https://github.com/wevm/uphill) from [wevm](https://github.com/wevm).
