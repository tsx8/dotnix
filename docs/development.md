# 仓库开发与验证

[根 flake](../flake.nix) 显式导入[仓库工程设施](../project/default.nix)、[功能入口](../modules/default.nix)和两台主机。只安装的普通桌面应用直接增减[软件包清单](../modules/desktop/default.nix)，不用为每个包登记模块。需要独立选用的行为，由所属功能登记 `flake.modules.<class>.<name>`，再在 maco 的 [System](../hosts/maco/configuration.nix)、[Agent](../hosts/maco/agent.nix) 或 [Home](../hosts/maco/home.nix) 装配中选择。[DMIT 入口](../hosts/dmit/default.nix)只生成 Debian 服务归档。

配方、脚本和数据与功能就近维护。存放静态配置事实的 Nix 数据文件沿用 `*.data.nix` 命名，例如 [maco 的网络事实](../hosts/maco/network.data.nix)和[两端共享的隧道参数](../modules/connectivity/maco-dmit/link.data.nix)。后缀标识文件用途，不决定加载方式：模块在 `imports` 中显式列出，数据由消费者显式 `import`，不递归扫描目录。

## 将 Agent 能力交给 Home

提供者登记 `flake.modules.agent` 模块，用 `skills.<名>.source` 提供含 `SKILL.md` 的目录，用 `mcpServers.<名>` 提供 `command`、`args` 和 `env`。`env` 字符串是非秘密字面值；`env.<变量>.file` 是运行时读取的值文件的绝对路径，不传文件内容、Nix 路径值或 shell 命令。模型的期望窗口在[目录](../modules/ai/models.nix)，模型的去留、顺序和默认项在[主机组合](../hosts/maco/agent.nix)。

[Pi 策略表](../modules/ai/pi/mcp-policy.data.nix)的键就是 Pi 选用的 MCP。只给其他客户端的连接不要在这里登记。每项必须指向 Agent 已有的连接并显式写 `toolExposure`（`{ }` 隐藏全部工具），可选 `description` 和 `timeout`，不能改写连接。要从 Agent 移除 Pi 正在使用的连接，同步移除对应策略。

撤掉策略后，下次运行 Pi 的 Home 合并时，未改动且由 dotnix 创建的条目会被删除。首次纳管前就存在的同名项、检测到用户修改的项和证据不足的项一律保留；能识别为撤下的项会按名称提示。首次升级前已撤下的旧项可能没有记录，需自行核对，旧 store 路径在垃圾回收后可能失效。Pi 支持保留顶层 `_dotnixMcp`，编辑器 schema 可能提示未知字段。停用整个 Pi 模块不会执行清理。

Home 模块直接接收已求值的 `agent`。例如，只把 Nix 查询交给一个使用系统 Codex 的 Home，不用修改提供者：

```nix
programs.mcp = {
  enable = true;
  servers = { inherit (agent.mcpServers) mcp-nixos; };
};
programs.codex = {
  enable = true;
  package = null;
  enableMcpIntegration = true;
};
```

这不是 maco 的默认选择。共享连接不等于共享工具曝光、权限或凭据处理策略；消费端须按需选入并检查其支持的语义。

System 的稳定上下文由 [NixOS 文本选项](../lib/agent/nixos-context.nix)贡献，maco 将其交给 Agent；Pi Home 把结果并入原生 `APPEND_SYSTEM.md`。这是声明而非实时状态；受信仓库的 Pi prompt override 继续按原生规则生效，新配置需在 Pi 重载或新会话中读取。

Pi 在模型请求时补充本进程观察到的主机名、墙上时钟和选中的模型。若当前进程看到的 `/run/current-system` 链接与会话初始化时不同，会同时报告两个目标；链接变化不证明进程加载了哪一份配置。工作目录沿用 Pi 原生上下文；`session.context` 可按需检查活动条目、上下文估计和用量，每页最多 24 条。`session.replace` 在当前工具轮次结束后替换历史工具结果的活动正文，通常用于精简；`session.checkpoint` 在同一边界写入工作摘要。原始记录仍可回读，是否生效以新请求看到的原生结果为准。

## 核对 Pi 模型

`just repo check` 会用锁定的 Pi 在隔离环境离线校验[绑定快照](../modules/ai/pi/model-catalog.json)中的精确 ID 和内建窗口，不使用登录信息。单独核对用 `nix run --no-update-lock-file --no-write-lock-file .#pi-model-catalog -- check`。

升级后有差异时，用 `nix run --no-update-lock-file --no-write-lock-file .#pi-model-catalog -- print` 查看候选 JSON；在 `print` 后追加 `PROVIDER/ID` 可加入新绑定。先输出到临时文件，审阅后再替换，**不要重定向到原快照**，命令本身要读取它。若上游删了 ID，先移除失效的快照键，核对主机选择和模型目录，再重新生成；新增绑定本身不会启用模型。

## 项目环境

项目环境以 `x86_64-linux` 为目标。宿主须有启用 flakes 的 Nix 和 Git；自动加载还需宿主提供 direnv 与 nix-direnv。开发工具由 `devShells.x86_64-linux.default` 按根 `flake.lock` 提供，不等同于宿主已安装的工具；在实际执行的 shell 中用 `command -v` 确认解析到的程序。

首次使用或 `.envrc` 变更后，先审阅再运行 `direnv allow .`。这是 direnv 的文件授权，Agent 可自行审阅并执行，无需另行请示。交互式 fish 和 Pi 的 Bash 工具共用这份授权。

[项目环境模块](../modules/project-environment/default.nix)由 NixOS 的 Pi、T3 和终端模块各自引入。单独选用 Pi 的 Home 配置时，运行主机仍须提供 `/etc/direnv/bash-env` 和 `/etc/direnv/direnvrc`，缺失时 Bash 命令会失败。Pi 主进程不执行 `.envrc`；内置 Bash 工具与 `!` 命令才按执行目录加载 direnv。环境加载失败时只中止该命令，Pi 仍可读写文件并修正问题。应从仓库内启动需要 devShell 的 Bash，而不是在命令体内才 `cd` 过来。Agent 修改 `.envrc` 时可在同一个已启动的 Bash 中完成修改和授权，再用新 Bash 核对加载结果。

仅在没有自动加载入口的会话里，为每条命令显式进入 devShell，例如：

```bash
nix develop --no-update-lock-file --no-write-lock-file --command just repo lint
```

项目专用工具放在 devShell，不重复安装系统通用工具。若新增 devShell 的本地源码依赖，同步调整 [.envrc](../.envrc) 的监视范围。Git flake 源不包含未跟踪文件：新输入按 [标准流程](../AGENTS.md#标准流程)在求值或构建前纳入。无关的未跟踪文件不会触发仓库门禁；格式化仍按工具的扫描范围执行，有无关源码时先核对范围。

进入项目环境后，用 `just --list`、`just --list repo` 或 `just --list os` 查找操作，用 `just --show repo::check` 等查看实际 recipe。Nix 产物按 flake 属性选择，例如 maco 的系统配置 `nixosConfigurations.maco` 和安装工具 `packages.x86_64-linux.nixos-install`，无需先枚举全部输出。

## 验证要求

| 变更 | 交付前的检查 |
| --- | --- |
| 只读调查 | 给出支持结论的证据，不需要构建。 |
| 说明文档或常驻指令 | 核对路径、链接、命令与[操作授权](../AGENTS.md#操作边界)，运行 `git diff --check HEAD`。检查危险示例的语法，不执行示例。 |
| Nix 装配或 devShell | 检查受影响的格式与静态规则，求值相关输出；需要产物时实际构建。 |
| 包、脚本或运行逻辑 | 构建受影响的包，验证本次改变的运行行为；错误处理有变化时补验对应失败路径。 |
| 文件移动或功能删除 | 核对引用及受影响输出，不重测已退役的实现。 |
| 主机装配 | 构建受影响的主机系统；激活需要独立批准。 |

`just repo fmt` 修改源码格式，`just repo lint` 检查格式与静态规则。`just repo check` 运行 `nix flake check`，检查 flake 输出并构建已声明的 `checks`，不更新锁文件，也不替代指定包或整机构建。`just os build` 只构建 maco，不激活，也不隐式运行 lint 或 flake check。

按影响选择入口，复用仍适用的检查结果。构建通过不等于运行通过；需要隔离启动、挂载或网络环境时优先使用一次性 VM，不为例行验证新增 CI、常驻服务或固定的配置行为测试套件。

lint 按文件核对已审阅的源码注释。删注释时清理失效指纹；确有必要的新注释逐条审阅，不整批刷新[基线](../project/comments.allow)。

## 应用与更新

- 先取得针对 **maco 宿主**的激活批准。只临时激活、不改默认启动项时用 `just os test`；要同时更改默认启动项才用 `just os switch [label]`。`os test` 和 `os switch` 都不隐式运行仓库检查；应用前按变更影响取得或复用仍适用的结果。回滚系统代不会还原程序已合并写入的用户文件。
- switch 的默认 label 是工作树 Git tree hash 的前 12 位，不是提交号或闭包哈希。计算时不要并行修改工作树。
- `just repo update [输入名…]` 更新指定的 flake 输入（不指定则更新全部），再更新 T3 Code Nightly，依次运行 fmt、lint 和 check。`just repo pkg-update` 只更新 Nightly 并格式化。遇到失败即停止，按输出查阅日志；已完成的步骤不会撤销。
- Nightly 更新器从 GitHub 最近 100 个发布中选取版本最高的匹配项。标签相同时跳过预取，候选不是严格更新的版本时拒绝替换。更新时只允许从副本带回 [release.nix](../modules/ai/t3code/release.nix) 的普通修改。候选包必须能求值，版本、标签和源码哈希须通过核验；副本出现其他文件变化或回写前发现原配方有改动时会停止。更新期间不要并行编辑配方。
- PiliPlus 随 `nixpkgs` 更新。[Simple Live](../modules/desktop/simple-live/package.nix) 从锁定源码的 `pubspec.yaml` 取版本，构建时核对 Flutter 产物。源码更新后如依赖有变化，另行核对项目内的依赖锁和 Git 哈希。

<a id="overlay-impact"></a>

## 比较 overlay 的影响

lint 的 overlay 提醒不是失败，也不做求值。在使用同一 `flake.lock`、只差目标 overlay 的两份工作树中分别运行：

```bash
nix eval --raw --no-update-lock-file --no-write-lock-file \
  --max-jobs 0 --builders '' --option substitute false \
  .#nixosConfigurations.maco.config.system.build.toplevel.drvPath
```

任一侧缺少已有产物就停止，不为这项比较开放构建或替代下载。把两个结果赋给同一 Bash 中的 `before_drv`、`after_drv`，比较配方闭包，而不是把差异数当作实际编译包数：

```bash
(
  set -euo pipefail
  export LC_ALL=C
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  drvs() { nix-store -qR "$1" | grep '\.drv$' | sort -u; }
  drvs "$before_drv" >"$tmp/before"
  drvs "$after_drv" >"$tmp/after"
  comm -3 "$tmp/before" "$tmp/after"
)
```
