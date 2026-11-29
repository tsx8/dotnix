# DMIT 配置维护

DMIT 继续运行原有 Debian 13 和服务。maco 只构建 `dmit-export.tar`，不生成 DMIT 的 NixOS 配置；目标不安装 Nix。部署包只包含列明的策略、脚本和单元模板，不含 maco 配置、凭据或 Nix store 引用。Xray 认证与伪装、WireGuard 私钥与对端公钥、nodewd 告警地址均从 DMIT 现有文件的指定字段保留；两端 WireGuard 私钥独立。不要把完整配置、部署备份或程序诊断输出复制到 maco。未知的配置结构、文件类型或 systemd 装载位置会使部署停止。

SSH、UFW、云网络、供应商 watchdog 和已禁用的 mihomo 不由本包管理。UFW 只核验默认策略及本包相关入站规则：Xray TCP 仅允许从 `eth0` 入站到该接口本机 IPv4，WireGuard UDP 保留 IPv4 与 IPv6 放行。核验读取规则和实际接口地址，不把公网地址写进包，也不替代整个防火墙审计。

构建无需连接 DMIT：

```bash
out=$(nix build --no-link --print-out-paths --no-update-lock-file --no-write-lock-file .#dmit-export)
tar -tf "$out/dmit-export.tar"
```

## 首次采用和只读核验

先获得 SSH 和安装此部署包的批准。以下命令把构建产物解包到 **DMIT 的 root 私有暂存目录**，不安装依赖、不改配置或服务。目标使用已有 Debian 工具和 Xray（当前要求 26.7.28）。使用已有的 `dmit` SSH 别名和主机密钥校验：

```bash
stage=$(ssh dmit 'set -eu; umask 077; test "$(id -u)" = 0; d=$(mktemp -d /root/dotnix-dmit.XXXXXXXX); tar --no-same-owner --no-same-permissions -xf - -C "$d"; printf "%s\n" "$d"' < "$out/dmit-export.tar") &&
  [[ "$stage" =~ ^/root/dotnix-dmit\.[[:alnum:]]{8}$ ]] &&
  ssh dmit "/usr/bin/python3 -BES '$stage/deploy.py' plan"
```

`plan` 不写目标配置、备份或锁文件。它先核对既有 Xray 二进制的 SHA-256，再检查版本及候选配置（测试时禁用文件日志）、受管服务与装载布局、Xray 监听和 WireGuard 地址与对端路由、指定 UFW 规则。只显示文件路径和结论。先读核验结果；首次采用仅接受所有项目为 `match`，否则调查差异，不为消除差异而重启或在线覆盖。只有在全部匹配且部署已获批后才应用。同一包首次 `apply` 会原子替换 DMIT 上的 `/etc/xray/config.json`、`/etc/wireguard/wg-maco.conf` 和 `/etc/nodewd/nodewd.conf`，不会重启服务：

```bash
ssh dmit "/usr/bin/python3 -BES '$stage/deploy.py' apply"
ssh dmit "/usr/bin/python3 -BES '$stage/deploy.py' plan"
```

`apply` 在排他锁内重新核验。首次接管仅安装已经证明与当前内容逐字节匹配的上述三份配置，保留属主和模式，不改等价的单元和看护脚本；不会 reload systemd 或重启进程。写后再读回核验，将非秘密发布包的标识记入目标端私有的 `/var/lib/dotnix-dmit/initial-release`。这是首次接管回执，而不是后续版本的指针。如果中断发生在写回执前，重新执行即可：已替换的文件与原文件内容一致。成功后再次 `apply` 不重复写入。由 maco 核验实际代理链路；目标端检查不替代端到端测试。

## 有效变更和回退

默认的 `apply` 拒绝任何有效变更。需要变更时先取得维护窗口和目标端本地/云控制台访问，阅读 `plan` 并检查当前环境。不要用 SSH、伪终端或可能被本次修改中断的 WireGuard/代理执行。确认没有其他操作者或任务并发修改配置。

在获批的维护窗口中，从控制台停止定时自愈、告警及 Xray/WireGuard。停止 Xray 和 WireGuard 会中断现有客户端；保持 SSH、UFW、云网络和供应商 watchdog 运行。部署工具不替操作者停止或启动服务：

```bash
systemctl stop node-health.timer
systemctl stop node-health.service node-boot-audit.service node-alert@xray.service
systemctl stop xray.service wg-quick@wg-maco.service
```

保留之前采用的包。把新包另行解包，在目标控制台把 `prev`、`stage` 分别设为旧包、新包的实际暂存目录。当前文件须仍与旧版收敛；旧包只用于比对，不执行其中代码。有效变更只适用于已有布局，改动布局另作迁移。

```bash
/usr/bin/python3 -BES "$stage/deploy.py" plan --offline --from-bundle "$prev"
/usr/bin/python3 -BES "$stage/deploy.py" apply --offline --from-bundle "$prev"
```

变更前在目标 `/var/lib/dotnix-dmit` 创建 root 私有备份和事务标记；文件逐个用同目录临时文件原子替换，保留所有者和权限。只有单元文件变化才验证单元并 reload systemd；部署工具不改 enablement。失败会尝试自动回退。若进程被强杀、主机断电或自动回退失败，从控制台用这次包恢复未完成事务。重启仍会按原有 enablement 启动服务；先重新停住上述单元，再恢复：

```bash
/usr/bin/python3 -BES "$stage/deploy.py" rollback --offline
```

新配置或备份安装后，在控制台启动原先运行的服务与定时器。不要手动运行启动审计或告警：

```bash
systemctl start xray.service wg-quick@wg-maco.service && systemctl start node-health.timer
/usr/bin/python3 -BES "$stage/deploy.py" plan
```

回退后用旧包执行最后的 `plan`。再由手机和 maco 核验代理、隧道和实际服务。若任一启动或核验失败，保持控制台连接、再次停住上述服务与定时器，再以 `rollback --offline --backup <apply 输出的备份 ID>` 回退已安装的变更。回退只接受原事务的文件内容与权限，遇到其他编辑停止，不覆盖后续修改。保留本次包直到窗口关闭；备份包含原有本机值，不离开目标，由操作者按需清理。
