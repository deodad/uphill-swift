---
name: uphill-swift
description: Find and verify iOS performance improvements using Uphill Swift, XCTest, Instruments and paired Swift probe measurements.
---

# Improve an iOS app

Choose one user-visible interaction and a correctness check. Optimize time to the state the user needs, not a proxy that can finish early. For example, opening a conversation ends when its last message is visible, not when the navigation call returns.

For a study, optimize the entire action, including work a change moves into preparation. If a separate evaluator runs the study, submit only implementation changes and read its trial feedback. Keep the evaluator, benchmark, fixtures, acceptance criteria and confirmation out of the optimization loop. For local work use `uphill-swift history` and `uphill-swift trial Candidate.app`. Nominate one provisional trial by number and build digest, including trade-offs. Only a fresh confirmation counts as a win.

Read the app’s build instructions, existing performance tests and `uphill.json`. Use a dedicated simulator with seeded data. If no config exists, `uphill-swift init` creates one; choose meaningful targets rather than copying current measurements. Run `uphill-swift check` to catch setup problems, then `uphill-swift --compact`. Inspect the full report and raw samples. Treat a missing measurement as unknown, and inspect any disagreement between launch orders before drawing a conclusion.

Choose the largest actionable gap that affects the interaction. Use Instruments or a narrow probe to locate the expensive operation. For a one-off comparison, keep the reference build, change one thing and test both behavior and cost. For repeated attempts, [start a study](Guide.md#verify-one-winner) before exploring. For timing comparisons decide the primary metric, sample count, threshold and invariant before measuring. Use two comparable Release simulator builds and the same benchmark instrumentation on both. The [guide](Guide.md) explains the commands.

```sh
uphill-swift --compare-probe Before.app --app After.app \
  --metric 'Responsiveness / Open' --match 'Quality / Ordered row IDs' \
  --runs 12 --tolerance-ms 5 --compact
```

Measure startup separately with `--compare-launch`. Compare exact byte and static-check changes against the reviewed baseline. Preserve budgets and accepted values unless the maintainer asks to change them.

Report the before and after medians, paired differences, how many pairs agreed, correctness checks and trade-offs. Separate simulator evidence from device evidence, callback delays from rendered hitches and local CPU savings from end-to-end time. If the interaction did not improve, say so. Don’t select a different metric after the run and present it as the primary result.
