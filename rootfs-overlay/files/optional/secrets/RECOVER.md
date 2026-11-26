# 敏感文件：WiFi 密码（需要 root 才能拉，本次未纳入 MANIFEST）

> **2026-11-26 决定：PSK 不取回。** 密码只有你自己知道，重连时手输一次即可；这份文档留着，是「哪天
> 真要机器化重建、又拿不到密码」时的说明书。把 PSK 提交进 git 是净负资产 —— 除非确定要进私有库，
> 否则让这个目录只剩模板（`.in` + 占位符）就是最省事的状态。

## 为什么这里是空的

`/etc/NetworkManager/system-connections/` 在设备上是 `drwx------ root root`，普通用户连 `ls` 都不行：

```
$ ssh rpduo 'ls /etc/NetworkManager/system-connections'
ls: cannot open directory '/etc/NetworkManager/system-connections': Permission denied
$ ssh rpduo 'nmcli -s -g 802-11-wireless-security.psk con show 欣怡民宿'
（空）
```

所以 overlay 只拿到了这台 WiFi 的**非敏感**字段（已经抄进 `wifi-欣怡民宿.nmconnection.in`）：

| 字段 | 值 |
|---|---|
| connection.id / ssid | 欣怡民宿 |
| uuid | c425228a-eb9c-47da-9f14-0389986cec3d |
| ipv4.method | manual |
| ipv4.addresses | 192.168.110.250/24 |
| ipv4.gateway | 192.168.110.1 |
| ipv4.dns | 192.168.110.1, 223.5.5.5 |
| 802-11-wireless-security.key-mgmt | wpa-psk |
| 802-11-wireless-security.psk-flags | 0（密码明文存在连接文件里，不在 agent 里） |

`psk-flags=0` 意味着：**只要有 root，密码就在文件里躺着，不需要问任何人口头提供**。

## 怎么补齐（在设备上手动做一次，5 秒）

任选一条（都需要设备的 sudo 口令 —— 这就是本次没拉到的唯一原因）：

```bash
# A. 直接把连接文件吐到 stdout，自己贴回本机
ssh -t rpduo 'sudo cat /etc/NetworkManager/system-connections/欣怡民宿.nmconnection'

# B. 只看密码
ssh -t rpduo 'sudo nmcli -s -g 802-11-wireless-security.psk connection show 欣怡民宿'
```

把拿到的内容/密码填进本目录的 `wifi-欣怡民宿.nmconnection.in`（它已经写好了其它字段），
去掉文件名末尾的 `.in`，然后：

```bash
chmod 600 ~/Project/rpduo-linux/rootfs-overlay/files/optional/secrets/wifi-欣怡民宿.nmconnection
```

再在 `../../MANIFEST.tsv` 追一行，让它进入拉取/安装流水线（前缀 `[optional-secret]` = 默认不安装）：

```
/etc/NetworkManager/system-connections/欣怡民宿.nmconnection<TAB>600<TAB>（跑 pull-overlay.sh 自动填）<TAB>[optional-secret] WiFi 连接（含 PSK），只有 --install-secrets 才装
```

（`<TAB>` 是真制表符；mode 先随便填 600，sha 填 `-`，然后 `./pull-overlay.sh` 会因为本地没有该文件而把它从清单里剔掉——
所以顺序是：**先把文件放进 `files/optional/secrets/`，再加 MANIFEST 行，再跑 pull**——注意 pull 是"以设备为准"，
设备上读不到就会删行；真密码文件建议只手工维护、不要纳入 pull 流程，或者给 pull 加一个 `--skip-tag optional-secret` 的思路。）

> 结论：文件名带 `.in` 的是**模板**（占位符 `__REPLACE_WITH_DEVICE_PSK__`，不含真密码，可以进 git）；
> 去掉 `.in` 的才是真文件，含明文密码 —— 提交前想清楚，或者 `.gitignore` 掉它、只在本地保留。

## 如果密码彻底丢了

1. 手机开热点/路由后台看密码；
2. 或者用 `手册.md` 里的静态 IP 命令临时联网（不需要 WiFi 密码也能插 USB 网卡/走串口）；
3. 换一个能拿到的 root 方式（串口/其他系统）读出文件。

## 顺带提醒（同一批"要 root 才能读"的东西，同样没拉，也不建议入库）

| 路径 | 为什么不要 |
|---|---|
| `/etc/shadow` | 设备真实 root 口令哈希；泄露 = 设备被接管 |
| `/home/brejce/.ssh/` | 私钥 |
| `/etc/ssh/ssh_host_*` | 主机密钥：换机就该重新生成，不该复用 |
| `/boot/` | 非 ESP、无 initramfs；内核/引导由 scripts/ 与 手册.md 管 |
| `/etc/**/*.bak` | 11-25 手改留下的卫生残留，不是配置 |
