# 架构决策记录

## 功能负责登记，主机负责选择

过去发现文件后直接聚合其配置，新增文件就可能启用功能。现在登记不等于启用：包输出可以存在而不被主机安装，具名模块也可以不被选择。只安装的普通软件共用包清单；需要独立去留的行为才分别登记，例如 Steam 与游戏联网。功能入口显式列出，不为目录层级再加转发清单。

由[主机装配](../hosts/maco/default.nix)绑定平台和局部登录名，Home 从原生账户选项取得名字与路径。这样 DMIT 无需个人账户，取消一个选择也不要求修改无关功能。跨功能依赖由真实消费者或装配处表达，例如[仅在两个服务都启用时声明 dae 对校园登录的依赖](../hosts/maco/network.nix)。

## 仓库工程设施由根 flake 装配

formatter、devShell 和检查配置服务于仓库，不是主机功能，由根 flake 显式导入 [project](../project/default.nix)。安装工具 `nixos-install` 随 [maco 主机工具](../hosts/maco/default.nix)导出，flake 属性不变。任务发现沿用 just，不另建注册表。检查与构建、激活分别调用，才能复用仍适用的结果；目录形状或无关的未跟踪文件本身不是失败理由。

## Agent 声明能力，Home 配置使用它的软件

[Agent 求值器](../lib/agent/eval.nix)只返回[六项公共数据](../lib/agent/options.nix)：`context`、`skills`、`mcpServers`、`providers`、`models` 和 `modelSelection`。它检查所有公共事实及断言，技能只检查来源路径，不展开构建配方。新增内部选项不会改变 Home 接口。[maco 的 Agent 组合](../hosts/maco/agent.nix)选择能力、模型顺序与默认模型；目录里登记了某个模型，并不代表客户端已选用它。提供商未声明协议或端点时，访问方式交给客户端已有的接入；这不证明账户有权限或远端模型可用。

[Home](../hosts/maco/home.nix) 将共享技能逐个链接到 `.agents/skills`。各客户端独立选用 MCP；[Pi](../modules/ai/pi/home.nix) 只校验和转换[策略表](../modules/ai/pi/mcp-policy.data.nix)点名的连接，避免另一个客户端的命名或参数约束影响 Pi。共享连接不授予工具权限。

Pi 的 `enabledModels` 接受模糊匹配，因此只允许精确绑定；主机选择无法映射时直接报错。普通求值只读[内建目录快照](../modules/ai/pi/model-catalog.json)，只有期望窗口不同才覆盖。由锁定的 Pi 离线[核对快照](development.md#核对-pi-模型)，避免为了取上游事实而在求值中构建或运行 Pi。这不控制运行时的目录刷新、鉴权或跨提供商回退。T3 仍由 maco 指定后端，不把其驱动当成模型提供商。当前没有需要共享的插件或通用指令，不登记空类别，也不再引入产品适配层。

## 在实际执行入口按需观测

两套自研观测工具曾另行解释 Git、direnv、cgroup 和服务日志，既增加维护成本，也缩窄了原生语义。现在从实际执行入口按任务调用原生命令，以 [NixOS 技能](../modules/maintenance/nixos/SKILL.md)保留观察对象与结果范围的知识。`mcp-nixos` 继续查询 Nix 包、选项和输入，不代表当前运行状态。

## Agent 复用 Pi 的原生活动上下文

NixOS 功能贡献声明性文本，由 maco 桥接到独立 Agent 求值，Home 交给 Pi 原生 `appendSystem`。请求末尾的临时观测只描述 Pi 进程当前可见的事实，不另存逐轮快照；系统链接变化不等于进程重新加载，上下文估计按需查询。`session` 通过 Pi 的原生轮次边界修改活动投影，原始历史仍可回读。自动压缩使用 Pi 默认值或用户配置，不由模型窗口换算统一的 reserve。

## 项目环境在 Pi 执行 Bash 时加载

终端、Pi 和 T3 都直接依赖[项目环境](../modules/project-environment/default.nix)，共用 NixOS 的 direnv、nix-direnv 和非交互 Bash 加载器。使用 Agent 不必同时选用 Fish 或 tmux。Pi 启动时清除继承的 `BASH_ENV`，避免项目环境加载失败使整个会话退出。Home 通过 Pi 的 `shellPath` 在发起 Bash 命令时接回现有 direnv 加载器：命令失败仍可在原会话修复。T3 自己启动的 shell 保留原有环境。

## 同仓管理，不等于整机接管

maco 的磁盘、引导和系统由 dotnix 管理；DMIT 只需要维护已有服务。为了统一部署方式而把 VPS 改装成 NixOS，会把原本不打算接管的系统也纳入维护范围。因此两台主机共用[隧道地址](../modules/connectivity/maco-dmit/link.data.nix)，但各自部署。服务包在 maco 构建，不带凭据；DMIT 保留 Debian，沿用本机密钥。切换 maco 和[发布 DMIT 配置](../hosts/dmit/README.md)是两次独立操作。

## 桌面和手机共用一个 T3 服务

用户需要在手机上接着桌面的线程工作，而不是得到一份独立的会话列表。因此两个客户端连接 maco 上的同一个 [T3 用户服务](../modules/ai/t3code/default.nix)，桌面不另起服务器。由 [maco](../hosts/maco/configuration.nix) 决定是否在登录前启动用户管理器，[主机 Home](../hosts/maco/home.nix) 选择监听范围和端口，不让其他主机仅因安装 T3 就启用 linger 或开放局域网访问。服务不依赖桌面会话提供工具路径。热点设备无需 VPN 即可配对，代价是[配对入口也对校园网可达](../hosts/maco/README.md#首次启动后)。

## 应用要写回的设置按字段管理

Pi、T3 和 Zed 都会写回设置。整份文件链接到 Nix store 会阻止写入，只在首次复制又会让后续声明失效。因此 Home Manager 在激活时合并受管字段，其余设置留给应用。可写不等于放弃管理：例如 [Pi 的 `enabledModels`](../modules/ai/pi/home.nix) 仍来自主机选择。撤下默认模型或清空选择时，移除相应的受管设置，让 Pi 回到自身默认；空选择不是禁止访问模型。回滚系统代不会还原用户文件以前的内容。

Pi 的 [MCP 合并](../modules/ai/pi/merge-mcp.jq)区分「管理字段」和「拥有整条连接」。保留用户的 `enabled` 等非冲突字段，声明的命令、参数与曝光优先；同名 HTTP 配置与 stdio 冲突时中止，不改写 `mcp.json`。不能仅凭名称或 store 路径判定所有权：文件内的 `_dotnixMcp` 只记声明指纹或保留标记，完整声明随 Home Manager 代保存。再次激活能识别上一代和已写入的本代，只有能够证明由 dotnix 创建且未改动的条目才允许整条替换或删除。[撤销及迁移规则](development.md#将-agent-能力交给-home)。

## 包更新与构建、运行验证分开

优先复用锁定软件包。PiliPlus 只在[应用包装](../modules/desktop/default.nix)中补齐 WebKitGTK 的 GIO TLS 后端和上游桌面协议入口，不为单个应用改变整个会话。T3 需要 Nightly、分离的服务与桌面输出及桌面截图辅助程序，继续复用 `llm-agents` 的[构建配方](../modules/ai/t3code/package.nix)。只剩这一项独立更新需求，不维护通用包登记表。

版本号可以变而源码不变，能求值的包也可能构建失败。[更新脚本](../scripts/sh/update.sh)在回写前核对候选版本、源码标签和哈希，不替代构建和运行测试。变更的包仍要[单独验证](development.md#验证要求)：用构建产物证明包能生成，用实际运行证明它能完成任务。

## 注释按内容审阅，不按总行数分配额度

只限制总行数时，删掉十条已审阅的注释，就能换进十条未经审阅的新注释而通过检查。因此[注释检查](../project/comment-check.py)按文件核对内容和出现次数：删掉旧注释就移除对应记录，不给其他注释腾出名额。
