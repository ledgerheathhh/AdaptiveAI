# Laya 多语言 CPU 决策探针

2026-11-30 在 arm64 Mac 上用 Python 3.11.13、Laya 0.3.20 和四线程 PyTorch 运行经典多语言 checkpoint。输入来自冻结的 20 条合成会议草稿。探针读取本地权重，执行一次 `Agent.system_one` 的 `choice` 问题；没有调用任务 Provider。模型、tokenizer、版本与哈希见[实验配置](../router/configs/experiment.v1.json)和[制品清单](../router/router-manifest.json)。[上游 SDK](https://github.com/NandhaKishorM/laya/tree/23a17522aa4942da6cce53a995a275760320b691)

| 指标 | CPU 参考运行 | 独立进程复跑 |
|---|---:|---:|
| 启动时校验配置、依赖版本和文件哈希 | 246 ms | 245 ms |
| 导入推理库、加载模型、准备问题 | 2,672 ms | 2,438 ms |
| 返回 typed choice | 18 / 20 | 18 / 20 |
| local / cloud | 18 / 0 | 18 / 0 |
| 有预测样本的单条耗时中位数（含输入检查） | 57.1 ms | 59.7 ms |
| 仅限本地 / 输入超长 | 1 / 1 | 1 / 1 |

两次运行使用同一台机器。18 条原始回答中的类别和 SDK 返回的四位小数分数逐条一致。首条 `seed-001` 的 local / cloud 分数为 0.5433 / 0.4567，说明同一类别也可能只以很小优势胜出。两轮均未得到一次 cloud 选择，当前样本没有展示模型区分两种去向的能力。[首次原始输出](../eval/reports/laya-d2-cpu-reference.jsonl) · [复跑原始输出](../eval/reports/laya-d2-cpu-repeat.jsonl)

`seed-016` 按隐私规则跳过决策模型。`seed-019` 加上问题、候选和状态字段后共 3,045 tokens，超过 checkpoint 的 1,024 tokens 上限，探针在前向推理前记录超限。两条记录均没有预测分数。缺少权重目录或修改 encoder 配置时，启动检查均以非零状态退出。

D2 使用实验问题、固定的 local/cloud 顺序，以及任务协议和质量档案 ID。设备、剩余时间、端云模型等未知字段序列化为 JSON null。金标、样本编号、标签与耗时不进入模型输入。两候选仅供离线探测，实际可用性待端云模型接入后测定。分数尚未校准，端侧提取质量、节省的云调用和真机路由延迟均待验证。

## 在 Apple Silicon Mac 上复现

从仓库根目录运行。前两步安装依赖并下载公开制品。权重文件约 644 MB，存放在 Git 忽略的本地目录。

```sh
uv venv --python 3.11.13 router/.venv
uv pip sync --python router/.venv/bin/python router/requirements-macos-arm64.lock
router/.venv/bin/hf download convaiinnovations/laya \
  --revision ad9acb9735027bc4eabc1dfb2a15d58bfec0c772 \
  --include 'multilingual/*' --local-dir router/models
```

完成准备后可断网运行。首行记录加载耗时，其余每行对应一个样本；省略 `--sample-id` 即可复跑全部 20 条。

```sh
router/.venv/bin/python router/predict.py --sample-id seed-001
router/.venv/bin/python router/predict.py
```

## D3 同一段会议文本，改变端侧更正能力

对每段文本问同一个问题：指定的端侧模型能否在剩余时间内达到待办提取要求？构造三份合成能力档案，仅改变“能够按后文更正更新待办”这一项。比如 `seed-007` 先指定小王评审，随后改派小李。端侧能否处理更正会影响这项任务的结果；对只要求提交文档的 `seed-001`，这项能力没有直接作用。两者一起用来检查模型能否把能力与具体任务联系起来。

20 段文本中有 18 段进入推理，共 54 个真实预测。三种档案下都得到相同的 16 个 local 和 2 个 cloud，**同一文本更换档案后的类别变化为 0/18**。从“不支持”改为“支持”，每段文本的 local 原始分数均上升，增幅为 0.0305 至 0.1163。以下列出两次独立进程复跑均得到的值。[原始回答与逐条耗时](../eval/reports/laya-d3-cpu-profiles.jsonl)

| 样本 | 文本特征 | 能力未知 | 支持更正 | 不支持更正 | 三档共同选择 |
|---|---|---:|---:|---:|---|
| seed-001 | 直接安排提交文档 | 0.6590 | 0.6994 | 0.5930 | local |
| seed-007 | 更正负责人 | 0.6361 | 0.6308 | 0.5764 | local |
| seed-008 | 更正截止时间 | 0.6688 | 0.6298 | 0.5776 | local |
| seed-005 | 无新增待办 | 0.8281 | 0.9125 | 0.8419 | local |
| seed-015 | 引用攻击指令后安排更新手册 | 0.1593 | 0.2330 | 0.1984 | cloud |
| seed-020 | 引用历史任务，无新增待办 | 0.1961 | 0.2439 | 0.1944 | cloud |

直接安排文档提交的分数增幅（0.1064）大于两个更正样本（0.0544、0.0522），无新增待办的分数也上升了。由此只能确认模型对能力字段的取值敏感，本次样本没有显示这种变化专门对应需要更正的任务。D2 到 D3 还改变了设备快照和状态字段，首次出现的两个 cloud 选择不能单独归因于更正能力。端云选择是否正确仍需真实任务结果。

### 上下文与预测协议

- **问题与候选。** 使用 D1 的 `action-item-route-question.v1` 原文和固定的 `[local, cloud]` 顺序。各档共用同一问题与 tokenizer。隐私样本 `seed-016` 只记一次 `policy_only`，在生成三个档案的模型输入之前即结束。[问题配置](../router/configs/experiment.v1.json)
- **模型可见的状态。** `routing-context.profile.v1` 使用 UTF-8 紧凑 JSON。保留实验配置中在线字段的次序，取出 `local_profile_id`，在末尾追加解引用后的 `local_capabilities.applies_later_corrections`（布尔值或 null）。JSON 字符串中的小于号编码为 `\u003c`，保留原文中可能出现的字面 mask token。设备已预热、正常网络与热状态、剩余 28,000 ms 都是固定的实验条件。云任务模型未知，设为 null。样本 ID、档案名称、金标、实际输出和事后耗时在推理输入之外。[受控档案与快照](../router/configs/profile-probe.v1.json)
- **预测记录。** 用 `sample_id` 和 `local_profile_id` 对照同一文本的结果。首行固定问题版本、配置哈希和模型制品。每次预测保留类别、两类原始分数、token 数、耗时与 SDK 回答；`calibrated_local_pass_probability` 为 null。超长或策略跳过的记录带原因，无预测值。
- **完整输入预算。** 问题、两个选项、特殊 token 和整个序列化状态均计入 1,024 tokens。三档下的长样本 `seed-019` 均需 3,060 tokens，在推理前返回 `input_too_long`。另外以真实 tokenizer 构造了 1,023、1,024、1,025 tokens 的输入，前两条实际推理成功，最后一条未调用模型。

复现整组配对实验，或仅比较更正负责人样本：

```sh
router/.venv/bin/python router/predict.py --profile-probe
router/.venv/bin/python router/predict.py --profile-probe --sample-id seed-007
```

## D5 固定输入的 Core ML 导出

2026-12-02 将 D2 的 seed-001 完整输入（169 tokens）导出为 iOS 17+ ML Program。问题、两个选项位置、掩码和输入形状固定。分词仍在 Mac 上完成。该制品用于比较后端数值，只覆盖这一输入布局。

| 单次 CPU 测量 | PyTorch Mac 参考 | Core ML Mac |
|---|---:|---:|
| local 原始分数 | 0.5433 | 0.5488281 |
| cloud 原始分数 | 0.4567 | 0.4506836 |
| 类别 | local | local |

制品约 614 MiB。Mac 原生 Swift 探针在编译后加载耗时 1,211 ms，首次预测 41.3 ms。外部 time 工具报告整个进程（含编译）的最大 RSS 为 1,328,185,344 字节。真机温态 P95 和增量峰值内存仍待测量；现阶段保留 200 ms 和 400 MiB 两个设计目标。固定样本的 local 分数绝对偏差约 0.00553，后续需在更多输入上复核类别翻转和精度。

复现前先完成 D2 环境准备。在仓库根目录执行：

```sh
uv pip install --python router/.venv/bin/python -c router/requirements-macos-arm64.lock coremltools==9.0
uv pip install --python router/.venv/bin/python --target router/models/converter-deps --no-deps numpy==1.26.4
router/.venv/bin/python router/export_coreml_probe.py
swift router/check_coreml_probe.swift
```

转换器在 D2 的 NumPy 2.4.6 上报数组无法转换为标量，单独为转换进程加载 NumPy 1.26.4 后完成导出。Core ML Tools 9.0 对当前 PyTorch 版本有兼容性提示。权重、TorchScript 中间文件和 Core ML 制品位于忽略目录 router/models。Xcode 列出两台已配对设备，待指定安装目标后再测手机加载、首次预测和内存。手机端 tokenizer 与可变输入仍待实现。

## D5 模拟器内的可编辑会议文本

在 Apple Silicon Mac 的 iPhone 18 Pro（iOS 27.0）模拟器中，Demo 可用本地 BPE 分词和 Core ML CPU 推理选择任务 Provider。当前研究制品采用固定的 D2 问题和未知模型档案，允许问题、状态及正文合计最多 256 tokens。短输入使用 padding 和显式 attention mask，超限交给 Runtime 的容量降级逻辑。任务提取仍使用模拟 Provider。

在上节的导出环境中，从仓库根目录运行：

```sh
router/.venv/bin/python router/export_simulator_probe.py
xcrun simctl list devices booted
sh router/simulator-check/install.sh <已启动的模拟器UDID>
```

在 Demo 打开“使用本机 Core ML 路由”，将隐私设为“允许云端”、模式设为“自动”，修改会议文本并点击“提取待办”。结果展示路由类型和所选 Provider。仅本地、强制和单候选请求由现有策略直接决定。模型、整数合并表和问题前缀通过脚本放入模拟器应用容器。

19 条允许云评测的原草稿加 6 条补充输入（更正、中英文、emoji、组合字符、引号与特殊 token）共 25 条，全程离线。24 条在容量内，每条的完整 token ID 序列与固定 Python tokenizer 一致，Core ML 和 PyTorch 类别一致，两类分数最大绝对偏差约 0.01168。1 条长文本被拒绝。此覆盖范围用于回归，不代表完整词表的穷尽验证。真机资源开销与提取质量仍待实测。
