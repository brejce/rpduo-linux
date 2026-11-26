# 07 · iris 固件 `vpu33_p2_s7` 与 Mesa 交叉构建可行性（repo-auditor）

只读调查；未下载大文件、未写设备。产出供 `scripts/build-mesa.sh` 与 iris 修复引用。
审计时仓库已由 lead 清理：`downloads/` 48G→5G（armada 镜像/实验镜像/自编 mesa 残留已删），`.git`、`rootfs-overlay/` 已建。

---

## A. `vpu33_p2_s7.mbn` / 任何 vpu 固件在哪

### A.0 先纠正目标名：驱动实际要的是 `vpu30_p2.mbn`

`kernel/drivers/media/platform/qcom/iris/iris_platform_vpu3x.c:105` 起：

```c
const struct iris_platform_data eliza_data = {
        .firmware_desc_gen2 = &iris_vpu30_p2_gen2_desc,   /* :40 */
        ...
};
```
`iris_vpu30_p2_gen2_desc.fwname = "qcom/vpu/vpu30_p2.mbn"`（:43）。
iris 全部 fwname 只有：`vpu20_p2_gen2_s7 / vpu20_p1 / vpu20_p1_gen2_s6 / vpu20_p4 / vpu30_p4_s6 / vpu30_p4 / vpu30_p1_s7 / vpu30_p2 / vpu33_p4 / vpu35_p4`。
**没有任何 `vpu33_p2_s7` 条目**；DTS 里也没有 vpu 的 `firmware-name`（`eliza-retroidpocket-rpduo.dts` 只给 adsp/cdsp/wpss/aw883xx/zap）。
真机 dmesg 印证（38 次）：
`qcom-iris aa00000.video-codec: Direct firmware load for qcom/vpu/vpu30_p2.mbn failed with error -2`
→ **当前唯一卡点是 `qcom/vpu/vpu30_p2.mbn`；“Eliza 实际用 vpu33_p2_s7” 只出现在 手册 §6/README/审核报告，仓库与上游都找不到证据（未核实来源）**。

### A.1 逐位置结论

| 位置 | 结论 | 证据 |
|---|---|---|
| `firmware/` 仓内暂存树（20 文件 38M） | **无任何 vpu** | `find firmware -iname '*vpu*'` = 空；只有 qcom/eliza 的 adsp/cdsp/zap/jsns/aw883xx + gen71700_sqe/gmu |
| `rootfs/usr/lib/firmware/`（1015M） | **无 qcom/vpu** | `ls rootfs/usr/lib/firmware/qcom/` = `eliza/ gen71700_gmu.bin gen71700_sqe.fw`；grep 到的 vpu 全是无关厂商：amphion/vpu、intel/vpu、mediatek/mt8173/vpu |
| `sysroot/usr/lib/firmware/` | **无 qcom 目录** | `ls -d sysroot/usr/lib/firmware/qcom` 不存在；vpu 同样只有 amphion/intel/mediatek |
| `kernel/` 树 | **无二进制**；只有驱动源码期望名 | 见 A.0；`kernel/firmware/` 不存在 |
| `downloads/mesa-26.3.0.tar.xz`、`openabl/abl_signed-SM8750.elf` | 无关 | — |
| `downloads/alarm-aarch64.tar.gz`（ALARM 基线） | 有 6437 个 `usr/lib/firmware/*`，**无 qcom/vpu** | `tar -tzf … | grep -c 'usr/lib/firmware/'` = 6437，grep vpu/qcom 无命中 |
| `backups/fw-extract/`（192M，原厂固件解包） | **有 vpu 家族，但没有 p2_s7** | `find backups/fw-extract -iname '*vpu*'` 仅 10 个，全在 `vendor/firmware/`：见 A.2 表 |
| `backups/stock/super.img`（12G，原厂 Android dynamic 分区） | 含 `vpu33_4v`，**不含 `vpu33_p2_s7` / `vpu30_p2` / `wpss.mbn`** | 12G 全文件 `grep -a -c -o`：`vpu33_4v`=1、`vpu33_p2_s7`=0、`vpu30_p2`=0、`wpss.mbn`=0；文件头 64B 全 0（非 Android sparse，LP metadata 在偏移 4096，未解析） |
| 真机 `/usr/lib/firmware/qcom/` | **无 `vpu/` 子目录** | `ls -la`：仅 eliza/ + gen71700_gmu/sqe；`find -iname '*vpu*'` 只有 intel/amphion |
| 真机 Android 分区（sda15 = super，12G） | 未另扫（内容同 backups/stock/super.img） | `/dev/sda15` 存在；设备无 lpunpack/simg2img |
| 联网（GitHub API，2 次） | Armada 上游**有 `qcom/vpu/`，但只有 1 个文件 `vpu30_p4.mbn` 2,306,664 B** | `https://api.github.com/repos/armada-os/armada/contents/system_files/usr/lib/firmware/qcom/vpu` → `[{vpu30_p4.mbn, size 2306664}]`；其 `qcom/` 下另有 eliza/、sm8750/ 等目录（本文未展开） |

### A.2 `backups/fw-extract/vendor/firmware/` 的 vpu 家族（原厂 Android 解包，全部保留）

| 文件 | 字节 | sha256（前 16） | 备注 |
|---|---:|---|---|
| `vpu20_1v.mbn` | 2,028,516 | — | 20 代 1 路 |
| `vpu20_1v_unsigned.mbn` | 2,028,516 | — | 同尺寸（未签名副本） |
| `vpu20_4v.mbn` | 2,033,188 | — | |
| `vpu20_4v_unsigned.mbn` | 2,033,188 | — | |
| `vpu30_2v.mbn` | 2,360,008 | `315c19c5a1a49b87…` | **Android 命名 `_2v` = 2 路；疑对应内核 `vpu30_p2`（未验证）** |
| `vpu30_2v_unsigned.mbn` | 2,354,472 | `ea5ca88b6d875627…` | |
| `vpu33_4v.mbn` | 2,327,240 | `b07f0d7d4370e9ae…` | super.img 里可搜到该名 |
| `vpu33_4v_unsigned.mbn` | 2,321,464 | `1a7a1bf2680434cc…` | |
| `vpu35_4v.mbn` | 2,417,352 | — | |
| `vpu35_4v_unsigned.mbn` | 2,412,056 | — | |

> 命名规律：Android `vpuXX_Nv`（N=vector/pipe 数）↔ 内核 `vpuXX_pN`。Eliza 的 `num_vpp_pipe = 2`（`eliza_data`），所以 Android 侧对应件是 **`vpu30_2v.mbn`**，不是 4v。

### B. 要拿到 `vpu30_p2.mbn`（= 文档所称 vpu33_p2_s7）还差什么

1. **仓库内无解**：上述 10 个位置全部查过，唯一「像」的是 `backups/fw-extract/vendor/firmware/vpu30_2v.mbn`（2,360,008 B）。
   最省的实验路径（**需刷设备验证，本轮未做**）：把它复制成
   `rootfs/usr/lib/firmware/qcom/vpu/vpu30_p2.mbn`（或 signed 版），起 iris 看是否仍 `-2`/`core init failed`。
   风险：签名/段布局可能与内核 HFI 期望不符；`iris_vpu30_p2_gen2_desc` 用的是 **gen2 HFI**，`_2v` 若对不上会报 `firmware download failed`。
2. **原厂 Android 分区**：stock `super.img` 的 vendor 里**没有** `vpu30_p2.mbn` 也没有 `vpu33_p2_s7.mbn`（已全盘 grep），所以「从原厂 vendor 抽」这条路对本文件不成立（对 wpss/ath12k 成立，那些已抽出）。
3. **上游 linux-firmware**：没有 qcom/vpu 任何文件（rootfs/sysroot 两套 linux-firmware 均为 0），所以 `pacman -S linux-firmware` 不会带来。
4. **Armada 上游仓库**：`system_files/usr/lib/firmware/qcom/vpu/` 目前只有 `vpu30_p4.mbn`（2,306,664 B），不是 p2，也不是 p2_s7。
   URL：`https://raw.githubusercontent.com/armada-os/armada/main/system_files/usr/lib/firmware/qcom/vpu/vpu30_p4.mbn`（可访问性未验，脚本里 fetch 走 raw.githubusercontent 需代理，见 `scripts/fetch-armada-firmware.sh`）。
   → 下一步值得查的是 Armada 的 `qcom/eliza/` 与 `qcom/sm8750/` 目录内容（本次联网额度用完，**未查**）。
5. **文档口径修正建议**：手册 §6 的「Eliza 实际用 vpu33_p2_s7」应改为
   「内核 iris 驱动对 Eliza 请求 `qcom/vpu/vpu30_p2.mbn`（`iris_platform_vpu3x.c`），该文件不在原厂 vendor/linux-firmware/Armada 现有文件里；Android 侧最接近的是 `vpu30_2v.mbn`（2,360,008 B），待验证」。
6. 若最终必须用 `vpu33_p2_s7.mbn` 这个名字，则同时要改内核 `eliza_data.firmware_desc_gen2`（新增 desc + fwname）并重编内核/模块——工作量远大于验证 `vpu30_2v`。**当前内核（Image.gz / 模块）已带 eliza 支持，无需补丁，只差文件。**

---

## C. Mesa 交叉构建可行性（供 `scripts/build-mesa.sh`）

### C.1 环境现状

| 项 | 状态 |
|---|---|
| 源码 | `downloads/mesa-26.3.0.tar.xz` 91,611,588 B；顶层 `mesa-26.3.0/`；含 `src/gallium/drivers/freedreno/`（218 文件）与 `src/freedreno/vulkan/`（89 文件，即 Turnip）✅ |
| 交叉工具链 | 宿主 `clang 23.1.5`、`ld.lld 23.1.5`、`llvm-ar/llvm-strip/llvm-ranlib` 全在 ✅；`aarch64-cross.ini` 配 `--target=aarch64-linux-gnu` + `--sysroot=sysroot` + gcc 16.1.1 路径（`sysroot/usr/lib/gcc/aarch64-unknown-linux-gnu/16.1.1` 存在 ✅）+ `pkg_config_libdir` |
| 构建设备工具 | `meson 1.12.1`、`ninja` ✅、`python3` + `mako 1.4.3` + `yaml` ✅；`wayland-scanner 1.26`、`glslang` 在宿主 ✅ |
| sysroot 已有 | `libdrm 2.4.134`（含 `libdrm_freedreno.pc`）、`wayland-client/server/egl 1.26`、`wayland-protocols 1.50`、`expat 2.8.2`、`zlib 1.3.2`、`libzstd.pc`+头 ✅、`libelf`、`libudev`、gcc 16.1.1 |
| sysroot 缺口 | **X11/XCB 全缺**（无 `x11.pc/xcb.pc/libX11.so/include/X11`）；**libglvnd 缺**（无 `libglvnd.pc`）；`libpng/libxml2` 也不需要（freedreno 用不到） |
| 旧构建残留 | 无：`downloads/mesa-backup|mesa-probe|pkgs` 已删、`.mesonvenv` 已删、`sysroot` 无 `libgallium*`、`/tmp/mesa-26.3.0` 已不在、仓库无 `build/`。**全新构建** |
| 真机现状 | `mesa 1:26.3.1-3`、`vulkan-freedreno 1:26.3.1-3`、`libdrm 2.4.134`、`wayland 1.26.0`、`libglvnd 1.7.0`；`eglinfo` 正常出 EGL 1.5/GBM/wayland 平台，A722 已被 26.3.1 支持 ✅ |

### C.2 关键坑（决定 `-D` 参数）

1. **必须启用 X11（或 `glx=dri`），否则没有 `msm_dri.so`**
   源码取证：`mesa-26.3.0/src/meson.build:420`
   ```meson
   if with_gallium
     if with_glx == 'dri' or with_platform_x11
       subdir('gallium/targets/dril')
   ```
   `targets/dril/meson.build` 里 `dril_dri` 会为 freedreno 生成 `msm_dri.so`、`kgsl_dri.so` 软链（`dril_drivers` 列表）。
   纯 Wayland（`-Dplatforms=wayland -Dglx=disabled`）→ **不构建 dril → dri/ 空 → EGL/GBM 起不来**（与 REVIEW-外部方案核对.md §五最后一条一致）。
   → 必须先把 X11 开发包装进 sysroot，再 `-Dplatforms=wayland,x11 -Dglx=dri`（对齐 Arch 打包）。
   需补进 sysroot 的 ALARM 包（aarch64，`pacman -r`/fakeroot 方式同 `setup-desktop.sh`）：
   `libx11 libxcb libxext libxfixes libxdamage libxrandr libxshmfence libxxf86vm xorgproto`（`xcb-util-keysyms` 仅 Vulkan 层需要，可省；`libglvnd` 视 glvnd 开关）。
2. **`glvnd` 开关**：真机 EGL 是 glvnd 结构（`libEGL.so.1.1.0` + `libEGL_mesa.so.0` + `/usr/share/glvnd/egl_vendor.d/50_mesa.json`）。
   要 1:1 复刻 Arch 行为需 `-Dglvnd=enabled` 且 sysroot 补 `libglvnd`；图省事可 `-Dglvnd=disabled`（mesa 自己装 `libEGL.so.1`，会替换 glvnd 的 dispatch，风险是其它 glvnd 消费者行为变化，本机只有 mesa，**可能**可行，未验证）。
3. **Vulkan ICD 的 `library_path`**：`src/vulkan/meson.build:2548` `vulkan_icd_lib_path = prefix / libdir`。
   `-Dprefix=/usr`（必须，默认 `/usr/local` 就会生成 `/usr/local/lib/...`，即 REVIEW 说的坑）。
   manifest 文件名：`-Dvulkan-manifest-per-architecture=false` → `freedreno_icd.json`（与 Arch/真机一致）；
   默认 `true` → `freedreno_icd.aarch64.json`。真机用的是前者（相对路径 `libvulkan_freedreno.so`，能加载，**不必**强行改绝对路径）。
4. **不需要 LLVM/libclc**：freedreno/turnip 走 NIR，`-Dllvm=disabled`；`libclc` 不装（aarch64-cross.ini 注释也是这个意思）。
5. **zstd**：sysroot 有 `libzstd.pc` + 头 → 可保持默认 `enabled`（省不掉也无害）。
6. 无 `exe_wrapper`：`aarch64-cross.ini` 有 `needs_exe_wrapper = true` 但没给 wrapper；mesa 不在构建期跑目标程序，OK。

### C.3 建议的 `meson setup`（可直接抄进 `build-mesa.sh`）

```bash
meson setup build --cross-file ../aarch64-cross.ini \
  -Dprefix=/usr -Dlibdir=lib \
  -Dplatforms=wayland,x11 -Dglx=dri \
  -Dgbm=enabled -Degl=enabled -Dgles1=disabled -Dgles2=enabled \
  -Dgallium-drivers=freedreno -Dvulkan-drivers=freedreno \
  -Dfreedreno-kmds=msm \
  -Dllvm=disabled \
  -Dvulkan-manifest-per-architecture=false \
  -Dvideo-codecs= -Dvalgrind=disabled -Dlibunwind=disabled \
  -Dbuildtype=release -Db_lto=false
meson compile -C build
DESTDIR=$PWD/stage meson install -C build --no-rebuild
```
（`-Dglvnd=enabled` 仅当 sysroot 补了 libglvnd；否则用 `-Dglvnd=disabled`。`-Dvideo-codecs=` 若 meson 报不接受则去掉该行，默认即可。）

### C.4 预期产物（build → stage 落位）

| 产物 | build 路径（26.3 布局） | 安装到 |
|---|---|---|
| Gallium 驱动库 | `src/gallium/libgallium-26.3.0.so`（实际名以 `find build -name 'libgallium*'` 为准） | `/usr/lib/` |
| DRI 多驱动 | `src/gallium/targets/dril/libdril_dri.so` + 生成的 `msm_dri.so` 软链（`install_megadrivers.py`） | `/usr/lib/dri/` |
| Turnip | `src/freedreno/vulkan/libvulkan_freedreno.so` | `/usr/lib/` |
| EGL | `src/egl/libEGL.so*`（glvnd 开启时是 mesa vendor 库） | `/usr/lib/` + `/usr/share/glvnd/egl_vendor.d/50_mesa.json` |
| GBM | `src/gbm/libgbm.so*` + `gbm/dri_gbm.so`（`-Dgbm-backends-path`） | `/usr/lib/`、`/usr/lib/gbm/` |
| Vulkan ICD | `src/freedreno/vulkan/freedreno_icd.json` | `/usr/share/vulkan/icd.d/` |

对照真机现有文件（全部 26.3.1，可作为落位校验清单）：
`/usr/lib/libgallium-26.3.1-arch1.3.so` 54,259,640、`/usr/lib/libvulkan_freedreno.so` 14,758,520、`/usr/lib/libgbm.so.1.0.0` 67,616、`/usr/lib/libEGL_mesa.so.0.0.0` 395,976、`/usr/lib/dri/libdril_dri.so` + `msm_dri.so -> libdril_dri.so`、`/usr/share/glvnd/egl_vendor.d/50_mesa.json`、`/usr/share/vulkan/icd.d/freedreno_icd.json`。

### C.5 `mesa-PKGBUILD-x86.ref`（23,361 B）是什么

Arch 官方 `mesa` PKGBUILD 的快照（x86_64 参考版；带 ALARM 改动注释：`-D intel-rt=disabled`、`-D teflon=true`）。用途：**查 Arch 的 split-package 布局、makedepends 全表、meson 选项与文件归属**，不能直接用于交叉构建（`arch=x86_64`、依赖 `arch-meson`/`lib32` 体系）。
对本任务有用的信息：`package_vulkan-freedreno()` 用 `_pick vkfdreno usr/share/vulkan/icd.d/freedreno_icd.json` 验证了 ICD 文件名；makedepends 里 X11 子集即 C.2 清单。

### C.6 结论

- **能交叉构建**：工具链、meson/ninja、mako、libdrm/wayland/wayland-protocols/expat/zlib/zstd 全齐；源码含 freedreno+turnip。
- **必须先补 sysroot**：X11/XCB 开发文件（否则没有 dri 驱动模块），以及按需 libglvnd。这是 `build-mesa.sh` 前置步骤，否则 `meson setup` 不会报错（glx 静默 disabled），而是**产物缺 `dri/msm_dri.so`**，装到设备后 EGL/GBM 全挂——务必在脚本末尾 `test -e build/.../msm_dri.so` 做失败断言。
- **必要性提醒**：真机已在跑发行版 `mesa 26.3.1-3`（A722 支持、EGL/GBM/Vulkan 已验证可用）。自编 26.3.0 是**降级**，只有「要打 freedreno 补丁 / 脱离发行版更新」时才需要。build-mesa.sh 建议默认只构建不安装，并校验 `dri/msm_dri.so` 存在。

---

## 附：本次未能核实

- Armada `qcom/eliza/`、`qcom/sm8750/` 目录是否含 vpu 固件（联网额度用尽，只查了 `qcom/` 与 `qcom/vpu/` 两个目录列表）。
- `vpu30_2v.mbn` 重命名为 `vpu30_p2.mbn` 是否能被 iris gen2 HFI 接受（需刷机验证，本轮只读）。
- `super.img` 的 LP metadata 未解析（12G 文件头 64B 全 0，非 sparse；vendor 等子分区未单独挂载验证，仅靠全盘 grep 证明文件名有无）。
