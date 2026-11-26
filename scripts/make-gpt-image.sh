#!/usr/bin/env bash
# 打完整 GPT 镜像：Arch Linux ARM 根，供 OpenABL 的 NestedDisk 裸写进 userdata 后引导。
#
# 关键设计（都是被实测逼出来的，改之前先读）：
#   1. GPT 不是 MBR —— NestedDiskFind 要求 "GPT with valid CRCs"
#   2. 全流程 512 字节扇区 —— parted 记 LBA 按 512，dd 必须用同一个 bs，否则偏移差 8 倍
#   3. 自带 initramfs —— 镜像写在 userdata 分区里，内核不扫描「分区内的分区表」，
#      所以 initramfs 必须自己 losetup -P 出内层分区再 mount
#   4. USB 串口 debug —— 这台机器没有串口针脚，黑屏时无法诊断；
#      initramfs 里起 configfs gadget ACM，给主机一个 /dev/ttyACM*，所有日志打到那里
#
# 只生成镜像文件，不碰设备。
# 用法: bash scripts/make-gpt-image.sh [输出镜像] [root 分区 MiB]   # FORCE=1 允许覆盖已有镜像
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/downloads/rpduo-gpt.img}"
ROOT_MIB="${2:-5120}"
BOOT_MIB="${BOOT_MIB:-256}"
BOOT_BYTES=$((BOOT_MIB*1024*1024))   # 非 TEST_MODE 的 init 里当 root 分区字节偏移（heredoc 占位符）
SECTOR=512
TEST_MODE="${TEST_MODE:-0}"        # 1 = 引导测试镜像（不 switch_root，进 rescue+USB 串口）
FORCE="${FORCE:-0}"                # 1 = 允许覆盖已存在的输出镜像
KVER=7.3.0

# 覆盖保护：truncate 一行就能毁掉 downloads/ 里十几 GB 的旧镜像，必须在碰任何文件之前拦下
if [ -b "$OUT" ]; then
  echo "❌ 拒绝写块设备: $OUT（本脚本只生成镜像文件；刷机请走 fastboot）"; exit 1
fi
if [ -e "$OUT" ] && [ "$FORCE" != 1 ]; then
  echo "❌ 输出已存在: $OUT"
  echo "   默认不覆盖，以免误毁旧镜像。确认要重建："
  echo "     FORCE=1 bash scripts/make-gpt-image.sh \"$OUT\" [root MiB]"
  echo "   或换一个输出路径。"
  exit 1
fi

R="$ROOT/rootfs"
K="$ROOT/kernel/arch/arm64/boot"
DTB="$K/dts/qcom/eliza-retroidpocket-rpduo.dtb"
say() { printf '\n== %s ==\n' "$*"; }

for f in "$K/Image.gz" "$DTB"; do
  [ -s "$f" ] || { echo "❌ 缺 $f"; exit 1; }
done
[ "$TEST_MODE" = 1 ] || [ -s "$R/etc/os-release" ] || { echo "❌ rootfs 不完整"; exit 1; }
# 依赖不止 mkfs/cpio：fakeroot 决定属主、debugfs 修 /home 属主、readelf 抓依赖、
# truncate 建镜像、od 读 magic、gzip 压 initramfs。缺一个都会在中途炸，先一次查完。
missing=()
for t in mke2fs mkfs.vfat mcopy parted cpio fakeroot debugfs readelf truncate od gzip; do
  command -v "$t" >/dev/null || missing+=("$t")
done
[ ${#missing[@]} -eq 0 ] || {
  echo "❌ 缺工具: ${missing[*]}"
  echo "   Arch: pacman -S e2fsprogs dosfstools mtools parted cpio fakeroot binutils coreutils gzip"
  exit 1
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ---------- 公共：USB 串口 gadget 脚本 ----------
# 这台机器 USB 是 dwc3 dual-role，做成 ACM gadget 后主机侧出现 /dev/ttyACM0。
# 内核没有串口针脚可接，这是黑屏时唯一能拿到日志的通道。
cat > "$WORK/usbdebug.sh" <<'USBD'
#!/bin/busybox sh
# 起 USB 串口（CDC-ACM）。CONFIG_USB_CONFIGFS=m 是模块，必须先 modprobe，
# 否则 /dev/ttyGS0 永远不会出现（这个坑已让一次实测完全没日志）。
usb_debug_start() {
  modprobe libcomposite 2>/dev/null
  modprobe usb_f_acm 2>/dev/null
  mount -t configfs none /sys/kernel/config 2>/dev/null
  [ -d /sys/kernel/config/usb_gadget ] || return 1
  G=/sys/kernel/config/usb_gadget/g1
  mkdir -p "$G" 2>/dev/null
  echo 0x1d6b > "$G/idVendor"  2>/dev/null
  echo 0x0104 > "$G/idProduct" 2>/dev/null
  mkdir -p "$G/strings/0x409" 2>/dev/null
  echo "rpduo" > "$G/strings/0x409/serialnumber" 2>/dev/null
  echo "RetroidPocket" > "$G/strings/0x409/manufacturer" 2>/dev/null
  echo "Linux Console" > "$G/strings/0x409/product" 2>/dev/null
  mkdir -p "$G/configs/c.1/strings/0x409" 2>/dev/null
  echo "acm" > "$G/configs/c.1/strings/0x409/configuration" 2>/dev/null
  mkdir -p "$G/functions/acm.usb0" 2>/dev/null
  ln -sf "$G/functions/acm.usb0" "$G/configs/c.1/" 2>/dev/null
  for udc in /sys/class/udc/*; do
    [ -e "$udc" ] || continue
    echo "$(basename "$udc")" > "$G/UDC" 2>/dev/null && return 0
  done
  return 1
}

usb_debug_console() {
  sleep 1
  [ -c /dev/ttyGS0 ] || return 1
  exec >/dev/ttyGS0 2>&1 </dev/ttyGS0
  echo
  echo "==== rpduo: 日志已切到 USB 串口 /dev/ttyGS0（主机侧 /dev/ttyACM0）===="
}
USBD

say "1. initramfs"
IR="$WORK/ir"
mkdir -p "$IR"/{bin,dev,proc,sys,usr/lib,usr/bin,newroot,tmp,sys/kernel/config}
# 关键：ld-linux 的默认搜索路径只有 /usr/lib，没有 /lib。
# 库必须放 /usr/lib，/lib 做成符号链接（跟 Arch 一致）。
# 踩过坑：库放在真目录 /lib 里，busybox 会报 "libcrypt.so.2: cannot open"
# 然后内核 panic "Attempted to kill init" → 开机黑屏（QEMU 复现）
ln -s usr/lib "$IR/lib"

BB="$R/usr/lib/initcpio/busybox"
cp "$BB" "$IR/bin/busybox"; chmod +x "$IR/bin/busybox"

# 依赖库从 ELF 的 NEEDED 自动抓，不手写列表（手写漏过 libcrypt.so.2）
# 递归抓依赖：mount 需要 libblkid，libblkid 又可能要别的。
# 只抓一层会漏（QEMU 实测：mount 起不来因为 libblkid.so.1 没进来）
add_deps() {
  local bin="$1" lib found p cand
  for lib in $(readelf -d "$bin" 2>/dev/null | awk -F'[][]' '/NEEDED/{print $2}'); do
    [ -e "$IR/usr/lib/$lib" ] && continue
    found=""
    for p in "$R/usr/lib" "$R/lib"; do
      [ -e "$p/$lib" ] && { found="$p/$lib"; break; }
      for cand in "$p"/${lib%.so*}*; do
        [ -e "$cand" ] && { found="$cand"; break 2; }
      done
    done
    if [ -n "$found" ]; then
      cp -L "$found" "$IR/usr/lib/"
      add_deps "$found"          # 递归
    else
      echo "   ⚠️ 缺依赖 $lib"
    fi
  done
}
add_deps "$BB"
# busybox 的 interpreter 写死了 /lib/ld-linux-aarch64.so.1，符号链接下来就行
[ -e "$IR/usr/lib/ld-linux-aarch64.so.1" ] || \
  cp -L "$R/usr/lib/ld-linux-aarch64.so.1" "$IR/usr/lib/" 2>/dev/null

# initcpio 的 busybox 是精简版：没有 mount applet（只有 umount），也没有 switch_root。
# 必须把 util-linux 的真 mount 链进来，否则 init 里所有挂载全失败（QEMU 实测：mount: applet not found）
for b in mount; do
  if [ -x "$R/usr/bin/$b" ]; then
    cp -L "$R/usr/bin/$b" "$IR/bin/$b"
    add_deps "$R/usr/bin/$b"
  fi
done
# switch_root: busybox 有 run-init 可用（语义等价），但先看真 switch_root 在不在
[ -x "$R/usr/bin/switch_root" ] && { cp -L "$R/usr/bin/switch_root" "$IR/bin/"; add_deps "$R/usr/bin/switch_root"; }

# losetup + 512B 逻辑扇区：initcpio 的 busybox 1.36 只有 -P/-o，没有 --sector-size（真机已核实），
# 而镜像里的内层 GPT 必须按 512B 解析。优先把 util-linux 的 losetup 拷进 initramfs；
# 真没有才退回 busybox -P（内核 loop 默认也是 512，只是没法显式钉死）。
LOSETUP_ARGS="-P"
if [ -x "$R/usr/bin/losetup" ]; then
  cp -L "$R/usr/bin/losetup" "$IR/bin/losetup"
  add_deps "$R/usr/bin/losetup"
  # 依赖没抓全的话真 losetup 在 initramfs 里根本起不来，那还不如 busybox —— 校验后再决定
  LOSETUP_OK=1
  for lib in $(readelf -d "$R/usr/bin/losetup" | awk -F'[][]' '/NEEDED/{print $2}'); do
    [ -e "$IR/usr/lib/$lib" ] || { LOSETUP_OK=0; echo "   ⚠ initramfs 缺 $lib"; }
  done
  if [ "$LOSETUP_OK" = 1 ]; then
    LOSETUP_ARGS="--sector-size $SECTOR -P"
    echo "   initramfs: util-linux losetup（--sector-size $SECTOR）"
  else
    rm -f "$IR/bin/losetup"
    echo "   ⚠ util-linux losetup 依赖不全，退回 busybox -P（无法显式 512 扇区）"
  fi
else
  echo "   ⚠ initramfs: 无 util-linux losetup，退回 busybox -P（无法显式 512 扇区）"
fi
cp "$WORK/usbdebug.sh" "$IR/bin/usbdebug.sh"; chmod +x "$IR/bin/usbdebug.sh"

if [ "$TEST_MODE" = 1 ]; then
  for a in sh mkdir cat echo ls sleep uname dmesg poweroff tr modprobe; do
    [ -e "$IR/bin/$a" ] || ln -sf busybox "$IR/bin/$a"
  done
  cat > "$IR/init" <<'EOF'
#!/bin/busybox sh
# 不要用 busybox --install：它会把真 mount 覆盖成指向 busybox 的链接
# （initcpio busybox 没有 mount applet → applet not found）
for a in $(/bin/busybox --list); do [ -e "/bin/$a" ] || /bin/busybox ln -sf busybox "/bin/$a"; done
export PATH=/bin
mount -t proc  none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null
. /bin/usbdebug.sh
usb_debug_start
echo
echo "==================================================="
echo "  BOOT TEST OK —— OpenABL 引导了这个 GPT 镜像"
echo "==================================================="
echo "kernel  : $(uname -r)"
echo "cmdline : $(cat /proc/cmdline)"
for d in /proc/device-tree/model /sys/firmware/devicetree/base/model; do
  [ -e "$d" ] && echo "dtb     : $(cat "$d")"
done
echo "--- 块设备 ---"
ls -l /dev/sd* 2>/dev/null | head
usb_debug_console
sleep 8
echo "进 rescue shell。'poweroff -f' 关机回 OpenABL 菜单。"
exec /bin/sh
EOF
else
  for a in sh mkdir cat echo ls sleep modprobe blkid poweroff; do
    [ -e "$IR/bin/$a" ] || ln -sf busybox "$IR/bin/$a"
  done
  # 内核模块：loop 要能建、udev 不在时靠 modprobe 手动加载 UFS/PHY
  cp -r "$R/usr/lib/modules" "$IR/usr/lib/"
  cat > "$IR/init" <<'INITEOF'
#!/bin/busybox sh
# 不要用 busybox --install：它会把真 mount 覆盖成指向 busybox 的链接
# （initcpio busybox 没有 mount applet → applet not found）
for a in $(/bin/busybox --list); do [ -e "/bin/$a" ] || /bin/busybox ln -sf busybox "/bin/$a"; done
export PATH=/bin
mount -t proc  none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev 2>/dev/null
. /bin/usbdebug.sh
usb_debug_start
LOG=/dev/ttyGS0

say() { echo "$*" | tee -a $LOG 2>/dev/null || echo "$*"; }

say "== rpduo initramfs 启动 =="
say "kernel: $(uname -r)"
say "cmdline: $(cat /proc/cmdline)"

# 等 UFS 控制器就绪
i=0; while [ $i -lt 20 ]; do i=$((i+1));
  [ -b /dev/sda ] || [ -b /dev/vda ] && break
  sleep 0.5
done
say "块设备: $(ls /dev/sd* /dev/vd* 2>/dev/null)"

# 镜像在 userdata 分区内；内核不扫描「分区内的分区表」，必须自己 losetup -P
ROOTDEV=""
# 真机 UFS 是 /dev/sda；QEMU 验证时是 /dev/vda；SD 卡是 /dev/mmcblk0
for base in /dev/sda17 /dev/sda /dev/vda17 /dev/vda /dev/mmcblk0p17 /dev/mmcblk0; do
  [ -b "$base" ] || continue
  modprobe loop 2>/dev/null
  LOOP=$(losetup -f 2>/dev/null) || continue
  losetup @LOSETUP_ARGS@ "$LOOP" "$base" 2>/dev/null || continue
  say "losetup $base -> $LOOP"
  sleep 0.5
  for p in ${LOOP}p2 ${LOOP}p1; do
    [ -b "$p" ] || continue
    if mount -t ext4 -o rw "$p" /newroot 2>/dev/null; then
      [ -x /newroot/usr/bin/bash ] && { ROOTDEV="$p"; break 2; }
      umount /newroot 2>/dev/null
    fi
  done
  # losetup -P 没生成分区节点时，退回：在第二个 loop 上按字节偏移建视图再挂。
  # （mount -o offset= 只对普通文件自动 loop 生效，对 /dev/sdaX、/dev/loopN 这类块设备无效）
  if [ -z "$ROOTDEV" ]; then
    ROOT_LOOP=$(losetup -f 2>/dev/null) || ROOT_LOOP=""
    if [ -n "$ROOT_LOOP" ] && losetup @LOSETUP_ARGS@ -o @BOOT_BYTES@ "$ROOT_LOOP" "$base" 2>/dev/null; then
      if mount -t ext4 -o rw "$ROOT_LOOP" /newroot 2>/dev/null && [ -x /newroot/usr/bin/bash ]; then
        ROOTDEV="$ROOT_LOOP+offset"
      else
        umount /newroot 2>/dev/null
      fi
    fi
  fi
  [ -n "$ROOTDEV" ] && break
done

if [ -z "$ROOTDEV" ]; then
  say "!!! 根分区挂载失败"
  say "可用块设备: $(ls -l /dev/sd* /dev/loop* 2>/dev/null | head -20)"
  say "=== 进 rescue shell（USB 串口可交互）==="
  usb_debug_console
  exec /bin/sh
fi

say "根分区已挂载: $ROOTDEV -> /newroot"
umount /proc /sys /dev 2>/dev/null
exec switch_root /newroot /sbin/init
INITEOF
fi
# 引号 heredoc 不展开变量，占位符在这里替换成真实值
sed -i -e "s/@BOOT_BYTES@/${BOOT_BYTES}/g" -e "s/@LOSETUP_ARGS@/${LOSETUP_ARGS}/g" "$IR/init"
chmod +x "$IR/init"
( cd "$IR" && find . | cpio -o -H newc --quiet | gzip -9 ) > "$WORK/initramfs-linux.img"
printf '   initramfs %s\n' "$(du -h "$WORK/initramfs-linux.img" | cut -f1)"

say "2. boot 分区树（BLS）"
mkdir -p "$WORK/boot/loader/entries"
printf 'timeout 3\neditor no\ndefault arch.conf\n' > "$WORK/boot/loader/loader.conf"
cat > "$WORK/boot/loader/entries/arch.conf" <<'EOF'
title Arch Linux ARM (Retroid Pocket Duo)
linux /Image.gz
initrd /initramfs-linux.img
devicetree /rpduo.dtb
# fbcon=rotate:3 逆时针 90° 让上屏正立；下屏无 rotation 属性会拉低 fbcon 到不旋转，故 DSI-2:d 关掉
# loglevel=1 避免音频/视频固件缺失的报错把 login 提示冲掉
options usbcore.autosuspend=-1 fbcon=rotate:3 video=DSI-2:d root=PARTLABEL=archroot rootwait rw loglevel=1 console=tty0 allow_mismatched_32bit_el0
EOF
cp "$K/Image.gz" "$WORK/boot/Image.gz"
cp "$DTB"        "$WORK/boot/rpduo.dtb"
cp "$WORK/initramfs-linux.img" "$WORK/boot/initramfs-linux.img"

say "3. 分区文件"
mkfs.vfat -F 32 -n BOOT -C "$WORK/boot.img" $((BOOT_MIB*1024)) >/dev/null
mcopy -i "$WORK/boot.img" -s "$WORK/boot/loader" "$WORK/boot/Image.gz" \
      "$WORK/boot/rpduo.dtb" "$WORK/boot/initramfs-linux.img" "::/"

if [ "$TEST_MODE" = 1 ]; then
  mkdir -p "$WORK/rootdir"; echo "boot test image" > "$WORK/rootdir/README"
  fakeroot -- mke2fs -q -t ext4 -L archroot -m 1 -d "$WORK/rootdir" "$WORK/root.img" $((8*1024))
else
  fakeroot -- mke2fs -q -t ext4 -L archroot -m 1 -d "$R" "$WORK/root.img" $((ROOT_MIB*1024))

  # fakeroot 会把所有者的 uid 1000 报成 0，导致 /home/alarm 变成 root:root，
  # 登录后 pwd 报 "Permission denied"。mke2fs 之后用 debugfs 把 1000 改回去。
  # 已知这类路径只有 /home/alarm 下的（rootfs 其余都是 root）。
  say "3b. 修正 /home/alarm 属主（fakeroot 的坑）"
  ALARM_UID=$(awk -F: '$1=="alarm"{print $3}' "$R/etc/passwd")
  ALARM_GID=$(awk -F: '$1=="alarm"{print $4}' "$R/etc/passwd")
  if [ -n "$ALARM_UID" ] && [ "$ALARM_UID" != 0 ]; then
    while IFS= read -r f; do
      rel="${f#$R}"
      debugfs -w -R "sif \"$rel\" uid $ALARM_UID" "$WORK/root.img" >/dev/null 2>&1
      debugfs -w -R "sif \"$rel\" gid $ALARM_GID" "$WORK/root.img" >/dev/null 2>&1
    done < <(find "$R/home" -uid "$ALARM_UID" 2>/dev/null)
    echo "   已修正 $(find "$R/home" -uid "$ALARM_UID" 2>/dev/null | wc -l) 个路径 -> $ALARM_UID:$ALARM_GID"
  fi
fi

say "4. 拼装 GPT 镜像（统一 ${SECTOR} 字节扇区）"
BOOT_SECT=$((BOOT_MIB*1024*1024/SECTOR))
[ "$TEST_MODE" = 1 ] && ROOT_MIB=8
ROOT_SECT=$((ROOT_MIB*1024*1024/SECTOR))
START=2048
TOTAL=$(( (START + BOOT_SECT + ROOT_SECT + 2048) * SECTOR ))
TOTAL=$(( ((TOTAL + 4095)/4096)*4096 ))
truncate -s "$TOTAL" "$OUT"

parted -s "$OUT" unit s mklabel gpt
parted -s "$OUT" unit s mkpart ESP      fat32 $START               $((START+BOOT_SECT-1))
parted -s "$OUT" unit s set 1 esp on
parted -s "$OUT" unit s mkpart archroot ext4  $((START+BOOT_SECT)) $((START+BOOT_SECT+ROOT_SECT-1))
dd if="$WORK/boot.img" of="$OUT" bs=$SECTOR seek=$START               conv=notrunc status=none
dd if="$WORK/root.img" of="$OUT" bs=$SECTOR seek=$((START+BOOT_SECT)) conv=notrunc status=none

say "5. 自校验（GPT 声称的 ESP 起点必须真的躺着 FAT 头）"
ESP_BYTES=$(parted -s -m "$OUT" unit B print 2>/dev/null | awk -F: '/^1:/{print $2}' | tr -d 'B')
MAGIC=$(dd if="$OUT" bs=1 skip="$ESP_BYTES" count=2 status=none | od -A n -t x1 | tr -d ' \n')
if [ "$MAGIC" = "eb58" ] || [ "$MAGIC" = "eb3c" ]; then
  echo "✅ GPT→ESP 偏移正确（offset=$ESP_BYTES, magic=0x$MAGIC）"
else
  echo "❌ 偏移错位：GPT 说 ESP 在 $ESP_BYTES，那里是 0x$MAGIC"; exit 1
fi

say "6. 自校验（root 分区起点 +0x438 必须是 ext4 magic 53ef）"
ROOT_BYTES=$(parted -s -m "$OUT" unit B print 2>/dev/null | awk -F: '/^2:/{print $2}' | tr -d 'B')
# 用 od -j 跳着读，不整段读（镜像 5 GB，dd bs=1 逐字节算偏移太慢）
EXT4_MAGIC=$(od -A n -t x1 -j $((ROOT_BYTES + 0x438)) -N 2 "$OUT" | tr -d ' \n')
if [ "$EXT4_MAGIC" = "53ef" ]; then
  echo "✅ root 分区 ext4 magic 正确（offset=$ROOT_BYTES +0x438, magic=0x$EXT4_MAGIC）"
else
  echo "❌ root 分区偏移错位：GPT 说 archroot 在 $ROOT_BYTES，+0x438 处是 0x$EXT4_MAGIC（期望 53ef）"; exit 1
fi

say "完成"
ls -lh "$OUT"
parted -s "$OUT" unit s print
sha256sum "$OUT" | tee "$OUT.sha256"
echo
echo "如何比对:"
echo "  cd \"$(dirname "$OUT")\" && sha256sum -c \"$(basename "$OUT").sha256\""
echo "  （或与手册 §5 记录的期望值/上次构建打印的 hash 对照；本脚本不自带参考值）"
