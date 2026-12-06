# 仓库开发与验证

[根 flake](../flake.nix) 显式导入[仓库工程设施](../project/default.nix)、[功能入口](../modules/default.nix)和两台主机。只安装的普通桌面应用直接增减[软件包清单](../modules/desktop/default.nix)，不用为每个包登记模块。需要独立选用的行为，由所属功能登记 `flake.modules.<class>.<name>`，再在 maco 的 [System](../hosts/maco/configuration.nix)、[Agent](../hosts/maco/agent.nix) 或 [Home](../hosts/maco/home.nix) 装配中选择。[DMIT 入口](../hosts/dmit/default.nix)只生成 Debian 服务归档。

配方、脚本和数据与功能就近维护。存放静态配置事实的 Nix 数据文件沿用 `*.data.nix` 命名，例如 [maco 的网络事实](../hosts/maco/network.data.nix)和[两端共享的隧道参数](../modules/connectivity/maco-dmit/link.data.nix)。后缀标识文件用途，不决定加载方式：模块在 `imports` 中显式列出，数据由消费者显式 `import`，不递归扫描目录。

## 将 Agent 能力交给 Home

提供者登记 `flake.modules.agent` 模块，用 `skills.<名>.source` 提供含 `SKILL.md` 的目录，用 `mcpServers.<名>` 提供 `command`、`args` 和 `env`。`env` 字符串是非秘密字面值；`env.<变量>.file` 是运行时读取的值文件的绝对路径，不传文件内容、Nix 路径值或 shell 命令。模型事实在[目录](../modules/ai/models.nix)，模型的去留、顺序和默认项在[主机组合](../hosts/maco/agent.nix)。Pi 的 MCP 超时和曝光不属于连接，修改[Pi 策略](../modules/ai/pi/mcp-policy.data.nix)。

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

## 项目环境

项目环境以 `x86_64-linux` 为目标。宿主须有启用 flakes 的 Nix 和 Git；自动加载还需宿主提供 direnv 与 nix-direnv。开发工具由 `devShells.x86_64-linux.default` 按根 `flake.lock` 提供，不等同于宿主已安装的工具；在实际执行的 shell 中用 `command -v` 确认解析到的程序。

首次使用或 `.envrc` 变更后，先审阅再运行 `direnv allow`。交互式 fish 和系统安装的 Pi 共用这份授权。Pi 的非登录 Bash 只在启动时加载环境，应把命令的工作目录设在仓库内，而不是启动后再 `cd` 过来。

仅在没有自动加载入口的会话里，为每条命令显式进入 devShell，例如：

```bash
nix develop --no-update-lock-file --no-write-lock-file --command just repo lint
```

项目专用工具放在 devShell，不重复安装系统通用工具。若新增本地源码依赖，同步调整 [.envrc](../.envrc) 的监视范围。未跟踪且未忽略的文件会让 fmt、lint 和 check 停止；只对本次要交付的文件执行 `git add -- <路径>`。

进入项目环境后，用 `just --list`、`just --list repo` 或 `just --list os` 查找操作，用 `just --show repo::check` 等查看实际 recipe。Nix 产物按 flake 属性选择，例如 maco 的系统配置 `nixosConfigurations.maco` 和安装工具 `packages.x86_64-linux.nixos-install`，无需先枚举全部输出。

在 maco 上需要核对当前执行上下文或资源限制时，从实际命令入口运行 `env-inspect --help`；[environment-awareness 技能](../modules/maintenance/environment/environment-awareness/SKILL.md)说明何时查询和如何使用证据。

## 验证要求

| 变更 | 交付前的检查 |
| --- | --- |
| 只读调查 | 给出支持结论的证据，不需要构建。 |
| 说明文档或常驻指令 | 核对路径、链接、命令与[操作授权](../AGENTS.md#操作边界)，运行 `git diff --check HEAD`。检查危险示例的语法，不执行示例。 |
| 开发环境、脚本、工具或包 | `just repo fmt`、`just repo lint`、`just repo check`；补验成功和失败路径。改包还要实际构建对应产物。 |
| 影响 maco 系统配置 | `just repo fmt`、`just os build`；后者先执行 `repo lint` 和 `repo check`，再构建整机，不激活。 |

`just repo check` 运行 `nix flake check`，检查 flake 输出并构建已声明的 `checks`，不更新锁文件。它不替代指定包或整机的构建，也不激活系统。

构建回答“能否生成”，不回答“能否运行”。用实际产物检验行为（例如通过 stdio 初始化 MCP 并枚举工具）；需要启动、挂载或网络环境时先用一次性 VM。只在确实依赖真机时考虑获批激活，不为例行验证新增 CI、常驻服务或固定的配置行为测试套件。

lint 按文件核对已审阅的源码注释。删注释时清理失效指纹；确有必要的新注释逐条审阅，不整批刷新[基线](../project/comments.allow)。

## 应用与更新

- 先取得针对 **maco 宿主**的激活批准。只临时激活、不改默认启动项时用 `just os test`；要同时更改默认启动项才用 `just os switch [label]`。`os test` 自带 `repo lint` 和 `repo check`，`os switch` 不带，须已有适用于当前内容的检查结果。回滚系统代不会还原程序已合并写入的用户文件。
- switch 的默认 label 是工作树 Git tree hash 的前 12 位，不是提交号或闭包哈希。计算时不要并行修改工作树。
- `just repo update [输入名…]` 更新指定输入（不指定则更新全部），然后更新[登记包](../scripts/package-updates.list)、同步 PiliPlus 锁，运行 fmt、lint 和 check。`just repo pkg-update` 只做包更新、PiliPlus 锁同步和格式化。登记表为每个包指定一份可写配方。单包更新在副本运行；只有该文件的普通修改才会带回，出现新增、删除、改名或越界改动时该次不回写。PiliPlus 的两个 JSON 锁由独立步骤管理。整轮不是事务，失败后看输出的日志，已成功的步骤不会撤销。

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
