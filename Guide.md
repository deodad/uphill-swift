# Uphill Swift guide

[Quick start](README.md#quick-start) · [Project settings](#the-improvement-loop) · [Measurements](#measurements) · [Compare builds](#compare-builds) · [Swift probe](#custom-interactions)

## Select an app

Uphill Swift uses the project or workspace in the current directory. If both have the same name, it prefers the workspace. It looks for a matching scheme, then a single scheme ending in “iOS”, then a sole remaining scheme. If the choice is ambiguous, it lists the alternatives instead of guessing.

To choose a scheme or use a prebuilt simulator app:

```sh
uphill-swift --project MyApp.xcodeproj --scheme MyApp --device "iPhone 17 Pro"
uphill-swift --app /path/to/MyApp.app --ready inbox --scroll feed --runs 5
```

If the project targets an older iOS version than the simulator SDK supports, the CLI prints the SDK minimum. Use that value with `--deployment-target` (for example, `--deployment-target 15.0`) for this build only. This can change which code paths run. Use the same override for both builds.

## The improvement loop

Like [Uphill](https://github.com/wevm/uphill), start with a target, change one thing, then measure again. The difference here is what you measure. Instead of writing scripts for every metric, use XCTest for the system, a Swift probe for the interaction you care about, and MetricKit for field context.

1. **Name the experience.** Launching the process, showing saved data and responding to a tap are different intervals. Choose the one a person waits for.
2. **Set a target.** Edit `uphill.json` in your app directory. All fields are optional. Use your actual scheme and accessibility identifiers.
3. **Choose a fix.** `uphill-swift --compact` ranks the three biggest opportunities by the project points recovered if each metric reaches its target. Read the advice, then profile the interaction in Instruments. Points are not milliseconds or a prediction of user impact.
4. **Prove it.** Compare the same fixture and phone or simulator. Use paired runs for time, exact baselines for sizes, and check the work still completed. Recheck the other metrics before keeping the change.

```json
{
  "project": "Trails.xcodeproj",
  "scheme": "Trails iOS",
  "ready": "trail",
  "scroll": "feed",
  "runs": 5,
  "budgets": {
    "Footprint / Simulator bundle": 45,
    "Efficiency / Resume · CPU time": 60
  }
}
```

Start small: remove the identifiers if your views don't expose them. Command-line values take precedence. A prebuilt `--app` bypasses the configured project and scheme. Settings are read from the app directory, not parent directories. System budgets use the report’s units. `--budgets` overrides matching settings. Probe-only runs can declare budgets in Swift or use `--budgets`. Imports and paired comparisons never inherit project settings.

### Keep exact changes reviewable

```sh
uphill-swift --update             # Run, then accept exact values
git diff -- uphill.baseline.json
uphill-swift --require-baseline   # Fail on any change, even an improvement
uphill-swift --require-targets    # Separately check absolute limits
```

Commit `uphill.json` and the reviewed `uphill.baseline.json`. The latter records simulator bundle and executable bytes plus static finding counts when using `--quality`. It never records timings as exact expectations. Keep the build mode, Xcode, simulator, and suite the same. These are local build sizes, not device download sizes; even signing can change bytes. To intentionally change environments, move the old baseline aside and review a new one. Missing baselines in strict mode, mismatches and collection errors exit 1. A target miss with `--require-targets` exits 2. Neither `check` nor comparisons accept new values.

An example for a macOS CI runner with the CLI installed:

```sh
out=$(mktemp -d)
status=0
uphill-swift --output "$out" --compact --require-targets || status=$?
if test -s "$out/report.md"; then cat "$out/report.md" >> "$GITHUB_STEP_SUMMARY"; fi
exit "$status"
```

For a coding agent, start with [the iOS measurement skill](SKILL.md).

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

The default is three locally and five with `CI=true` or `--require-targets`. An explicit `--runs` always wins. A configured run count overrides the default. Use one run for a smoke test. Compare on the same Mac, simulator and OS with the same inputs. The report shows medians, except for failure counts, which use the worst run. **Mixed** means some samples passed and others missed the budget. Inspect the range and repeat before treating a change as a regression.

For Swift packages, `--quality` also checks formatting and runs host tests with coverage. See `uphill-swift --help` for all options.

## Verify one winner

Use a study when you will try multiple implementations. The app owns the workload and correctness checks. Uphill owns the sequence of measurements. A study uses live simulator probes, not imported recordings, launch estimates or the overall score.

1. **Freeze the benchmark.** Build a Release simulator app with [a probe](#custom-interactions). Keep fixtures deterministic. Reset data on every launch: installing another build does not clear the simulator’s app container. Use a dedicated simulator and the same benchmark code on both sides.
2. **Explore.** Run `trial` for each candidate. Each measurement alternates the frozen base and candidate. A faster verdict is provisional. Review other costs and correctness before choosing. An index might make search faster but increase startup time or memory.
3. **Confirm once.** Pick one provisional win by number. Uphill takes new measurements on the same simulator with the saved builds. It never pools trial and confirmation samples. The winner needs a fresh faster verdict and all checks must pass. Once confirmation starts, even an error, interruption or inconclusive result closes this study. Use `history` to inspect it; don't keep restarting studies until one wins.

```sh
uphill-swift start Reference.app --action 'Responsiveness / Search to results' \
  --match 'Quality / Ordered IDs' --tolerance-ms 5 --runs 12 --holdout rename
uphill-swift trial Index.app
uphill-swift trial IncrementalIndex.app
uphill-swift history
uphill-swift confirm 2
```

Only `start` takes measurement options. Choose `--device` there if needed. Supply the primary metric, a nonnegative tolerance in milliseconds and at least one distinct `--match` key. Use multiple keys if necessary. The default is 12 pairs per trial and another 12 for confirmation (6–30 allowed). The [paired comparison rules](#did-an-interaction-actually-get-faster) apply independently each time. A study does not correct for repeated studies or guarantee independent samples on one Mac.

### Define the action

Start timing before the first work the user waits for. Stop when the result they need is usable. If you also select a component with `--metric`, **both** the component and `--action` must beat the tolerance. For compatibility, `--metric` alone treats that measurement as the entire action. Uphill can't detect work outside all the clocks you provide.

In studies, every `Responsiveness` metric in `ms` with a target is also a guardrail. A candidate median above that target or a slower verdict for that clock blocks selection, even if a different clock got faster. A missing or changed interaction budget is invalid. Other diagnostics (such as display callback delay) remain advisory. Check them before accepting. A nonzero process exit, signal, timeout or unverifiable exit status invalidates a live probe even if the app printed valid JSON. Imported data does not prove a clean exit.

### Plan for noise

New studies run one extra pair (candidate then base) before measuring each stage. These first launches are saved as `warmup` in the recording and must pass correctness checks, but never vote. Use `--include-first` at start to omit the extra pair and include first launches in the decision. Neither mode flushes OS caches or simulates a fresh install. Existing studies without this setting keep their launch policy.

Each comparison reports median changes separately for base-first and candidate-first pairs. If they disagree, investigate order effects. At 8 pairs the two-sided rule needs 8 wins, at 12 it needs 10. More pairs don't always lower the required fraction.

Instead of `--runs`, supply `--calibrate-ms 16` if a 16 ms improvement is plausible and larger than your tolerance. Before seeing a candidate, Uphill runs 12 reference-versus-reference pairs. It rejects a directional verdict between identical builds. Otherwise it freezes a count for both stages and saves `calibration.json`. It never adds pairs after looking at the candidate.

The estimate is a planning heuristic, not a guarantee. For each order it shifts the observed differences by the expected saving, then estimates the chance of clearing the tolerance with one added win and loss. For even counts from 12 to 30 it models independent pairs, requires a strict majority in each order and enough total wins for the sign test, then squares the one-stage probability. It picks the first count reaching 80% or warns and uses the best estimate. This models the action clock only, not the chance that other checks pass. Six observations per order are noisy. Correlation, app state and a different confirmation case can change the result.

### Give confirmation a different case

Without `--holdout`, confirmation repeats the workload with fresh processes. With `--holdout rename`, both apps must handle `UPHILL_CASE=rename` and acknowledge the case. For example, edit a cached contact before searching:

```swift
if ProcessInfo.processInfo.environment["UPHILL_CASE"] == "rename" {
    contacts.rename(0, to: "Sam")
    trace.recordCase("rename")
}
trace.begin("Search to results")
let results = contacts.search("sam")
await showResultsAndWaitUntilReady(results)
trace.end("Search to results", budgetMS: 100)
trace.record(Metric("Quality", "Ordered IDs", results.map { Double($0.id) }, "id"))
```

Use integer IDs with magnitude below 9007199254740992. Larger IDs can collide as doubles and are rejected for matched `id` metrics. For large identifiers use the bytes of a deterministic digest of the output. Compare the actual result, not the input. Measure through the relevant UI update if that's what you intend to claim. A missing case marker, empty sample array, changed IDs or nonzero failure check invalidates the comparison. The [demo](Tests/Fixture/Fixture.swift) shows the same pattern with reordered data.

### Evidence and ownership

By default each command uses `.uphill/study`. Pass the same `--study DIRECTORY` to each command for a separate location. Start requires a new directory. The plan records the app, simulator ID, runtime, architecture, Xcode, metric, checks, tolerance, pair count, optional case and reference digest. The runner snapshots the reference and keeps provisional winners, so rebuilding in place is safe. Use ordinary simulator bundles without symlinks. Allow disk space for the snapshots.

Each numbered trial and the confirmation have separate directories. Inspect `entry.json` for build and plan digests, `pairs.json` for completed captures, and `result.json` for the decision. Valid comparisons also write the usual reports. An interrupted attempt may have no result. Only `confirmation/result.json` with `decision: accepted` is a confirmed win. Trial and confirmation exit 0 only when all gates pass, 2 for a slowdown or a missed interaction budget, 3 for insufficient evidence, and 1 for invalid or incomplete measurements. Read the study decision and gate reasons, not just a component's timing verdict. Check the exit status before reading results.

### Independent runner

Keep the optimizer on a separate machine or account. The evaluator owns the CLI, plan, fixtures, builds, simulator and study directory. It takes a proposed source change, not optimizer-supplied measurements or shell commands. Review the change and build it with the same trusted probe in a disposable build environment. Keep the study and evaluator credentials out of that build. Run a fixed command on the evaluator, for example:

```sh
uphill-swift trial /runner/incoming/Candidate.app --study /runner/private/search
```

Send back only the new trial’s `feedback.json`. It carries the trial number, plan and candidate digests, summary timings and eligibility, not identifiers from the workload, raw samples, failure messages, paths, or the holdout. An early setup failure may leave no feedback. Keep diagnostics private. Only the evaluator runs `confirm N`, using its saved snapshot. Don’t give an optimizer arbitrary access to the runner or let it replace the probe. The app can observe the case it runs and can misreport results, so independently check behavior when evaluating untrusted changes.

This is a local experiment log, not a sandbox. Digests catch accidental drift, but a writer with access to the files can rewrite the study. The case name is not secret. For independent evaluation, keep the harness and study on a trusted runner outside the optimizer’s writable checkout. Have the runner build the submitted code with the reviewed probe, expose only trial results and reserve confirmation for the reviewer. Archive the study privately; it includes binaries, identifiers and raw results. To compare future work to a confirmed build, start a new study with its saved `trial-N/Candidate.app`.

## Compare builds

### Did an interaction actually get faster?

Use two **simulator** benchmark builds of the same app with [UphillProbe](#custom-interactions). They must drive the same interaction themselves, report a single positive duration in milliseconds and exit. Start by comparing a build to itself to estimate noise.

```sh
uphill-swift --compare-probe Before.app --app After.app \
  --metric 'Responsiveness / Load trails' \
  --match 'Quality / Trail count' --tolerance-ms 10 --runs 12
```

The runner installs each build and starts a fresh process in alternating order (AB, BA, …). There are 8 pairs by default, 6–30 allowed. No unmeasured warmup. App data survives reinstalls: reset fixtures in your benchmark code. Use `--match` more than once to compare counts, ordered fingerprints or other invariants. Each matched metric’s unit and complete samples must agree within every pair. Missing primary or matched readings, changed primary budgets, inconsistent failure checks or nonzero `failures` invalidate the comparison (exit 1). A match is only as complete as the check you supply.

Pick the primary metric and the smallest worthwhile difference **before** running. The tolerance defaults to 0 ms. For a faster or slower verdict, the number of pairs beyond the tolerance in that direction must pass a two-sided sign test at 0.05, counting ties and small changes against the claim. The median change in **each** order must also clear the tolerance in that direction. If every difference falls inside the band, the verdict is within tolerance. Otherwise it's inconclusive. Same-device trials can be correlated. This is a decision aid, not proof about all users.

| Exit | Meaning |
| ---: | --- |
| 0 | Faster or within tolerance |
| 1 | Invalid comparison or collection failure |
| 2 | Slower |
| 3 | Inconclusive — inspect the pairs, don't treat this as a pass |

The verdict is about the chosen interaction only. A faster load can still miss its target or use more memory. The chart shows the median of paired changes. The measurement table subtracts per-build summaries; the two can differ.

### Replay measurements from a phone

```sh
uphill-swift --pairs .uphill/pairs.json --metric 'Responsiveness / Load trails' \
  --match 'Quality / Trail count' --tolerance-ms 10 --output .uphill/replay
```

`--compare-probe` saves the original pairs, so you can inspect another signal without reinstalling. You can also supply recordings from a signed **physical device** benchmark. The CLI does not sign or install on physical phones. Capture alternating runs on the same device, under the same conditions. Use the output of `Trace.finish()` for each side. The JSON object has `app`, `device` and `build` strings and a `pairs` array. Each entry contains `first` (alternating `"base"`, `"candidate"`, starting with base), `base` and `candidate` (arrays of [Metric](Sources/UphillProbe/Metric.swift)). Labels and run order are supplied by the recorder, not inferred. See the generated `.build/smoke/demo/pairs.json` after `make demo` for a complete example.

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

Each group score averages only metrics with budgets. The project score averages those groups equally. Runs with collection errors have no project score. Hitting a positive budget scores 90, and taking twice the budget scores 50. The exact limits decide whether the build passes, not the rounded scores.

With `--require-targets`, a missed budget exits with code 2. Collection errors, missing requested metrics, a check with no targets and unmatched budgeted baseline rows exit with code 1. In the default system suite, a gate also requires all four starter measurements. Missing startup data is a warning on an ordinary report, not a passing startup check.

The launch comparison is a separate mode. Don’t combine it with budgets, saved baselines, imported data or `--require-targets`.

## Custom interactions

See the [runnable SwiftUI example](Tests/Fixture/Fixture.swift) and its [comparison command](Tests/demo.sh). Use a benchmark-only build with deterministic local data. For example, record the row count before finishing with `trace?.record(Metric("Quality", "Trail count", Double(trails.count), "count"))`. Mark failed outcomes with unit `"failures"`, not a zero duration.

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
