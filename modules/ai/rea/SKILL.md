---
name: reverse-engineering
description: 逆向调查的工作流入口。先按场景选一个 REAP 调查包，按它的步骤、步骤闸门和交付物执行，再用 REA 工具取证。用于追踪功能实现、恢复协议与文件格式、克隆可观测行为、版本对比、分析 APK/固件/内核驱动/Electron/恶意样本/授权校验，以及 逆向/脱壳/抓协议/壳分析。普通源码仓库的架构分析不要用本技能。
---

# 逆向调查

流程来自 `references/reap/`，工具机制来自 REA。两层不要混：REAP 决定做什么、按什么顺序、每步交什么、什么不能做；REA 决定这一步怎么把证据拿到手。

## 一、选包

| 场景 | 包 |
| --- | --- |
| 追踪一个功能从入口到效果 | `references/reap/reap-02-feature-tracing-any-program.md` |
| 原生可执行文件、导入表、字符串、文件格式 | `references/reap/reap-03-native-binary-exploration.md` |
| 行为克隆、把功能做进自己的项目、校验克隆 | `references/reap/reap-04-software-and-feature-cloning.md` |
| 游戏规则、离线改造、内存层 | `references/reap/reap-05-games.md` |
| 游戏移植物到 WASM | `references/reap/reap-06-game-portability-to-wasm.md` |
| 固件镜像、MCU、嵌入式协议与升级路径 | `references/reap/reap-07-firmware-and-embedded.md` |
| APK、Java/Kotlin 与 JNI、打包与混淆 | `references/reap/reap-08-android.md` |
| 驱动、IOCTL 面、内核子系统行为 | `references/reap/reap-09-kernel-analysis.md` |
| 信任边界、汇点排查、补丁差分、崩溃定根 | `references/reap/reap-10-vulnerability-research.md` |
| Electron、压缩后的 bundle、Web API 面、鉴权流、扩展、WASM | `references/reap/reap-11-electron-and-javascript.md` |
| 反作弊与保护机制 | `references/reap/reap-12-anti-cheat-and-protection-research.md` |
| DMA 与硬件辅助（研究取向） | `references/reap/reap-13-dma-and-hardware-assisted-cheat-research-defensive.md` |
| 授权校验、试用逻辑、算法恢复 | `references/reap/reap-14-software-cracking-research.md` |
| 版本对比与崩溃对比 | `references/reap/reap-15-version-comparison-and-crash-work.md` |
| 跨多次会话的长调查 | `references/reap/reap-16-long-running-investigations.md` |
| 恶意样本、C2 协议、IOC | `references/reap/reap-17-malware-analysis.md` |
| 壳、混淆、虚拟化代码 | `references/reap/reap-18-advanced-binary-exploration-and-deobfuscation.md` |
| 内核与驱动利用研究 | `references/reap/reap-19-kernel-and-driver-exploitation-research.md` |
| 整个产品的深度行为重建 | `references/reap/reap-20-advanced-software-cloning-and-feature-reconstruction.md` |
| 保护壳与混淆器内部机制 | `references/reap/reap-21-protector-and-obfuscator-research.md` |
| Go/Rust 去符号后还原源码形状 | `references/reap/reap-22-go-and-rust-binary-source-recovery.md` |
| 以上都不贴合 | `references/reap/reap-wildcard.md` |

选包总览：`references/reap/reap-prompts.md`。想改写包里的 prompt：`references/reap/reap-prompt-writing-tips.md`。一次只装一个包，第二次装包必须有第一次已经证明范围不对的理由。

## 二、按包执行

读包，从中认领**一个** prompt（一个 feature、一个问题、一个交付物），把 `<FEATURE>`、`<PATH>`、`<APP>` 之类的占位符填成具体值；缺信息就填 `[TARGET_PATH]` 之类的占位继续，不回头问。回复第一行记「目标 / 功能 / 选用包」，让后面的证据能对上对象。

不跳步、不合并步骤、不提前做后续步骤的事。包里的禁止条款在该步骤内是默认约束——「这一步不要执行程序」「不要 patch 或绕过」「不要复制代码与资产」都照办；用户本次请求明确要求相反做法时以用户为准，并在交付物里记一行偏离及其理由。

每步产物按包的要求给：调用图、`CLONE_SPEC.md`、地址→指令→结论的证据链、行为规格加测试。事实、推测、未知分开标注，每条结论带 `file:line`、函数、地址、偏移、请求或字节区间。

## 三、机制查 REA

工具是 `mcp__rea__*`，用 `tool_search` 装载（以服务器实际 `tools/list` 为准，不要凭记忆报工具名）。

- 按目标类型选第一个工具：`rea-tool-index.md`。
- 取证与分页规范：`rea-mechanisms.md`——先 `detail: "summary"` 再按 `parent_evidence_id` 分页、保留证据 id、不重复同一次调用、provider 不可用时怎么恢复。
- 专题细节：`references/native-and-artifacts.md`、`references/javascript-applications.md`、`references/android-applications.md`、`references/runtime-observation.md`、`references/evidence-workflows.md`、`references/connection-and-recovery.md`、`references/environments.md`、`references/desktop-build.md`。
- REA 不在线或 provider 不可用时说明降级，按包的步骤用静态手段尽力做。不要假设 `ghidra`、`jadx`、`frida`、`tshark` 在 `PATH` 里，它们只存在于 `rea` 进程内。

## 四、收尾

交付包要求的产物、复现步骤、未解问题，用户要代码时再给代码。跨包只在当前包的交付物产出之后进行，并在记录里写明切换理由。
