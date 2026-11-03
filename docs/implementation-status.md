# 初步实施记录

日期：2026-10-24。阶段：任务 A（Runtime 骨架）＋D1 协议与数据准备。

## 已交付

| 产物 | 实际状态 |
|---|---|
| Swift Package | Core、Routing、Verification、Runtime、FakeProvider、CLI；无第三方包依赖 |
| 请求控制 | 隐私冲突、容量、资源、网络、预算准入，最新权限重检 |
| 执行控制 | 单请求串行、最多本地一次＋云一次、单调总 deadline、取消、唯一终态、迟到输出丢弃 |
| 停止隔离 | Provider 不响应取消时先交付终态，但在旧 worker 退出前拒绝新请求 |
| 校验与记录 | 严格结构、原文依据、字段依据；Trace 不含正文，未知用量为 null |
| iOS Demo | 本地/云端/自动、故障开关、取消、权限撤销、结果来源和 Trace 导出；全部为模拟 |
| 协议与样本 | JSON Schema、10 条跨语言契约样例、20 条合成标注草稿、离线检查器 |

## 已运行的检查

- `swift test --package-path packages/AdaptiveAI --scratch-path /private/tmp/adaptiveai-build`：14 个 Swift Testing 测试通过，含参数化权限/约束场景。XCTest 外层显示 0 项，真正执行的测试见其后的 Swift Testing 输出，不能将外层 0 项当成没有运行测试。
- `python3 eval/check_dataset.py`：10 条契约、20 条草稿、分组一致性检查通过；Swift 也读取同一份契约和数据。
- `xcodebuild -project apps/ios/AdaptiveAIDemo.xcodeproj -scheme AdaptiveAIDemo -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/adaptiveai-ios-build CODE_SIGNING_ALLOWED=NO build`：构建成功，未验证真机签名。
- 已安装并启动到 iPhone 18 Pro / iOS 27.0 模拟器，截图检查了初始页面的模拟模式说明、输入、权限与故障开关。当前环境未找到 Simulator GUI 应用，未完成桌面窗口中的按钮交互检查；不把截图检查算作 UI 端到端测试。
- CLI 六场景冒烟通过：本地成功、无效本地升级、隐私冲突、仅本地无效输出、离线强制云端、总超时。原始元数据见 [fake-smoke.jsonl](../eval/reports/fake-smoke.jsonl)。该文件每行是 `{scenario, trace}`；CLI 本身每行直接输出 Trace。

首次沙箱内 SwiftPM 编译因用户缓存目录权限失败；经授权运行后通过。首次模拟器清单查询因服务访问限制失败；经授权查询取得 iOS 27.0 模拟器目标。两者均不作为源代码失败或模型不可用证据。

## 与原计划的完成边界

- D1：任务协议、Schema、环境软件版本和 20 条标注草稿已准备；目标手机、实际模型、费用预算、人工复核未完成，D1 不整体打勾。
- 任务 A：Runtime 与最小 Demo 已落地，关键策略测试已通过。
- D2–D5：仅已建立 FakeProvider 接口和演示基础；真实端侧、网关/云模型、token 流式输出、手机生命周期与资源回收实测尚未验收。
- D6–D10：当前只有数据起点与协议检查；没有 100 条冻结 Pilot、语义评分器、三策略真实对照报告或收益结论。

## 继续实施顺序

1. 确认目标 iPhone/iOS；在该真机检查 Apple 系统模型可用性，若不可用再限定时间验证唯一替代路线。当前环境清单里的真机与模型字段保留 null。
2. 人工逐条复核 20 条合成草稿，补行动别名与歧义规则，再冻结任务/Prompt/Schema。不得把 FakeProvider 固定输出或自动结构检查当成金标复核。
3. 确认一个可访问的云供应商、实际模型 ID 和实验费用上限；实施网关、预算原子预留及真实 CloudProvider，密钥只从网关环境读取。
4. 用同一批允许上云的样本分别运行真机端侧与云端，记录实际模型、冷/热启动、完整耗时、失败、真实 token/费用来源。
5. 补 token 流、故障分类、资源停止证据，依据开发集校准策略，再扩展至 100 条 Pilot 和评分报告。

源码未设置开源许可证、未创建提交、未关联远程或发布。此阶段不作成本节省、质量达标或真机兼容性声明。
