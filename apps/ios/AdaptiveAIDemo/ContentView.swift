import AdaptiveCore
import AdaptiveRuntime
import SwiftUI

@MainActor @Observable
final class DemoModel {
    var input = DemoFixtures.input
    var privacy: PrivacyPolicy = .localOnly
    var mode: ExecutionMode = .auto
    var useCoreML = false
    let coreML = SimulatorRouter()
    var invalidLocal = false
    var offline = false
    var budgetBlocked = false
    var shortDeadline = false
    var result: AIResult?
    var running = false
    var stopping = false
    private var runtime: AdaptiveRuntime?
    private var requestID: UUID?
    private var task: Task<Void, Never>?

    func start() {
        guard !running && !stopping else { return }
        let runtime = DemoFixtures.runtime(invalidLocal: invalidLocal,
            environment: .init(networkAvailable: !offline, cloudBudgetAvailable: !budgetBlocked),
            router: useCoreML ? coreML : nil)
        let request = AIRequest(input: input, privacy: privacy, mode: mode,
                                deadlineMilliseconds: shortDeadline ? 100 : 30_000)
        self.runtime = runtime; requestID = request.id; running = true; result = nil
        task = Task {
            result = await runtime.run(request)
            running = false
            stopping = await runtime.isStopping
            while await runtime.isStopping {
                try? await Task.sleep(for: .milliseconds(50))
            }
            stopping = false
        }
    }
    func cancel() {
        guard let runtime, let requestID else { return }
        Task { await runtime.cancel(requestID: requestID) }
    }
    func revokeCloud() {
        guard let runtime, let requestID else { return }
        Task { await runtime.revokeCloudPermission(requestID: requestID) }
    }
    var traceJSON: String {
        guard let trace = result?.trace else { return "" }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? String(decoding: encoder.encode(trace), as: UTF8.self)) ?? ""
    }
}

struct ContentView: View {
    @State private var model = DemoModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("待办提取使用模拟 Provider", systemImage: "testtube.2")
                        .foregroundStyle(.orange).font(.headline)
                    Text("端侧与云端均在内存中模拟，无网络请求。输出是固定示例；修改文本可用于检查原文依据校验。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("会议文本") {
                    TextEditor(text: $model.input).frame(minHeight: 110)
                        .disabled(model.running || model.stopping)
                    Button("恢复示例") { model.input = DemoFixtures.input }
                        .disabled(model.running || model.stopping)
                }
                Section("权限与执行模式") {
                    if FileManager.default.fileExists(atPath: SimulatorRouter.directory.appendingPathComponent("Router.mlmodelc").path) {
                        Toggle("使用本机 Core ML 路由", isOn: $model.useCoreML)
                    }
                    Picker("隐私", selection: $model.privacy) {
                        Text("仅本地").tag(PrivacyPolicy.localOnly)
                        Text("允许云端").tag(PrivacyPolicy.cloudAllowed)
                    }
                    Picker("模式", selection: $model.mode) {
                        Text("自动").tag(ExecutionMode.auto)
                        Text("强制本地").tag(ExecutionMode.forceLocal)
                        Text("强制云端").tag(ExecutionMode.forceCloud)
                    }
                }.disabled(model.running || model.stopping)
                Section("故障注入") {
                    Toggle("本地返回无效 JSON", isOn: $model.invalidLocal)
                    Toggle("离线", isOn: $model.offline)
                    Toggle("阻止云预算", isOn: $model.budgetBlocked)
                    Toggle("100ms 总超时", isOn: $model.shortDeadline)
                }.disabled(model.running || model.stopping)
                Section {
                    if model.running {
                        ProgressView("处理中")
                        Button("取消", role: .destructive) { model.cancel() }
                        Button("撤销本次上云权限") { model.revokeCloud() }
                    } else if model.stopping {
                        ProgressView("正在停止模型工作线程")
                    } else {
                        Button("提取待办") { model.start() }.accessibilityIdentifier("run-extraction")
                    }
                }
                if let result = model.result {
                    Section("本次运行") {
                        LabeledContent("状态", value: result.trace.status.rawValue)
                        LabeledContent("原因", value: result.trace.reason?.rawValue ?? "校验通过")
                        if let decision = result.trace.decisions.first {
                            LabeledContent("路由类型", value: decision.routingKind?.rawValue ?? "—")
                            LabeledContent("选择", value: decision.selectedProvider ?? "—")
                        }
                        LabeledContent("尝试次数", value: String(result.trace.attempts.count))
                        LabeledContent("总耗时", value: "\(Int(result.trace.durationMilliseconds)) ms")
                        ForEach(result.trace.attempts, id: \.id) { attempt in
                            VStack(alignment: .leading) {
                                Text(attempt.providerID).font(.headline)
                                Text("\(attempt.location.rawValue) · \(attempt.outcome) · \(Int(attempt.durationMilliseconds)) ms")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let extraction = result.extraction {
                        Section("待办事项") {
                            if extraction.items.isEmpty { Text("未提取到待办") }
                            ForEach(Array(extraction.items.enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.action).font(.headline)
                                    Text("负责人：\(item.owner ?? "未指定") · 时间：\(item.dueText ?? "未指定")")
                                    Text(item.evidence).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text("校验仅覆盖结构与原文依据，语义正确性仍需复核。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        ShareLink("导出本地 Trace（不含正文）", item: model.traceJSON)
                        DisclosureGroup("查看决策与运行记录") {
                            Text(model.traceJSON).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("AdaptiveAI")
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { model.cancel() }
            }
        }
    }
}
