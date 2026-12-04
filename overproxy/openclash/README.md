# LinkCube 的 OpenClash 覆写

这套配置用于 x2 上的 OpenClash 0.48.002 和 Mihomo 内核。它在 LinkCube 订阅生成运行配置时补入自定义节点、策略组成员和分流规则。节点参数与规则集中在 [linkcube.yaml](linkcube.yaml)，由 [apply.rb](apply.rb) 合并。订阅中需要已有 `HK`、`US`、`JP`、`OpenAI` 和 `Google` 策略组。

## 节点和前置代理

| 节点 | 协议 | 加入的策略组 |
| --- | --- | --- |
| HK.al | VLESS / REALITY / XTLS Vision | HK |
| US.mega | AnyTLS | US |
| US.lodi | Shadowsocks / aes-128-gcm | OpenAI、Google |

在 `OpenAI` 或 `Google` 中选中 `US.lodi` 后，流量路径为 **x2 → US 组当前节点 → US.lodi → 目标站点**。在 `US` 组选择 `US.mega` 即可用它作为前置。三个节点都以可选成员加入。

`HK.al` 和 `US.mega` 的服务器域名分别为 `alcnhk.bbql.de` 和 `bw7.quwa.cc`。x2 使用 `dns.proxy-server-nameserver-policy` 指定这两个域名由上游 DNS `192.168.1.1` 解析，解决了节点测试超时。迁移到其他网络时，把这两个地址改为当地可达且能返回真实 IP 的 DNS。

## 分流顺序

| 顺位 | 规则 | 目标 |
| --- | --- | --- |
| 1 | `DOMAIN-KEYWORD,dmm,JP` | 域名含 dmm 时走 JP |
| 2 | `GEOSITE,category-ai-!cn,OpenAI` | 匹配该 AI 域名集时走 OpenAI |
| 3 | `GEOSITE,private,DIRECT` | 私有域名直连 |
| 4 | `GEOIP,LAN,DIRECT,no-resolve` | 局域网 IP 直连，匹配此条时跳过域名解析 |

这四条规则排在订阅规则之前。两个 GeoSite 集合来自本机 GeoSite 数据，LAN 通过 Mihomo 的 GEOIP 规则匹配。重复应用覆写时，同名节点会更新，新增组成员和优先规则各保留一份。

## 在路由器上使用

1. 从本目录复制两个文件到路由器。下面的命令在电脑上执行。

   ```sh
   scp -O apply.rb linkcube.yaml x2:/etc/openclash/custom/
   ```

2. 登录路由器，执行 `chmod 600 /etc/openclash/custom/linkcube.yaml`，编辑这份私人副本。把五个 `REPLACE_...` 值换成原节点链接中的实际值。HK 对应 VLESS 的 UUID、`pbk`、`sid`，US.mega 对应 AnyTLS 密码，US.lodi 对应 Shadowsocks 解码后的密码。只在路由器或私人副本中填写凭据。

3. 在路由器上用订阅副本校验。最后一条命令会输出 Mihomo 的配置检查结果。

   ```sh
   check_dir=$(mktemp -d)
   cp /etc/openclash/config/LinkCube.yaml "$check_dir/LinkCube.yaml" &&
     ruby /etc/openclash/custom/apply.rb "$check_dir/LinkCube.yaml" /etc/openclash/custom/linkcube.yaml &&
     SAFE_PATHS=/usr/share/openclash:/etc/ssl /etc/openclash/core/clash_meta -t -d /etc/openclash -f "$check_dir/LinkCube.yaml"
   ```

4. 校验通过后，在 `/etc/openclash/custom/openclash_custom_overwrite.sh` 的 `exit 0` 前加入下面的调用。保留文件里其他自定义内容。旧版安装若已有调用 `linkcube_nodes.rb` 的 LinkCube 区块，将该区块替换为下面的内容。x2 已使用这个入口。

   ```sh
   if [ "${CONFIG_FILE##*/}" = "LinkCube.yaml" ]; then
       ruby /etc/openclash/custom/apply.rb "$CONFIG_FILE" /etc/openclash/custom/linkcube.yaml || exit 1
   fi
   ```

5. 在 OpenClash 中应用 LinkCube 配置。打开策略组面板，检查节点是否出现在上表对应的组中，再到规则面板核对前四条规则。此后 LinkCube 订阅更新并重新生成运行配置时，会再次执行该覆写。

## 大范围节点超时的自动兜底

[fallback.yaml](fallback.yaml) 控制检测范围、阈值和兜底顺序，[fallback.py](fallback.py) 通过本机 Mihomo 控制接口执行测速和切换。将这两个文件放到 `/etc/openclash/custom/`，再用上面的 `apply.rb` 重新应用配置。它会给每个可手动选择的策略组补入两个兜底节点，跳过 `Bilibili` 和 `DIRECT`。脚本仅在 OpenClash 启用且当前配置为 `LinkCube.yaml` 时运行。

- **判定故障**。每两分钟从 HK、JP、SG、TW、US 各轮换抽取最多 3 个普通节点，排除兜底节点。先测 Google，再用 Cloudflare 复核失败项。至少有 6 个样本、连续两轮至少 70% 失败，才触发全局切换。控制接口报错会中止本轮。
- **选择出口**。优先选择实测可用的 `HK.al`，其次是 `US.mega`。两者都不可用时保留当前选择。兜底期间每轮重新检查出口，可从香港切到美国，也可在香港恢复后切回。
- **恢复和手动调整**。连续两轮至少 70% 的普通样本可用，就恢复各组故障前的选择。期间发现某组已由用户切换时，会保留该组的选择。状态保存在 `/etc/openclash/custom/.linkcube-fallback-state.json`，可跨重启恢复。Bilibili 若手动选了其他策略组，会跟随该组的出口。

脚本需要 Python 3、PyYAML、curl 和 OpenWrt 的 cron。先执行只读检测，输出普通节点的成功数及两个兜底节点的可用状态。

```sh
python3 /etc/openclash/custom/fallback.py --check
```

将下面一行加入路由器的 root crontab，然后执行 `/etc/init.d/cron enable` 和 `/etc/init.d/cron restart`。可用 `logread -e linkcube-fallback` 查看检测、切换和恢复记录。

```cron
*/2 * * * * /usr/bin/python3 /etc/openclash/custom/fallback.py 2>&1 | /usr/bin/logger -t linkcube-fallback
```
