# 开发 Harness 架构设计

安装步骤见[安装指南](install.md)，命令和检查方法见[日常开发与验证](development.md)。

## 配置组织

[flake.nix](../flake.nix) 用 flake-parts 组织输出，用 import-tree 导入 `modules/` 下的功能模块。简单功能用单个 Nix 文件。有专属数据或脚本时，使用同名目录和 `default.nix`，不再从别处重复导入。以 `.data.nix` 结尾的数据文件由使用方显式导入。

同一功能可以同时向 `dotnix.modules.nixos` 和 `dotnix.modules.home` 提供配置。[装配模块](../modules/maintenance/assembly.nix) 用 `deferredModule` 合并贡献，再把 Home Manager 接入系统。共享的主机、平台和账户来自 `dotnix.host`，不另建一份用户目录或系统路径表。包的构建定义放在 `packages/`，由使用它的功能发布，不参加模块扫描。

安装和运行共用[磁盘布局](../modules/machine/storage/layout.data.nix)。系统和备份需要知道盘之间的关系，擦盘却只能针对用户选中的设备。因此 `diskoConfigurations` 为每个角色暴露单盘配置，安装脚本不改写完整布局，也不要求另一块盘在场。共享密文归身份模块，哪些秘密要部署、由谁读取，归各自的使用方。

## 工具边界

NixOS 提供跨项目的应用、Nix 和 direnv。Home Manager 只管理用户配置，保留生成会话变量所需的包。[devShell](../modules/maintenance/development/default.nix) 单独导入 nixpkgs，为项目命令锁定依赖，不继承系统的包许可策略。direnv 只监视开发环境及其本地依赖，修改桌面配置不应触发环境重建。

交互式 fish 有 direnv 钩子，代理启动的非登录 Bash 没有。因此 [Pi 的启动脚本](../modules/agents/pi/default.nix) 为子进程设置 `BASH_ENV`，复用相同的 direnv 授权和缓存，不改变其他程序的 shell 环境。[加载脚本](../modules/agents/bash-env.sh) 隐去状态日志，保留错误。外部共享技能放在 `~/.agents/skills/`，不依赖某个代理安装扩展。REA 由[自带引擎集合的包](../packages/rea/package.nix)提供，只作为 MCP 服务使用：引擎只出现在服务进程的 PATH 里，不进桌面环境。`rea setup` 不参与部署，注册和技能都由 Home Manager 写定。逆向提问库 [REA-Prompts](https://github.com/JoasASantos/REA-Prompts) 由 `rea-prompts` 输入锁定，装配进同一个[技能](../modules/agents/tools/rea/SKILL.md)，不挂在技能根下，也不为每个 prompt 包登记条目。装配产物的约定是：REAP 出流程，REA 出机制，技能里只有一个 `SKILL.md`，两者的正文原样保留，只去表头和挪动路由章节。

## 文档与约束

[AGENTS.md](../AGENTS.md#文档边界) 是常驻规则的入口。安装和开发指南按读者要完成的工作组织，跨组件的取舍记在本文。这样新增检查只需更新使用契约，不必在几份文档里同步检查器的实现。

### ADR：注释默认不增加

单纯限制总行数会允许用十条新注释替换十条旧注释。lint 改为按文件核对已审阅的注释及其出现次数。删除旧注释不会留下可复用的额度。工具指令、面向调用方的说明和配置文本里的注释不算维护注释，内嵌 shell 脚本里的仍计入。

## 验证分工

整机是部署单位，不是每个改动的测试环境。包能否构建、生成配置是否正确、服务在真实会话中是否可用，需要不同证据。按[验证分层](development.md#验证分层)就近取证，剩余问题确实依赖宿主时才考虑激活。本仓库用本地检查和一次性验证，不引入 CI、常驻验证服务或固定的配置行为测试套件。

全局 overlay 可能影响远多于一个包。日常 lint 只对改动的 Nix 文件做文本判断并提醒，不求值，也不把使用 overlay 判为错误。[比较构建配方](development.md#overlay-impact)留给需要判断影响范围时执行。

## 项目 MCP

`mcp-nixos` 使用锁定的上游构建配方；本仓库只加一处补丁，防止查询 flake 输入时改写或创建 `flake.lock`。若输入声明与 lock 不一致，Nix 仍可按声明临时解析，查询结果不一定来自磁盘上的 lock。

`mcp-dotnix` 和 `mcp-deepseek-search` 复用 `mcp-nixos` 专属 Python 包集中的 FastMCP。三个服务独立构建、独立启动，不替换全局 Python 包集，也不向 devShell 导出服务的 `PYTHONPATH`。

Pi 直接引用构建产物，不要求从 dotnix 目录启动。服务保留会话工作目录，便于查询当前项目。Pi 默认隐藏受管服务器的工具，只将选定工具设为 `deferred`，避免上游新增工具后自动暴露。工具筛选不限制 Bash 权限。

## ADR：共享代理环境与可写状态

桌面和手机需要接回同一组线程，因此桌面客户端连接同一个 T3 用户服务，不另起本地服务器。该服务在 KDE 登录前也要找到系统的 Pi、Git 和 shell，不能依赖登录会话提供的 PATH。

服务同时监听所有接口，热点下的手机不装 VPN 也能配对；防火墙关闭，校园网侧同样可达，入口只由配对鉴权保护，这是有意接受的暴露面。

校园网外的手机经 DMIT 的 WireGuard 回到 maco。隧道地址取 `100.64.0.0/10`，因为 T3 的 `--lan` 只接受私网来源，而 CMFA 的私网绕过名单不含 CGNAT；`198.18.0.0/15` 与 mihomo 的 fake-ip 段冲突，TEST-NET 等特殊段又不被 T3 认作私网。Xray 默认拦截私网目标，DMIT 侧需为该地址单独放行。两侧显式引用[同一份非秘密链路数据](../links/maco-dmit.data.nix)。[DMIT 主机入口](../hosts/dmit/default.nix)不加入 maco 的模块池：它保留 Debian 与本地凭据，只由 maco 构建可移植的服务发布包；[DMIT 维护指南](dmit.md)说明如何核验和应用。

Pi 的模型目录可以直接链接到 Nix store。Pi 设置、MCP 配置、T3 桌面设置和 Zed 的设置、键位会由程序写回，所以激活时合并受管字段，不用只读链接替换整份文件。Pi 的 `enabledModels` 是例外，激活会移除它，使模型目录不受白名单限制。

## ADR：包更新只写固定输入

flake 输入由 lock 跟踪。需要独立更新的远端包共用登记入口。更新脚本复用调用者的 Nix 凭据。只改版本号可能仍取到旧源码，所以更新后要检查源依赖是否随版本改变。更新只写入版本和哈希，不构建或启动候选产物；能否求值由 test 判断，能否构建由变更包的构建和系统构建判断，能否运行按验证分层另行取证，避免更新流程重复整套验证。登记的包都在工作树原地更新，Nightly 的版本选择和子包参数与其他包一样写在登记项里。更新不是事务，失败会留下已完成的改动。

## 配置 label

只用 HEAD 不能区分尚未提交的系统配置。`os switch` 用临时 Git 索引计算工作树的 tree hash，通过 `NIXOS_LABEL` 传给构建，不改动用户的暂存区。这个标记描述工作树，不是系统闭包的哈希。
