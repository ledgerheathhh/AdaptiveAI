# AdaptiveAI

An adaptive on-device and cloud AI runtime, built as an open-source portfolio project to demonstrate AI and native app engineering.

Starting with iOS, AdaptiveAI selects on-device or cloud execution based on privacy policies, task characteristics, model availability, and device conditions. It supports output verification, bounded escalation, and execution traces.

**Current stage:** The Swift runtime supports asynchronous routing. The Mac CLI can run the pinned Laya decision model locally. The iOS demo uses the rule router, and both task providers still return simulated results.

## Quick start

Requires Swift 6 / Xcode 16 or later. The demo targets iOS 17 or later; the core package also supports macOS 14 or later. See the [environment manifest](docs/environment-manifest.json) for the environment used for verification.

Run these commands from the repository root:

```sh
swift test --package-path packages/AdaptiveAI
python3 eval/check_dataset.py
swift run --package-path packages/AdaptiveAI adaptive-demo
swift run --package-path packages/AdaptiveAI adaptive-demo --cloud-allowed --invalid-local
```

The last command demonstrates a local verification failure followed by a successful simulated cloud attempt, with at most two attempts in total. The CLI prints a single-line JSON trace without the input text or extracted content. Add `--force-cloud` to exercise manual cloud selection; without `--cloud-allowed`, the privacy policy blocks it.

To exercise the real decision model on a Mac, prepare the Python environment and weights using the [CPU probe instructions](docs/router-spike.md), then run this command from the repository root:

```sh
swift run --package-path packages/AdaptiveAI adaptive-demo --laya --cloud-allowed
```

The trace identifies the router artifact, routing kind, and elapsed routing time. A `learned` decision comes from the local Laya process. If model loading fails, the trace records `fallback` and the reason before attempting an eligible simulated cloud provider. Forced and single-candidate requests skip model loading.

Open the [iOS project](apps/ios/AdaptiveAIDemo.xcodeproj), select the `AdaptiveAIDemo` scheme, and run it on an iPhone simulator. Set your signing team before running on a physical device. Current iOS verification covers simulator builds and launch only.

The demo includes sample text, privacy settings, three execution modes, fault injection for invalid JSON, offline conditions, budget blocking, and timeouts, plus cancellation, consent revocation, and local trace export. FakeProvider returns a fixed example rather than performing inference on arbitrary text; editing the input may cause evidence verification to fail.

## Implemented safeguards

- Both manual and automatic modes enforce privacy, availability, input capacity, resource, network, and budget admission checks.
- In automatic mode, invalid local output can escalate to cloud once. Forced modes never switch providers, and provider errors are not retried automatically.
- Routing, preparation, and generation share one end-to-end deadline. Cancellation and timeout produce a single terminal result; late outputs cannot overwrite it or trigger escalation.
- New requests wait for admission until the previous worker exits; requests received during cleanup return `busy`. The UI shows a stopping state when the worker cannot stop immediately.
- Strict decoding checks output structure, verbatim evidence, and field grounding. Passing verification still requires separate evaluation of semantic correctness.
- Unknown cost and token usage remain `null`. Default traces omit input text, generated content, and upstream error messages.

The current length rule and 4,096-character safety limit are simulation settings that have not been calibrated against a real model. The budget switch is only an admission signal; atomic budget reservations in a real gateway are not implemented. Providers currently return a complete structured response; token streaming is planned.

## Documentation

The detailed project documents and sample annotations are currently in Chinese.

- [Learned routing implementation plan](docs/learned-routing-implementation-plan.md)
- [Learned routing first sprint checklist](docs/learned-routing-first-sprint.md)
- [Offline Laya CPU probe, measured results, and reproduction steps](docs/router-spike.md)
- [Implementation plan](docs/AdaptiveAI-%E8%AF%A6%E7%BB%86%E8%AE%A1%E5%88%92%E4%B8%8E%E5%AE%9E%E6%96%BD%E6%96%B9%E6%A1%88.md)
- [First two weeks checklist](docs/AdaptiveAI-%E5%89%8D%E4%B8%A4%E5%91%A8%E6%89%A7%E8%A1%8C%E6%B8%85%E5%8D%95.md)
- [Task specification and output contract](docs/task-spec.md)
- [Implementation status and verification results](docs/implementation-status.md)
- [Provider and state machine design decisions](docs/adr/0001-runtime-foundation.md)
- [20 synthetic sample drafts](eval/datasets/seed-20.jsonl)

## Next milestone

Validate local router deployment on an iPhone. Confirm the target device, select one local task model and one cloud provider, and set an API spending limit. Collect paired task results, calibrate routing decisions, and validate the router on a physical device. See the learned routing plan and first sprint checklist above for milestones and acceptance criteria.
