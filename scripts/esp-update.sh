#!/usr/bin/env bash
# esp-update.sh —— 把新内核（Image.gz / rpduo.dtb / 可选 initramfs）写进掌机的 ESP，先备份再替换。
#
# 用法:
#   ./scripts/esp-update.sh --kernel build/kernel-artifacts/Image.gz \
#                           --dtb    build/kernel-artifacts/rpduo.dtb \
#                           [--initramfs build/rpduo-initramfs.img] [--yes]
#   ./scripts/esp-update.sh --help
#
# 设计要点 / 踩过的坑:
#   - 必须在掌机上以 root 跑，且 ESP 已经 rw 挂载（先 `sudo ./scripts/esp-mount.sh --rw`）。
#   - ESP 挂载点默认 /mnt/rpduo-esp，内容布局（loader 规范）:
#       /Image.gz           内核（gzip）
#       /rpduo.dtb          设备树（FDT magic d00dfeed；源文件名是 eliza-retroidpocket-rpduo.dtb）
#       /initramfs-linux.img  initramfs（gzip）
#       /loader/entries/arch.conf  root=PARTLABEL=archroot 等启动参数，本脚本不改它
#   - 每次写之前先把现有文件备份到 ESP 内 /backup-YYYYmmdd-HHMMSS/（FAT 不支持硬链接/权限，只能 cp）。
#   - 写入流程是「拷到 .new → sync → sha256 校验 → mv 覆盖」；校验不过就用备份回滚，绝不半写。
#   - initramfs 目前只有 scripts/make-gpt-image.sh 会生成（本项目暂未单独产出），所以 --initramfs 是可选的；
#     不给就不动 ESP 上现有的 initramfs。
#   - **不要写 /boot**：那是 root 分区里的陈旧副本，不是 ESP，写了也不会被 bootloader 用。
#   - 机型 guard 同 esp-mount.sh：device-tree model 含 retroid，否则 --force 才继续。
#
# 退出码: 0 = dry-run / 写入成功；1 = 前置条件不满足、校验失败或回滚。
set -euo pipefail

MNT="${RPUO_ESP_MNT:-/mnt/rpduo-esp}"
KERNEL=""
DTB=""
INITRAMFS=""
ASSUME_YES=0
DRY=1
FORCE=0

usage() {
  cat <<'EOF'
esp-update.sh —— 更新 ESP 上的内核 / DTB / initramfs（先备份，再校验替换）

用法:
  sudo ./scripts/esp-update.sh --kernel <Image.gz> --dtb <rpduo.dtb> [选项]

必填:
  --kernel PATH      内核 Image.gz（必须是 gzip：magic 1f 8b）
  --dtb PATH         设备树（必须是 FDT：magic d00dfeed），写入 ESP 后名为 rpduo.dtb

可选:
  --initramfs PATH   新的 initramfs（gzip），不给她就不动现有 initramfs
  --mnt PATH         ESP 挂载点（默认 /mnt/rpduo-esp）
  --dry-run          只检查参数/文件/ESP 状态并打印计划（默认；不需要 root）
  --yes              确认执行写入（真跑必须给）
  --force            跳过机型 guard
  -h, --help         显示本帮助

流程（真跑）:
  1) 校验输入文件存在、非空、magic 正确（不用 file 命令，od 读头 2/4 字节）
  2) 检查 ESP 已 rw 挂载、是 vfat、有 loader/entries/arch.conf
  3) mkdir $MNT/backup-<时间戳>/ 并备份 Image.gz、rpduo.dtb、initramfs-linux.img、loader/entries/arch.conf
  4) cp 到 Image.gz.new / rpduo.dtb.new → sync → sha256 比对源文件
  5) mv 覆盖，sync；打印最终 sha256 和备份路径
  6) 回滚（若第 4/5 步失败）: 从 backup-<时间戳>/ 拷回原文件

之后:
  sudo ./scripts/esp-mount.sh --umount   然后重启（reboot），用新内核启动
  注意: /boot 不要动，那是 root 分区里的陈旧副本
EOF
}

say()  { printf '\n== %s ==\n' "$*"; }
ok()   { echo "  ✅ $*"; }
warn() { echo "  ⚠ $*"; }
die()  { echo "❌ $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --kernel)     KERNEL="${2:?--kernel 需要一个路径}"; shift ;;
    --dtb)        DTB="${2:?--dtb 需要一个路径}"; shift ;;
    --initramfs)  INITRAMFS="${2:?--initramfs 需要一个路径}"; shift ;;
    --mnt)        MNT="${2:?--mnt 需要一个路径}"; shift ;;
    --dry-run)    DRY=1 ;;
    --yes)        ASSUME_YES=1 ;;
    --force)      FORCE=1 ;;
    -h|--help)    usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

model() {
  local f
  for f in /sys/firmware/devicetree/base/model /proc/device-tree/model; do
    if [ -r "$f" ]; then tr -d '\0' < "$f" 2>/dev/null || true; return 0; fi
  done
  echo ""
}
is_mounted() { findmnt -n -o TARGET "$MNT" >/dev/null 2>&1; }
mount_opts() { findmnt -n -o OPTIONS "$MNT" 2>/dev/null || true; }
mount_fs()   { findmnt -n -o FSTYPE "$MNT" 2>/dev/null || true; }

# 读文件头 N 字节的 hex（去空格），不依赖 file/od 的格式差异
head_hex() { od -An -tx1 -v -N "$2" "$1" 2>/dev/null | tr -d ' \n'; }

# ------------------------------------------------------------- 1. 参数校验
say "1. 输入"
MISSING_INPUT=0
if [ -z "$KERNEL" ] || [ -z "$DTB" ]; then
  MISSING_INPUT=1
  warn "缺 --kernel 和/或 --dtb（dry-run 允许，只打印计划；真跑必须给）"
  echo "  例: sudo ./scripts/esp-update.sh \\"
  echo "        --kernel build/kernel-artifacts/Image.gz \\"
  echo "        --dtb    build/kernel-artifacts/rpduo.dtb --yes"
fi
if [ "$MISSING_INPUT" = 0 ]; then
for f in "$KERNEL" "$DTB"; do
  [ -f "$f" ] || die "文件不存在: $f"
  [ -s "$f" ] || die "文件是空的: $f"
done
[ -n "$INITRAMFS" ] && { [ -f "$INITRAMFS" ] || die "文件不存在: $INITRAMFS"; [ -s "$INITRAMFS" ] || die "文件是空的: $INITRAMFS"; }

KMAGIC="$(head_hex "$KERNEL" 2)"
[ "$KMAGIC" = "1f8b" ] || die "$KERNEL 不是 gzip（头 2 字节 '$KMAGIC'，期望 1f 8b）。先 gunzip 检查"
ok "$KERNEL  $(stat -c %s "$KERNEL") 字节  gzip 1f8b  sha256=$(sha256sum "$KERNEL" | cut -c1-16)…"

DMAGIC="$(head_hex "$DTB" 4)"
[ "$DMAGIC" = "d00dfeed" ] || die "$DTB 不是 FDT/DTB（头 4 字节 '$DMAGIC'，期望 d00dfeed）"
ok "$DTB  $(stat -c %s "$DTB") 字节  FDT d00dfeed  sha256=$(sha256sum "$DTB" | cut -c1-16)…"

if [ -n "$INITRAMFS" ]; then
  IMAGIC="$(head_hex "$INITRAMFS" 2)"
  [ "$IMAGIC" = "1f8b" ] || die "$INITRAMFS 不是 gzip（头 2 字节 '$IMAGIC'，期望 1f 8b）"
  ok "$INITRAMFS  $(stat -c %s "$INITRAMFS") 字节  gzip 1f8b"
else
  echo "  未给 --initramfs：ESP 上现有 initramfs 保持不变"
fi
fi   # MISSING_INPUT=0

# ------------------------------------------------------------- 2. 环境校验
say "2. 环境"
MODEL="$(model)"
if [ -n "$MODEL" ]; then echo "  device-tree model: $MODEL"; else echo "  （无 device-tree model，宿主 $(uname -m)）"; fi
if [ "$FORCE" != 1 ]; then
  case "$MODEL" in
    *[Rr]etroid*) ok "机型 guard 通过" ;;
    *)
      if [ "$DRY" = 1 ]; then
        warn "机型 guard 未通过（model='${MODEL:-空}'）—— dry-run 继续，真跑会拒绝（--force 可跳过）"
      else
        die "这台不是 Retroid Pocket Duo（model='${MODEL:-空}'），拒绝写 ESP。确认是掌机加 --force"
      fi
      ;;
  esac
else
  warn "--force：跳过机型 guard"
fi

say "3. ESP 状态"
ESP_OK=0
if is_mounted; then
  echo "  $MNT ← $(findmnt -n -o SOURCE "$MNT")  fstype=$(mount_fs)  opts=$(mount_opts)"
  case "$(mount_opts)" in
    *ro*) echo "  ❌ ESP 是只读挂载（需要 --rw：sudo ./scripts/esp-mount.sh --rw）" ;;
    *)    ESP_OK=1 ;;
  esac
  [ "$(mount_fs)" = "vfat" ] || warn "ESP 不是 vfat（$(mount_fs)）——确认没挂错分区"
else
  echo "  $MNT 未挂载 → 真跑前先: sudo ./scripts/esp-mount.sh --rw"
fi
if [ "$ESP_OK" = 1 ]; then
  for f in Image.gz rpduo.dtb initramfs-linux.img loader/entries/arch.conf; do
    if [ -f "$MNT/$f" ]; then
      echo "  现有 $f: $(stat -c %s "$MNT/$f") 字节"
    else
      warn "现有缺 /$f"
    fi
  done
  if [ -f "$MNT/loader/entries/arch.conf" ]; then
    grep -qE '^linux /Image\.gz' "$MNT/loader/entries/arch.conf" || warn "arch.conf 里的 linux 行不是 /Image.gz（bootloader 会找不到内核）"
    grep -qE '^devicetree /rpduo\.dtb' "$MNT/loader/entries/arch.conf" || warn "arch.conf 里的 devicetree 行不是 /rpduo.dtb"
    grep -qE 'root=PARTLABEL=archroot' "$MNT/loader/entries/arch.conf" || warn "arch.conf 缺 root=PARTLABEL=archroot"
  fi
fi

# ------------------------------------------------------------- 4. 计划
if [ "$MISSING_INPUT" = 1 ]; then
  say "4. 计划（输入未给全，按占位打印）"
  cat <<EOF
  写入 $MNT（真跑前先 sudo ./scripts/esp-mount.sh --rw）:
    Image.gz            ← ${KERNEL:-build/kernel-artifacts/Image.gz}
    rpduo.dtb           ← ${DTB:-build/kernel-artifacts/rpduo.dtb}
    initramfs-linux.img ← ${INITRAMFS:-不改动}
  备份目录: $MNT/backup-<时间戳>/（现有 Image.gz、rpduo.dtb、initramfs、arch.conf）
  写入方式: cp → .new → sync → sha256 比对 → mv 覆盖；失败从备份回滚
  真跑命令: sudo ./scripts/esp-update.sh --kernel <Image.gz> --dtb <rpduo.dtb> --yes
  校验: 内核 gzip 1f8b、dtb FDT d00dfeed、ESP 必须 rw 挂载、机型 model 含 retroid
EOF
  if [ "$DRY" = 1 ]; then
    say "dry-run 结束：没有写任何文件。补上输入并加 --yes 才是真写"
    exit 0
  fi
  die "真跑必须给 --kernel 和 --dtb"
fi
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$MNT/backup-$TS"
say "4. 计划"
cat <<EOF
  写入 $MNT：
    Image.gz            ← $KERNEL
    rpduo.dtb           ← $DTB
$([ -n "$INITRAMFS" ] && echo "    initramfs-linux.img ← $INITRAMFS" || echo "    initramfs-linux.img ← 不改动")
  备份目录: $BACKUP/（先备份现有的 Image.gz、rpduo.dtb、initramfs-linux.img、loader/entries/arch.conf）
  写入方式: cp → .new → sync → sha256 比对 → mv 覆盖；失败自动从备份回滚
  不动: /boot（陈旧副本）、loader/entries/arch.conf（启动参数保持原样）
EOF
if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有写任何文件。真跑加 --yes（并确保 ESP 已 rw 挂载、root 权限）"
  exit 0
fi

# ------------------------------------------------------------- 5. 真写
[ "$(id -u)" -eq 0 ] || die "写 ESP 需要 root：sudo ./scripts/esp-update.sh ... --yes"
is_mounted || die "$MNT 未挂载。先: sudo ./scripts/esp-mount.sh --rw"
case "$(mount_opts)" in *ro*) die "ESP 只读挂载。先: sudo ./scripts/esp-mount.sh --rw" ;; esac
[ "$ASSUME_YES" = 1 ] || die "真跑必须加 --yes（会覆盖 ESP 上的现有内核/DTB）"
[ "$ESP_OK" = 1 ] || die "ESP 状态不满足写入条件（见上）"

say "5. 备份"
mkdir -p "$BACKUP" || die "建不了备份目录 $BACKUP（FAT 满/只读？）"
BACKED=0
for f in Image.gz rpduo.dtb initramfs-linux.img loader/entries/arch.conf; do
  if [ -f "$MNT/$f" ]; then
    mkdir -p "$BACKUP/$(dirname "$f")"
    cp -f "$MNT/$f" "$BACKUP/$f" || die "备份失败: /$f"
    BACKED=$((BACKED + 1))
  fi
done
sync
ok "已备份 $BACKED 个文件到 $BACKUP/"
[ -f "$BACKUP/Image.gz" ] && echo "  备份 Image.gz sha256=$(sha256sum "$BACKUP/Image.gz" | cut -c1-16)…"

rollback() {
  echo "  ⚠ 回滚：从 $BACKUP/ 拷回原文件" >&2
  for f in Image.gz rpduo.dtb initramfs-linux.img; do
    [ -f "$BACKUP/$f" ] && cp -f "$BACKUP/$f" "$MNT/$f" || true
  done
  sync
}

say "6. 写入"
install_file() {  # install_file <源> <ESP 内目标名> <期望 magic 长度> <期望 magic>
  local src="$1" name="$2" nbytes="$3" want="$4"
  local target="$MNT/$name" tmp="$MNT/$name.new"
  cp -f "$src" "$tmp" || { rollback; die "cp 到 /$name.new 失败"; }
  sync
  local got; got="$(head_hex "$tmp" "$nbytes")"
  [ "$got" = "$want" ] || { rollback; die "/$name.new magic '$got' ≠ '$want'（拷贝损坏/空间不足）"; }
  local a b
  a="$(sha256sum "$src" | cut -d' ' -f1)"
  b="$(sha256sum "$tmp" | cut -d' ' -f1)"
  [ "$a" = "$b" ] || { rm -f "$tmp"; rollback; die "/$name.new sha256 不一致（源 ${a:0:16}… 目标 ${b:0:16}…）"; }
  mv -f "$tmp" "$target" || { rollback; die "mv /$name.new → /$name 失败"; }
  ok "/$name ← $(basename "$src")  ${a:0:16}…（备份在 $BACKUP/$name）"
}

install_file "$KERNEL" Image.gz 2 1f8b
install_file "$DTB"    rpduo.dtb 4 d00dfeed
if [ -n "$INITRAMFS" ]; then
  install_file "$INITRAMFS" initramfs-linux.img 2 1f8b
fi
sync

say "7. 结果"
ls -l "$MNT/Image.gz" "$MNT/rpduo.dtb" "$MNT/initramfs-linux.img" 2>/dev/null || true
echo "  备份: $BACKUP/"
echo "  回滚: sudo cp -f $BACKUP/Image.gz $MNT/Image.gz 等（或重跑本次备份里的文件）"
echo
echo "下一步: sync 已完成 → sudo ./scripts/esp-mount.sh --umount → reboot 用新内核启动"
echo "⚠ 只换了 ESP（Image.gz/DTB）。如果这次 Image 与设备 /usr/lib/modules/$(uname -r) 不同源，"
echo "  模块会因 vermagic 不符拒绝加载（风扇/WiFi/触摸等全部失效）。同源做法："
echo "  bash scripts/build-kernel.sh --build --stage-rootfs 然后重刷镜像；或手工把"
echo "  build/kernel-staging/lib/modules/<ver> 同步进 rootfs 与设备后再重启。"
echo "验证:   ssh rpduo 'uname -a; zcat /proc/config.gz | sha256sum'"
echo "注意:   /boot 没有动（root 分区里的陈旧副本，别拿它启动）"
