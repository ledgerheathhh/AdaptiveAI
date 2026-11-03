# ADR 0001：先交付可确定验证的 Runtime 骨架

日期：2026-10-24。状态：已实施；真实 Provider 待选型。

采用独立 Swift Package，分为 AdaptiveCore、AdaptiveRouting、AdaptiveVerification、AdaptiveRuntime。依赖方向由 Runtime 指向其余模块；核心类型无 UI、网关或供应商依赖。CLI 和 iOS Demo 共用同一 Runtime。

Runtime actor 管理一个活动请求。只支持一个 local 与一个 cloud Provider；模型串行执行。自动路由先检查硬约束，再按未校准的 800 字符规则选择。超过长度偏好仍不绕过隐私；没有合法候选就返回不可用。该规则没有实测效果声明。

Provider 初版以 `availability / prepare / generate / cancel` 表达生命周期，`generate` 一次性返回最终 JSON 和用量。未接入 delta 流、下载、模型释放和真实网络。这是第一阶段的明确缩减，流式能力需接入真实 Provider 后补接口与时序测试，不视为 D5 全部验收完成。

本地输出未通过可验证条件时，auto 模式最多升级一次；force_local/force_cloud 均不跨 Provider。Provider 抛错直接失败，不隐藏重试。未来若要把可恢复本地错误加入升级，应增加错误分类和相应测试。

每次请求创建独立内部 token，与对外 request ID 分离。准备/生成前检查最新环境和权限；撤销权限对当前请求生效且不可重新授予。取消与超时在 actor 中封闭终态；使用单调时钟覆盖准备、生成和校验，总超时不因升级重置。

工作任务和 watchdog 使用不相互等待的 Task：即使 Provider 忽略取消，也能及时交付终态。Runtime 继续保留占用状态，直到旧工作任务实际退出，避免新请求与旧模型重叠。若 Provider 永不返回，这个 Runtime 将一直拒绝新请求；真实适配器必须证明停止和资源回收，而不是只修改 UI。Demo 在停止期间锁定开始按钮，并在进入非活动场景时取消。

权限允许的 Provider availability 应仅检查本地缓存状态。尚未执行的云请求会在准备之后重新准入；已经发送的数据无法撤回。默认 Trace 只含随机标识、枚举原因、决策、阶段时间、尝试和用量，不含原文、结果、异常描述或原文哈希。业务结果仅在内存 UI 展示；CLI 仅导出元数据。

FakeProvider 不执行模型或网络，`fake-cloud` 同样是内存实现。生成次数断言证明 Runtime 是否调用了云适配器边界，不代表已做真实网络抓包。费用与 token 均未知，不填零。预算布尔信号仅用于准入测试，实际限额必须由网关原子预留。
