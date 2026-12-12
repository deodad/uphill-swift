---
name: uphill-swift
description: Find and verify iOS performance improvements using Uphill Swift, XCTest, Instruments and paired Swift probe measurements.
---

# Improve an iOS app

Choose one user-visible interaction and a correctness check. Optimize time to the state the user needs, not a proxy that can finish early. For example, opening a conversation ends when its last message is visible, not when the navigation call returns.

If a study already exists, read `uphill-swift history` first. Its workload and correctness checks are the acceptance criteria. Try Release builds with `uphill-swift trial Candidate.app`. Recommend one provisional winner by number, including costs that got worse. Leave the one fresh confirmation to the evaluator unless asked to run it. Only a confirmed win counts. If no build qualifies, say so.

Read the app’s build instructions, existing performance tests and `uphill.json`. Use a dedicated simulator with seeded data. If no config exists, `uphill-swift init` creates one; choose meaningful targets rather than copying current measurements. Run `uphill-swift check` to catch setup problems, then `uphill-swift --compact`. Inspect the full report and raw samples. Treat a missing measurement as unknown, and a mixed result as a reason to repeat.

Choose the largest actionable gap that affects the interaction. Use Instruments or a narrow probe to locate the expensive operation. For a one-off comparison, keep the reference build, change one thing and test both behavior and cost. For repeated attempts, [start a study](Guide.md#verify-one-winner) before exploring. For timing comparisons decide the primary metric, sample count, threshold and invariant before measuring. Use two comparable Release simulator builds and the same benchmark instrumentation on both. The [guide](Guide.md) explains the commands.

```sh
uphill-swift --compare-probe Before.app --app After.app \
  --metric 'Responsiveness / Open' --match 'Quality / Ordered row IDs' \
  --runs 12 --tolerance-ms 5 --compact
```

Measure startup separately with `--compare-launch`. Compare exact byte and static-check changes against the reviewed baseline. Preserve budgets and accepted values unless the maintainer asks to change them.

Report the before and after medians, paired differences, how many pairs agreed, correctness checks and trade-offs. Separate simulator evidence from device evidence, callback delays from rendered hitches and local CPU savings from end-to-end time. If the interaction did not improve, say so. Don’t select a different metric after the run and present it as the primary result.
