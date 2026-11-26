# backups/ 资产台账

最后更新：2026-11-26。本目录只放**数据遗产**（原厂分区、应用数据、固件），文本配置在 `rootfs-overlay/`，构建产物在 `kernel/`/`downloads/`。
校验约定：每个资产目录若有 `SHA256SUMS`，进入目录执行 `sha256sum -c SHA256SUMS`（或 `--quiet`）应全部通过。

| 资产 | 路径 | 体积 | 文件数 | 校验状态 | 用途 / 恢复指向 |
|---|---|---|---|---|---|
| 原厂 Android 分区备份（存活） | `stock/` | 16G | 111 个 `*.img` + `SHA256SUMS` + `disk-sda-head.bin`(32768B) | ✅ 2026-11-26 全量 `sha256sum -c` 通过；6 个 `head.bin` 的 GPT 头/条目 CRC 已单独验证 | 系统恢复唯一来源；外层 GPT 写回见 手册 **§8.2**（`bs=4096`，未实测），app 恢复见 手册 **§11** |
| 应用备份（残缺，勿用） | `apps-20261125/` | 7M | 1 个 `.apk` | ⚠ 无校验，残缺 | 11-25 首次拉取中断产物；**不要用于恢复**，保留仅为对照 |
| 应用备份（完整） | `apps-20261125-full/` | 2.1G | 33 个文件 + `SHA256SUMS` | ✅ 33/33 通过（2026-11-26） | Android app 数据恢复；含 `apk/`14 + `data/`14 个 `.tar.zst` + `sdcard/` + `device-info.txt`(487B) + `packages.txt` + `恢复手册.md`（备份时的历史快照，现行流程见 手册 §11） |
| 固件解包 | `fw-extract/` | 192M | — | — | 原厂固件文件解包结果，配合 `firmware/` 暂存树使用 |
| 固件 tar（已空） | `firmware-stock/` | 0 | 0 | — | 占位空目录，可删 |
| `kernel-esp-20261126/` | **ESP 原件快照（39MB，本地）**：`Image.gz` 17,495,650B `736ad80a…`（11-25 原件，解压 `Image` `dbd661cc…`）、`rpduo.dtb` `6eceb25f…`、`initramfs-linux.img` `6212d8b3…` | 从掌机 ESP 只读挂载提取；`SHA256SUMS` 3/3 通过；见该目录 README |

## 应用备份恢复（apps-20261125-full）

```bash
cd backups/apps-20261125-full && sha256sum -c SHA256SUMS --quiet && cd -
# 设备上（Android 侧）：
#   apk/    -> adb install -r 单个安装
#   data/   -> 需 root：tar -xzf <pkg>.tar.zst -C /data/data/<pkg> 逐包恢复（保持 uid/gid）
```

`device-info.txt` 记录了原厂身份（Retroid Pocket Duo / Android 16 / `eng.RPDuo.20261114.082341` / slot `_b` / Magisk 31.1），恢复后可用于核对系统版本。

## 注意

- `backups/` 被 `.gitignore` 排除（大件不入库），本台账与 `DELETED-20261126.md` 是唯一可追溯记录。
- 所有备份**另存一份到外部磁盘**才算安全；本机 `/home` 目前 43% 占用，尚无异地副本（P0 待办）。
