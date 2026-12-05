# DMIT 服务维护

[主机策略](policy.nix)只管理 Debian 13 上已有的 Xray、WireGuard 和 nodewd；不修改 SSH、UFW、云网络或已停用的 mihomo。DMIT 不安装 Nix。两端的 WireGuard 私钥各留本机，不向 DMIT 下发 maco 的恢复身份。

[隧道地址](../../modules/connectivity/maco-dmit/link.data.nix)选用 CGNAT 段：T3 将来自 DMIT 的连接视作私网来源，手机又不会绕过发往 maco 的代理流量。Xray 只对 maco 的隧道 `/32` 放行，不扩大到整个私网。

## 在线核验与首次接管

在 maco 的仓库根目录用 Bash 构建，无需连接 DMIT：

```bash
out=$(nix build --no-link --print-out-paths --no-update-lock-file --no-write-lock-file .#dmit-export)
```

获准连接并暂存发布包后，使用已验证主机密钥的 `dmit` 别名。以下命令把包写入 **DMIT 的 root 私有目录**，核对 SHA-256 后解包。`plan` 只读，不安装配置或重启服务。凭据、伪装地址和告警地址只在目标机就地取用，不复制到 maco。

```bash
remote=(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes dmit)
archive="$out/dmit-export.tar"
sum=$(sha256sum "$archive") &&
  stage=$("${remote[@]}" 'umask 077; test "$(id -u)" = 0 && mktemp -d /root/dotnix-dmit.XXXXXXXX') &&
  [[ "$stage" =~ ^/root/dotnix-dmit\.[[:alnum:]]{8}$ ]] &&
  "${remote[@]}" "set -eu; cd '$stage'; umask 077; cat >release.tar
    echo '${sum%% *}  release.tar' | sha256sum -c --status
    tar --no-same-owner --no-same-permissions -xf release.tar; rm release.tar
    /usr/bin/python3 -BES deploy.py plan" < "$archive"
```

只有 `plan` 成功、全部文件为 `match` 且已获部署批准，才执行在线 `apply`。首次会原子替换 **Xray、WireGuard 和 nodewd 的三份数据配置**，保持字节、属主和权限不变，不重载单元或重启进程。成功后的同包重跑不再写入。记下并保留 `stage` 指向的远端目录，作为下次变更比对用的旧包。从 maco 验证实际代理通路。

```bash
"${remote[@]}" "/usr/bin/python3 -BES '$stage/deploy.py' apply" &&
  "${remote[@]}" "/usr/bin/python3 -BES '$stage/deploy.py' plan"
```

## 改变配置与回退

在线 `apply` 遇到差异会停止。确需改变现有配置时，先暂存新包，取得维护窗口和回退批准。以下命令只在 **DMIT 本地或供应商控制台**执行；停掉 Xray 和 WireGuard 会中断客户端及依赖它们的模型连接。先停自愈定时器与相关单元，保持 SSH、UFW 和供应商 watchdog 运行：

```bash
systemctl stop node-health.timer &&
  systemctl stop node-health.service node-boot-audit.service node-alert@xray.service &&
  systemctl stop xray.service wg-quick@wg-maco.service
```

在该控制台把 `prev`、`stage` 分别设为旧包、新包的实际目录。先让新包确认当前文件仍匹配旧包，并列出差异：

```bash
/usr/bin/python3 -BES "$stage/deploy.py" plan --offline --from-bundle "$prev"
```

确认差异符合预期、没有其他操作者修改后，再将新配置写入 DMIT：

```bash
/usr/bin/python3 -BES "$stage/deploy.py" apply --offline --from-bundle "$prev"
```

记下输出的备份 ID；备份可能包含本机秘密，留在目标端。若写入中断且事务尚未完成，确认上述单元仍全部停止（重启后须重新停稳），再从控制台恢复原文件：

```bash
/usr/bin/python3 -BES "$stage/deploy.py" rollback --offline
```

若要撤销**已完成**的变更，确认回退目标和备份 ID，停稳相同单元，再用 `/usr/bin/python3 -BES "$stage/deploy.py" rollback --offline --backup "$backup"`（`backup` 是该次备份 ID）。遇到后续编辑应停止，不覆盖。

部署器不代启服务。安装或回退成功后，再从控制台启动原先运行的服务和定时器：

```bash
systemctl start xray.service wg-quick@wg-maco.service && systemctl start node-health.timer
```

用与已安装配置对应的包运行在线 `plan`，并核验代理和隧道后再关闭控制台。
