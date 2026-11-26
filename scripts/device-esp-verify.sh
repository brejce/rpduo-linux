#!/usr/bin/env bash
# device-esp-verify.sh —— 在掌机上只读验证 ESP 真身（首次确认 + esp-update.sh 换完内核后签收）。
#
# 用法（在掌机上，root）:
#   sudo ./scripts/device-esp-verify.sh --yes
#   sudo ./scripts/device-esp-verify.sh --yes --expect-image 94f7fd7f
#   sudo ./scripts/device-esp-verify.sh --yes --expect-dtb 6eceb25f --expect-image <sha>
#   ./scripts/device-esp-verify.sh                 # 默认 dry-run：只打印计划，不需要 root
#   ./scripts/device-esp-verify.sh --help
#
# 为什么要这样写 / 踩过的坑:
#   - 这台机器的 ESP 不是 /boot，而是 root 所在 loop 镜像（/dev/loop0）里的第 1 分区
#     /dev/loop0p1（256MiB vfat，offset 1MiB）；只有 loop0p1 不在时才拿 /dev/sda17（disk 模式）
#     自己建 loop，且必须 `losetup -P --sector-size 512`，否则分区表按 2048 字节扇区解析会错位。
#   - /dev/loop0p1 是 root:disk 660，挂载必须 root；本脚本真跑时先检查 `id -u = 0`。
#   - `/boot/Image.gz`、`/boot/rpduo.dtb` 是 root 分区里的**陈旧副本**（不是启动源），
#     所以脚本只对比、不写、并明确提示「ESP 才是启动源」。
#   - 只读纪律：mount 一律 `-o ro`；用 mktemp -d 建临时挂载点，trap 保证任何退出路径都 umount；
#     如果 loop 是本脚本建的，退出时还要 losetup -d 拆掉，不留半挂载状态给 esp-update.sh。
#   - 已经有人（比如 esp-mount.sh）把 ESP 挂在别处时，直接读那个挂载点，不再叠挂载；
#     别人的挂载不归我们卸载 —— 只有我们自己 mount 的才由 trap 卸。
#   - `--expect-image/--expect-dtb` 支持 sha256 前缀（>=8 位十六进制），用于和
#     build/kernel-artifacts/SHA256SUMS 对照签收；不一致立即 exit 1。
#
# 退出码:
#   0 = dry-run 完成，或只读验证全部通过（--expect-* 也匹配）
#   1 = 非 root / 不是掌机（缺机型 guard） / 挂载失败 / 缺关键文件 / sha256 不匹配
#   2 = 参数错误
set -euo pipefail

ESP_PART=/dev/loop0p1
LOOPDEV=/dev/loop0
SD_DISK=/dev/sda17

DRY=1
FORCE=0
MNT_ARG=""
EXPECT_IMAGE=""
EXPECT_DTB=""

MNT=""
TMP_MNT=""
MOUNTED=0          # 1 = 本脚本 mount 的，退出时必须 umount
CREATED_LOOP=0     # 1 = 本脚本 losetup 建的，退出时必须 detach
FAIL=0

usage() {
  cat <<'EOF'
device-esp-verify.sh —— 只读验证 rpduo 的 ESP 真身（在掌机上以 root 跑）

用法:
  sudo ./scripts/device-esp-verify.sh --yes [选项]

选项:
  --dry-run                 只打印计划，不动任何设备（默认）
  --yes                     真的执行：建 loop（如需）+ 只读挂载 + 校验 + 卸载
  --mnt PATH                用指定空目录当挂载点（默认 mktemp -d 临时目录，退出即删）
  --expect-image SHA256     断言 /Image.gz 的 sha256（支持前缀，>=8 位十六进制）
  --expect-dtb SHA256       断言 /rpduo.dtb 的 sha256（支持前缀）
  --force                   跳过机型 guard（确认这是掌机时用）
  -h, --help                显示本帮助

验证内容:
  1) ESP 上 5 个关键文件的 size + sha256：
     /Image.gz /rpduo.dtb /initramfs-linux.img /loader/loader.conf /loader/entries/arch.conf
  2) arch.conf 全文 + 关键行检查（linux /Image.gz、initrd、devicetree /rpduo.dtb、root=PARTLABEL=archroot）
  3) /boot 下的同名文件（若有）只对比：说明「ESP 是启动源，/boot 是陈旧副本」
  4) --expect-image/--expect-dtb 与实测 sha256 前缀匹配，不一致 exit 1

只读纪律:
  - mount -o ro，不写 ESP
  - 挂载点用 try/finally（bash trap）保证退出必卸载；自建 loop 退出必 detach
  - 别人已挂载时只读那个挂载点，不重复 mount、也不替别人 umount

退出码: 0=通过；1=失败；2=参数错误
EOF
}

say()  { printf '\n== %s ==\n' "$*"; }
ok()   { echo "  ✅ $*"; }
warn() { echo "  ⚠ $*"; }
bad()  { echo "  ❌ $*"; FAIL=1; }
die()  { echo "❌ $*" >&2; exit 1; }

cleanup() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$MOUNTED" = 1 ] && [ -n "$MNT" ]; then
    sync 2>/dev/null || true
    if umount "$MNT" 2>/dev/null; then
      echo "  🧹 已卸载 $MNT（只读挂载）"
    else
      echo "  ⚠ 卸载 $MNT 失败，请手工: umount $MNT" >&2
    fi
  fi
  if [ "$CREATED_LOOP" = 1 ]; then
    if losetup -d "$LOOPDEV" 2>/dev/null; then
      echo "  🧹 已拆除本脚本建的 $LOOPDEV"
    else
      echo "  ⚠ detach $LOOPDEV 失败，请手工: losetup -d $LOOPDEV" >&2
    fi
  fi
  if [ -n "$TMP_MNT" ]; then
    rmdir "$TMP_MNT" 2>/dev/null || true
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes)     DRY=0 ;;
    --mnt)     MNT_ARG="${2:?--mnt 需要一个路径}"; shift ;;
    --expect-image) EXPECT_IMAGE="${2:?--expect-image 需要一个 sha256}"; shift ;;
    --expect-dtb)   EXPECT_DTB="${2:?--expect-dtb 需要一个 sha256}"; shift ;;
    --force)   FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

model() {
  local f
  for f in /proc/device-tree/model /sys/firmware/devicetree/base/model; do
    if [ -r "$f" ]; then
      tr -d '\0' < "$f" 2>/dev/null || true
      return 0
    fi
  done
  echo ""
}

norm_hash() { printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -cd '0-9a-f'; }

# 校验 --expect-* 的合法形态（>=8 位、<=64 位十六进制）
check_expect() {
  local name="$1" v="$2" n
  [ -n "$v" ] || return 0
  n="$(norm_hash "$v")"
  if [ "${#n}" -lt 8 ] || [ "${#n}" -gt 64 ] || [ "$n" != "$v" ]; then
    die "$name 不是合法的 sha256 前缀（需要 8-64 位十六进制，去掉 0x/引号/空格）: $v"
  fi
}
check_expect --expect-image "$EXPECT_IMAGE"
check_expect --expect-dtb "$EXPECT_DTB"

# ------------------------------------------------------------- 1. 环境
say "1. 环境探测"
MODEL="$(model)"
echo "  主机    : $(uname -n) ($(uname -m))"
echo "  uid     : $(id -u)（$(id -un)）—— 真跑需要 root（sudo $0 --yes）"
echo "  model   : ${MODEL:-（无 device-tree model）}"
if [ -b "$ESP_PART" ]; then
  ok "$ESP_PART 存在（$(ls -l "$ESP_PART" | awk '{print $1, $3":"$4}')）"
else
  warn "$ESP_PART 不存在（真跑时若 $SD_DISK 在，会 losetup -P --sector-size 512 建 loop）"
fi
if [ -b "$LOOPDEV" ]; then
  echo "  $LOOPDEV : 存在"
else
  echo "  $LOOPDEV : 不存在（只在需要时才建）"
fi
if [ -b "$SD_DISK" ]; then
  echo "  $SD_DISK : 存在（disk 模式备用）"
else
  echo "  $SD_DISK : 不存在（非 disk 模式，正常）"
fi
EXIST_TARGET="$(findmnt -n -o TARGET "$ESP_PART" 2>/dev/null || true)"
if [ -n "$EXIST_TARGET" ]; then
  echo "  ESP 已挂载: $EXIST_TARGET（真跑时只读复用，不重复挂载）"
else
  echo "  ESP 未挂载"
fi

# ------------------------------------------------------------- 2. 机型 guard
say "2. 机型 guard"
if [ "$FORCE" = 1 ]; then
  warn "--force：跳过机型 guard"
else
  case "$(printf '%s' "$MODEL" | tr 'A-Z' 'a-z')" in
    *retroid*) ok "model 含 retroid，确认是 Retroid Pocket Duo" ;;
    *)
      if [ "$DRY" = 1 ]; then
        warn "model='${MODEL:-空}' 不含 retroid —— dry-run 继续；真跑会拒绝（--force 可跳过）"
      else
        die "这台不是 Retroid Pocket Duo（model='${MODEL:-空}'），拒绝挂载 ESP。确认是掌机请加 --force"
      fi
      ;;
  esac
fi

# ------------------------------------------------------------- 3. 计划
say "3. 验证计划"
cat <<EOF
  目标            : ESP（$ESP_PART；不在则 $SD_DISK → losetup -P --sector-size 512 $LOOPDEV）
  挂载            : 只读 -o ro，挂到 ${MNT_ARG:-mktemp -d 临时目录}
  校验文件        : /Image.gz /rpduo.dtb /initramfs-linux.img /loader/loader.conf /loader/entries/arch.conf
  额外检查        : arch.conf 关键行（linux/initrd/devicetree/root=PARTLABEL=archroot）
  对照 /boot      : /boot/{Image.gz,rpduo.dtb,Image}（若有）只读对比，不改
  断言            : Image.gz ${EXPECT_IMAGE:-（未指定）} / DTB ${EXPECT_DTB:-（未指定）}
  收尾            : 必 umount；本脚本建的 loop 必 losetup -d
EOF

if [ "$DRY" = 1 ]; then
  say "dry-run 结束：没有挂载/写入任何设备。真跑: sudo $0 --yes [--expect-image SHA…]"
  exit 0
fi

# ------------------------------------------------------------- 4. 真跑：root + 挂载
[ "$(id -u)" -eq 0 ] || die "真跑需要 root：sudo $0 --yes（dry-run 不需要）"

say "4. 只读挂载"
if [ -n "$EXIST_TARGET" ]; then
  MNT="$EXIST_TARGET"
  ok "复用已有只读挂载点 $MNT（不重复 mount，退出也不替别人 umount）"
else
  if [ -n "$MNT_ARG" ]; then
    MNT="$MNT_ARG"
    mkdir -p "$MNT" || die "无法创建挂载点 $MNT"
    if [ -n "$(ls -A "$MNT" 2>/dev/null || true)" ]; then
      die "--mnt $MNT 不是空目录（怕误盖东西）；换个空目录或干脆不给 --mnt"
    fi
  else
    TMP_MNT="$(mktemp -d /tmp/rpduo-esp-verify.XXXXXX)" || die "mktemp 失败"
    MNT="$TMP_MNT"
  fi

  if [ ! -b "$ESP_PART" ]; then
    [ -b "$SD_DISK" ] || die "找不到 ESP：$ESP_PART 与 $SD_DISK 都不存在（这不是掌机？）"
    if losetup -a 2>/dev/null | grep -q "^$LOOPDEV:"; then
      die "$LOOPDEV 已被占用（losetup -a 有记录）；先 sudo ./scripts/esp-mount.sh --umount 再试"
    fi
    warn "$ESP_PART 不存在，用 $SD_DISK 建 loop（--sector-size 512 必须，否则分区错位）"
    losetup -P --sector-size 512 "$LOOPDEV" "$SD_DISK" || die "losetup 失败（dmesg | tail 看原因）"
    CREATED_LOOP=1
    for _ in $(seq 1 20); do
      [ -b "$ESP_PART" ] && break
      sleep 0.2
    done
    [ -b "$ESP_PART" ] || die "losetup 后仍没有 $ESP_PART（分区表解析失败？）"
  fi

  mount -o ro "$ESP_PART" "$MNT" || die "只读挂载失败（dmesg | tail 看原因）"
  MOUNTED=1
  ok "已只读挂载 $ESP_PART → $MNT"
fi

# ------------------------------------------------------------- 5. 文件校验
say "5. ESP 关键文件"
IMG_SHA=""; DTB_SHA=""

show_file() {  # $1=ESP 内绝对路径  $2=是否关键(1/0)
  local p="$1" req="$2" size sha
  if [ -f "$MNT$p" ]; then
    size="$(stat -c %s "$MNT$p")"
    sha="$(sha256sum "$MNT$p" | awk '{print $1}')"
    printf '  %-30s %10s B  %s\n' "$p" "$size" "$sha"
    case "$p" in
      /Image.gz) IMG_SHA="$sha" ;;
      /rpduo.dtb) DTB_SHA="$sha" ;;
    esac
  else
    if [ "$req" = 1 ]; then bad "缺关键文件: $p"; else warn "缺文件: $p（非关键）"; fi
  fi
}
show_file /Image.gz 1
show_file /rpduo.dtb 1
show_file /initramfs-linux.img 1
show_file /loader/loader.conf 0
show_file /loader/entries/arch.conf 0

# ------------------------------------------------------------- 6. arch.conf
say "6. arch.conf 内容与关键行"
ARCH_CONF="$MNT/loader/entries/arch.conf"
if [ -f "$ARCH_CONF" ]; then
  sed 's/^/      /' "$ARCH_CONF"
  if grep -q 'root=PARTLABEL=archroot' "$ARCH_CONF"; then
    ok "root=PARTLABEL=archroot 在"
  else
    bad "arch.conf 里没有 root=PARTLABEL=archroot（启动会找不到根）"
  fi
  grep -qE '^[[:space:]]*linux[[:space:]]+/Image\.gz' "$ARCH_CONF" && ok "linux /Image.gz 在" || bad "arch.conf 没有 linux /Image.gz"
  grep -qE '^[[:space:]]*devicetree[[:space:]]+/rpduo\.dtb' "$ARCH_CONF" && ok "devicetree /rpduo.dtb 在" || bad "arch.conf 没有 devicetree /rpduo.dtb"
  grep -qE '^[[:space:]]*initrd[[:space:]]+/initramfs-linux\.img' "$ARCH_CONF" && ok "initrd /initramfs-linux.img 在" || bad "arch.conf 没有 initrd /initramfs-linux.img"
else
  bad "缺 $MNT/loader/entries/arch.conf"
fi

# ------------------------------------------------------------- 7. /boot 对照
say "7. /boot 对照（只读，不写）"
for bf in /boot/Image.gz /boot/rpduo.dtb /boot/Image /boot/initramfs-linux.img; do
  if [ -f "$bf" ]; then
    bsize="$(stat -c %s "$bf")"
    bsha="$(sha256sum "$bf" | awk '{print $1}')"
    printf '  %-28s %10s B  %s\n' "$bf" "$bsize" "$bsha"
    case "$bf" in
      /boot/Image.gz)   [ -n "$IMG_SHA" ] && { [ "$bsha" = "$IMG_SHA" ] && echo "      → 与 ESP /Image.gz 相同" || echo "      → 与 ESP /Image.gz 不同（/boot 是陈旧副本，正常）"; } ;;
      /boot/rpduo.dtb)  [ -n "$DTB_SHA" ] && { [ "$bsha" = "$DTB_SHA" ] && echo "      → 与 ESP /rpduo.dtb 相同" || echo "      → 与 ESP /rpduo.dtb 不同（/boot 是陈旧副本，正常）"; } ;;
    esac
  fi
done
for bak in /boot/Image.gz.bak-* /boot/rpduo.dtb.bak-*; do
  [ -e "$bak" ] && echo "  （历史备份）$bak  $(stat -c %s "$bak") B"
done
echo "  结论: ESP 是启动源（bootloader 读它）；/boot 只是 root 分区里的旧副本，别写、别用来判断当前内核。"

# ------------------------------------------------------------- 8. 断言
say "8. sha256 断言"
check_assert() {  # $1=名字 $2=实测 $3=期望前缀
  local name="$1" act="$2" exp="$3"
  [ -n "$exp" ] || return 0
  if [ -z "$act" ]; then
    bad "$name 期望 $exp，但文件缺失/未取到 sha"
    return 0
  fi
  case "$act" in
    "$exp"*) ok "$name sha256 匹配（${exp}…）" ;;
    *) bad "$name sha256 不匹配：实测 $act，期望前缀 $exp" ;;
  esac
}
check_assert "/Image.gz"  "$IMG_SHA" "$EXPECT_IMAGE"
check_assert "/rpduo.dtb" "$DTB_SHA" "$EXPECT_DTB"

# ------------------------------------------------------------- 9. 总结
say "9. 结果"
if [ "$FAIL" = 0 ]; then
  ok "ESP 验证通过（只读，未写入任何东西）"
  echo "  可用于签收: 与 build/kernel-artifacts/SHA256SUMS 对照："
  echo "    cd build/kernel-artifacts && sha256sum -c SHA256SUMS   # 看 Image.gz / rpduo.dtb 是否一致"
  exit 0
else
  bad "ESP 验证失败（见上面 ❌ 项）"
  exit 1
fi
