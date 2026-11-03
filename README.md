# AdaptiveAI

端云自适应 AI Runtime，用于开源作品与工程能力展示。

首版以 iOS 为起点，根据隐私策略、任务特征、模型可用性和设备状态选择端侧或云端执行，支持结果校验、受限升级与运行记录。

当前已实现 **Runtime 骨架＋FakeProvider＋iOS Demo**。端侧与云端都在内存中模拟，不产生网络请求；尚未接入真实模型，不能据此判断质量、费用或真机性能。

## 运行

需要 Swift 6 / Xcode 16 或更新版本；Demo 的最低部署版本是 iOS 17，核心包也可在 macOS 14 或更新版本运行。当前验证环境见 [环境清单](docs/environment-manifest.json)。

在仓库根目录执行：

```sh
swift test --package-path packages/AdaptiveAI
python3 eval/check_dataset.py
swift run --package-path packages/AdaptiveAI adaptive-demo
swift run --package-path packages/AdaptiveAI adaptive-demo --cloud-allowed --invalid-local
```

最后一条演示“本地校验失败 → 模拟云端成功”，最多两次尝试。CLI 输出单行 JSON Trace，不含输入正文和提取结果。增加 `--force-cloud` 可检查手动模式；不加 `--cloud-allowed` 时，强制云端会被隐私规则阻止。

打开 [iOS 工程](apps/ios/AdaptiveAIDemo.xcodeproj)，选择 `AdaptiveAIDemo` Scheme 和 iPhone 模拟器运行。真机运行需自行设置 Signing Team；当前只有模拟器验证证据。

Demo 支持示例文本、隐私设置、三种执行模式、无效 JSON/离线/预算/超时注入、取消、权限撤销，以及本地 Trace 导出。FakeProvider 固定返回示例，不会根据任意文本做推理；更改输入后可能触发依据校验失败。

## 已实现的边界

- 手动和自动模式都经过权限、可用性、容量、资源、网络与预算准入检查。
- 自动模式的本地无效输出可升级云端一次；强制模式不切换 Provider，Provider 异常不自动重试。
- 初始化和生成共用总截止时间；取消/超时只产生一个终态，迟到结果不再发布或触发升级。
- Provider 停止前拒绝新请求；无法立即停止时显示“正在停止”。
- 严格解码、依据原文和字段原文检查；通过校验仍需评测语义正确性。
- 费用与 token 未知时为 `null`，默认 Trace 不含输入、输出和上游错误正文。

当前长度规则与 4096 字符安全边界仅用于模拟，未经过模型校准；预算开关只是准入信号，真实网关的并发资金预留尚未实现。当前 Provider 使用一次性结构化返回；token 流式事件是后续工作。

## 项目文档

- [详细计划与实施方案](docs/AdaptiveAI-详细计划与实施方案.md)
- [前两周执行清单](docs/AdaptiveAI-前两周执行清单.md)
- [任务与协议](docs/task-spec.md)
- [当前实施记录与验证结果](docs/implementation-status.md)
- [Provider 与状态机设计决策](docs/adr/0001-runtime-foundation.md)
- [20 条合成样本草稿](eval/datasets/seed-20.jsonl)

## 首个里程碑

下一步确认目标 iPhone/iOS、唯一端侧模型路线、云供应商与费用上限；复核合成标注后，在真机端侧与云端分别运行相同样本。首轮真实模型对照报告仍待完成。
