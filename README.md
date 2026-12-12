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

Use a Mac with Xcode 26 or later, an iPhone simulator, and a test account. **Use a dedicated simulator.** Installing an app can replace an existing build with the same bundle ID.

From your iOS app’s directory:

```sh
git clone https://github.com/deodad/uphill-swift.git "$HOME/uphill-swift"
make -C "$HOME/uphill-swift" install
export PATH="$HOME/.local/bin:$PATH"
uphill-swift
open .uphill/report.html
```

The install step builds the release CLI and copies its XCTest resource bundle alongside it. Keep both together. Set `PREFIX` to change the install location. To run without installing, use `swift run --package-path "$HOME/uphill-swift" uphill-swift` instead.

Uphill Swift builds your app in Release, installs it and runs a temporary XCTest suite. Open the offline HTML report or read `.uphill/report.json` in CI. The report contains raw samples, not just scores. Don’t commit `.uphill/`; logs can include local paths and app data.

Uphill Swift uses the project or workspace in the current directory. If both have the same name, it prefers the workspace. It looks for a matching scheme, then a single scheme ending in “iOS”, then a sole remaining scheme. If the choice is ambiguous, it lists the alternatives instead of guessing.

To choose a scheme or use a prebuilt simulator app:

```sh
uphill-swift --project MyApp.xcodeproj --scheme MyApp --device "iPhone 17 Pro"
uphill-swift --app /path/to/MyApp.app --ready inbox --scroll feed --runs 5
```

If the project targets an older iOS version than the simulator SDK supports, the CLI prints the SDK minimum. Use that value with `--deployment-target` (for example, `--deployment-target 15.0`) for this build only. This can change which code paths run. Use the same override for both builds.

## Measurements

| Question | How to measure it |
| --- | --- |
| How long does launch take? | The default suite measures launch and resume. Use `--ready inbox` to include the wait for that accessibility identifier in XCTest wall time, not the first-frame measurement. |
| Does scrolling hitch? | Use `--scroll feed` to swipe a view up and down. XCTest reports CPU, memory, storage and hitch metrics where available. |
| What makes the app large? | Inspect the simulator bundle, executable and largest items. These are not App Store download sizes. |
| What did the accessibility audit catch? | The default suite audits the first screen. Expand a measurement to see its samples. |
| How long does a specific action take? | [Time an interaction](#custom-interactions) inside a benchmark build with the optional Swift probe. |
| What happens on real devices? | Import existing XCTest measurements with `--xcresult Run.xcresult` or a MetricKit export with `--metrickit payload.json`. Neither command rebuilds the app. |

### What counts as launch?

- **XCTest launch** comes from [Apple’s launch metric](https://developer.apple.com/documentation/xctest/xctapplicationlaunchmetric). It may include extended launch work.
- **Simulator first frame** is the fallback when XCTest omits that metric. The runner relaunches the app directly outside UI automation and pairs first-frame presentation events by signpost ID, installed executable and process ID. It discards the warm-up. These simulator events are not a stable API. If any measured launch lacks a unique pair, the report shows the coverage gap instead of scoring an estimate.
- **XCTest wall time** includes automation, waiting for idle and any `--ready` check. It is never used as a substitute for launch. For user-facing estimates, confirm on a phone with [Instruments or field data](https://developer.apple.com/documentation/xcode/reducing-your-app-s-launch-time).

### How many runs?

The default is three locally and five with `CI=true` or `--require-targets`. An explicit `--runs` always wins. Use one run for a smoke test. Compare on the same Mac, simulator and OS with the same inputs. The report shows medians, except for failure counts, which use the worst run. **Mixed** means some samples passed and others missed the budget. Inspect the range and repeat before treating a change as a regression.

For Swift packages, `--quality` also checks formatting and runs host tests with coverage. See `uphill-swift --help` for all options.

## Compare builds

### Did this change slow down startup?

Build two Release simulator apps with the same bundle ID. Pass the earlier build as the base and the new build as the candidate:

```sh
uphill-swift --compare-launch Before.app --app After.app --tolerance-ms 50
open .uphill/report.html
```

This mode measures **simulator first frame only**. It alternates the order of the builds (AB, BA, AB, BA…) for six pairs by default. Each install gets one unmeasured warm-up, then one measured launch. Use `--runs` for 3–30 pairs. The app’s data persists between installs, so use deterministic fixtures and builds that can safely share state. The simulator keeps the last installed build.

Each difference is candidate minus base. The report shows every pair and the median difference. With the default 50 ms tolerance:

| Result | Rule | Exit |
| --- | --- | ---: |
| Within tolerance | All differences fall between −50 and +50 ms, inclusive | 0 |
| Faster | Every pair is more than 50 ms faster | 0 |
| Slower | Every pair is more than 50 ms slower | 2 |
| Inconclusive | The pairs disagree | 3 |
| Collection failed | A measurement is missing or the inputs are invalid | 1 |

This is a conservative decision rule, not a significance test. Check your runner with two copies of the same app before choosing a tolerance. Treat exit 3 as a request for more evidence, not a pass. On runtimes without matching simulator events, the comparison fails rather than substituting an automation timer.

### Compare full reports

Save a baseline, change one thing, then measure again:

```sh
uphill-swift --output .uphill/base

# After the change
uphill-swift --baseline .uphill/base/report.json --output .uphill/head
open .uphill/head/report.html
```

**Change** is the new value minus the baseline, in the metric’s units. A negative time means the new build was faster. Only measurements with matching names, units, budgets and sample counts are compared. The `changes` object records those deltas in JSON. Unmatched rows are listed. A comparison with no matches fails. This mode doesn’t alternate builds or infer a regression.

### Set a budget

The simulator suite starts with these editable guidelines. They are not Apple limits or predictions of device performance.

| Measurement | Starting limit |
| --- | ---: |
| Simulator first frame or XCTest launch | 1,000 ms |
| Resume CPU time | 100 ms |
| Resume peak physical memory | 150,000 kB |
| Simulator bundle | 100 MB |

The initial-screen accessibility audit separately targets zero issues. The runner only scores available metrics in the expected units. Use `--no-default-budgets` to skip the starter limits while retaining explicit budgets and the accessibility check. Standalone probe runs and imported results don’t get these defaults.

To add or replace a limit, copy a group and metric name from the report into `budgets.json`. Use the units shown in the report. For example, to cap the simulator bundle at 50 MB:

```json
{ "Footprint / Simulator bundle": 50 }
```

```sh
uphill-swift --budgets budgets.json --require-targets
```

Each group score averages only metrics with budgets. Hitting a positive budget scores 90, and taking twice the budget scores 50. The exact limits decide whether the build passes, not the rounded scores.

With `--require-targets`, a missed budget exits with code 2. Collection errors, missing requested metrics, a check with no targets and unmatched budgeted baseline rows exit with code 1. In the default system suite, a gate also requires all four starter measurements. Missing startup data is a warning on an ordinary report, not a passing startup check.

The launch comparison is a separate mode. Don’t combine it with budgets, saved baselines, imported data or `--require-targets`.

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

- `make check` runs the Swift tests, builds and installs into a scratch prefix, then verifies the CLI exit codes from outside the checkout.
- `make smoke` also builds a tiny SwiftUI fixture, exercises XCTest on a simulator and checks that three pairs detect a one-second startup delay. Run on an idle Mac with a dedicated iPhone simulator booted. Reports are in `.build/smoke/`.
- To build your own Mac runner, depend on **UphillSwift** and pass an app with custom scenarios to `Uphill.run`.

---

Uphill Swift is an independent Swift package inspired by [Uphill](https://github.com/wevm/uphill) from [wevm](https://github.com/wevm).
