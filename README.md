<p align="center">
  <img src=".github/mark.svg" width="76" alt="">
</p>

<h1 align="center">Uphill Swift</h1>

<p align="center">
  Try changes to your iOS app. Verify the winner on fresh measurements.
</p>

<p align="center">
  <a href="#try-it-without-an-app">Demo</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#verify-a-winner">Verify a winner</a> ·
  <a href="Guide.md">Guide</a> ·
  <a href="SKILL.md">Agent skill</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/report-dark.png">
  <img width="100%" src=".github/report-light.png" alt="Six alternating pairs on an iPhone simulator. Loading 40 trails fell from 366 to 86 milliseconds.">
</picture>

*The included SwiftUI demo compares two builds that load the same 40 trails. The base has an intentional delay.*

## Try it without an app

On a Mac with Xcode 26+ and a dedicated iPhone simulator:

```sh
git clone https://github.com/deodad/uphill-swift.git
cd uphill-swift
make demo
open .build/smoke/demo/report.html
```

The [SwiftUI example](Tests/Fixture/Fixture.swift) loads 40 trails. One build waits 350 ms, the other 80 ms. The command alternates the builds for six pairs, checks that both produced 40 trails and shows each difference. The delay is deliberate. This tests the measurement, not how fast your app should be.

For a working app without an artificial delay, try [Ramble](Examples/Ramble), a SwiftUI feed with local posts, search, replies and artwork.

## Quick start

Use a Mac with Xcode 26 or later, an iPhone simulator and a test account. **Use a dedicated simulator.** Installing an app can replace an existing build with the same bundle ID.

From your iOS app’s directory:

```sh
git clone https://github.com/deodad/uphill-swift.git "$HOME/uphill-swift"
make -C "$HOME/uphill-swift" install
export PATH="$HOME/.local/bin:$PATH"

uphill-swift init       # Write an optional uphill.json, never overwrite one
uphill-swift check      # Verify the setup with one sample
uphill-swift --compact  # Measure and rank the gaps
open .uphill/report.html
```

The install step builds the release CLI and copies its XCTest resource bundle alongside it. Keep both together. Set `PREFIX` to change the install location. To run without installing, use `swift run --package-path "$HOME/uphill-swift" uphill-swift` instead.

You can skip setup and just run `uphill-swift`. It builds Release, installs the app and runs a temporary XCTest suite. No third-party SDK, hosted service, Python or changes to your app are required for these checks.

Each run writes a self-contained HTML report, a Markdown summary for CI and JSON with samples under `.uphill/`. Ignore this directory in Git. Logs, measurements and reports may contain local paths or app data. Review them before sharing.

## What to improve

Set targets for the work someone waits for. Uphill Swift scores each group, then ranks fixes by how many project points reaching each target would recover. A missed budget and a regression are different: a build can get faster and still be too slow.

| Question | Start here |
| --- | --- |
| What happens on launch and resume? | `uphill-swift` runs XCTest, audits the first screen and measures the simulator bundle. [What each clock measures](Guide.md#what-counts-as-launch) |
| Can people scroll the feed smoothly? | `uphill-swift --ready inbox --scroll feed` uses accessibility identifiers. XCTest reports hitch and resource metrics where available. |
| What changed on a physical phone? | [Replay paired probe recordings](Guide.md#replay-measurements-from-a-phone), import a device `.xcresult` or read a MetricKit export. |
| How do we keep a win? | [Commit project budgets and exact baselines](Guide.md#keep-exact-changes-reviewable). Use paired runs for timings, not a frozen stopwatch reading. |

## Verify a winner

If you try enough changes, one can look faster by luck. A **study** separates exploring changes from accepting one. You define what must stay true. A person or an agent can try as many implementations as needed. Only one gets a fresh confirmation.

With two [instrumented simulator builds](Guide.md#custom-interactions):

```sh
uphill-swift start Before.app --action 'Responsiveness / Search to results' \
  --match 'Quality / Ordered IDs' --tolerance-ms 5
uphill-swift trial After.app   # Repeat with other builds
uphill-swift history           # Inspect the numbered trials
uphill-swift confirm 1         # Choose once, then the study closes
```

Measure the **whole action**, including setup. If there’s a smaller operation you also want to improve, add `--metric 'Responsiveness / Filter'`. Both must get faster. A faster filter cannot offset slower results. [Choose the sample count from reference noise](Guide.md#plan-for-noise) with `--calibrate-ms`.

A trial win is provisional. Confirmation reinstalls the saved builds, collects new pairs and checks the results again. A faster search that returns the wrong contacts fails the ID check, even if the count is correct. Add `--holdout rename` at the start to [exercise a separate case](Guide.md#verify-one-winner) during confirmation.

Try `make study` in this checkout for a complete study using the bundled app. The demo reorders the trails for confirmation. Run `make guardrails` to see a misleading speedup and a failed process rejected.

## Compare builds

For startup, run `uphill-swift --compare-launch Before.app --app After.app`. For an interaction, add [UphillProbe to your benchmark target](Guide.md#custom-interactions). Have each build perform the action, report its duration and check the result.

```sh
uphill-swift --compare-probe Before.app --app After.app \
  --metric 'Responsiveness / Load trails' \
  --match 'Quality / Trail count' --tolerance-ms 10 --runs 12
```

Both must be simulator apps with the same bundle ID. Choose the smallest meaningful change first. The runner alternates install order and checks that each pair did the same work. It reports **faster**, **slower**, **within tolerance** or **inconclusive**. An invalid comparison gets no verdict. [Decision rules and exit codes](Guide.md#did-an-interaction-actually-get-faster)

For independent evaluation, keep the study on a [separate runner](Guide.md#independent-runner). Return just the trial’s `feedback.json` to the optimizer.

For an agent: “Read [SKILL.md](SKILL.md), optimize the interaction in this study, and nominate a trial. Leave confirmation to me.”

## Development

- `make check` runs the Swift tests, builds and installs into a scratch prefix, then verifies the CLI exit codes from outside the checkout.
- `make smoke` also builds a tiny SwiftUI fixture, exercises XCTest on a simulator and checks that three pairs detect a one-second startup delay. Run on an idle Mac with a dedicated iPhone simulator booted. Reports are in `.build/smoke/`.
- To build your own Mac runner, depend on **UphillSwift** and pass an app with custom scenarios to `Uphill.run`.

---

Uphill Swift is an independent Swift package inspired by [Uphill](https://github.com/wevm/uphill) from [wevm](https://github.com/wevm).
