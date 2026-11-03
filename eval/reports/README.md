# 骨架验证证据

`fake-smoke.jsonl` 是 2026-10-24 本机 CLI 六场景运行的元数据，每行 `{scenario, trace}`。`executionKind` 为 `fake`；所有本地与云尝试均为内存模拟。耗时是模拟器以外的 Mac CLI 人工延迟，不是手机或模型延迟。

| scenario | adaptive-demo 参数 | 状态 | 尝试位置 |
|---|---|---|---|
| local_success | 无 | completed | local |
| upgrade | `--cloud-allowed --invalid-local` | completed | local, cloud |
| privacy_conflict | `--force-cloud` | unavailable | 无 |
| local_only_invalid | `--invalid-local` | failed | local |
| offline | `--cloud-allowed --force-cloud --offline` | unavailable | 无 |
| timeout | `--timeout` | timed_out | local |

复现方式：仓库根目录运行 `swift run --package-path packages/AdaptiveAI adaptive-demo` 并追加相应参数。每次 UUID/时间都会变化，比较状态、原因与尝试位置。金额和 token 为 null；不能由此推导真实费用为零、模型质量或路由收益。

真实模型报告待目标真机、模型与云费用配置确认后另建；不得覆盖此模拟证据后声称它是真机测量。
