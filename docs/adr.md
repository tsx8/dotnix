# 架构决策记录

## 功能负责登记，主机负责选择

过去发现文件后直接聚合其配置，新增文件就可能启用功能。现在登记不等于启用：包输出可以存在而不被主机安装，具名模块也可以不被选择。只安装的普通软件共用包清单；需要独立去留的行为才分别登记，例如 Steam 与游戏联网。功能入口显式列出，不为目录层级再加转发清单。

由[主机装配](../hosts/maco/default.nix)绑定平台和局部登录名，Home 从原生账户选项取得名字与路径。这样 DMIT 无需个人账户，取消一个选择也不要求修改无关功能。跨功能依赖由真实消费者或装配处表达，例如[仅在两个服务都启用时声明 dae 对校园登录的依赖](../hosts/maco/network.nix)。

## Agent 产物与写入分开

[Agent 求值器](../lib/agent/eval.nix)使用自己的模块类别，检查必要断言后只返回 `config`，从 `config.agent.build` 取具名产物。组合有变就用新的模块列表重新求值，不暴露未经检查的扩展结果；求值不要求先有 NixOS、Home 或某个客户端。[Pi](../modules/ai/pi/agent.nix) 定义原生配置并生成 `settings.json`、`models.json`、`mcp.json` 的声明；每个工具在自己的功能中贡献 `programs.pi.mcpServers`。[maco](../hosts/maco/configuration.nix) 选择适配，只向 DeepSeek 传入运行时凭据的路径。[Home](../modules/ai/pi/home.nix) 链接只读的模型文件，合并另两份可写文件，不参与服务器声明。多客户端共用的 skills 仍由 Home 交付。T3 按普通应用交付，由 maco 指定使用哪个 Agent，不引入统一发布器。

## 同仓管理，不等于整机接管

maco 的磁盘、引导和系统由 dotnix 管理；DMIT 只需要维护已有服务。为了统一部署方式而把 VPS 改装成 NixOS，会把原本不打算接管的系统也纳入维护范围。因此两台主机共用[隧道地址](../modules/connectivity/maco-dmit/link.data.nix)，但各自部署。服务包在 maco 构建，不带凭据；DMIT 保留 Debian，沿用本机密钥。切换 maco 和[发布 DMIT 配置](../hosts/dmit/README.md)是两次独立操作。

## 桌面和手机共用一个 T3 服务

用户需要在手机上接着桌面的线程工作，而不是得到一份独立的会话列表。因此两个客户端连接 maco 上的同一个 [T3 用户服务](../modules/ai/t3code/default.nix)，桌面不另起服务器。为使手机在 KDE 登录前也能连接，服务随用户管理器启动，不依赖桌面会话提供工具路径。热点设备无需 VPN 即可配对，代价是[配对入口也对校园网可达](../hosts/maco/README.md#首次启动后)。

## 应用要写回的设置按字段管理

Pi、T3 和 Zed 都会写回设置。整份文件链接到 Nix store 会阻止写入，只在首次复制又会让后续声明失效。因此 Home Manager 在激活时合并受管字段，其余设置留给应用。可写不等于放弃管理：例如 [Pi 的 `enabledModels`](../modules/ai/pi/agent.nix) 仍由仓库声明。取消选择某个 Pi MCP 适配只会停止声明；原有服务器条目不会自动删除，其中的旧 store 路径可能在垃圾回收后失效。回滚系统代也不会还原用户文件以前的内容。

## 包更新与构建、运行验证分开

版本号可以变而源码不变，能求值的包也可能构建失败。[包更新步骤](../scripts/sh/update.sh)负责更新固定输入，并在版本变化时核对源码引用是否随之改变，不为每个候选包重复整套构建和运行测试。变更的包仍要[单独验证](development.md#验证要求)：用构建产物证明包能生成，用实际运行证明它能完成任务。

## 注释按内容审阅，不按总行数分配额度

只限制总行数时，删掉十条已审阅的注释，就能换进十条未经审阅的新注释而通过检查。因此[注释检查](../modules/maintenance/development/comment-check.py)按文件核对内容和出现次数：删掉旧注释就移除对应记录，不给其他注释腾出名额。
