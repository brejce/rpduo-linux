#!/bin/bash
# 收尾补丁版 Nemo（6.6.4 @ /usr/local）在掌机上的三件事：
#   1) 菜单项叫 Nemo 并放进 /usr/share/applications（用户级副本已由安装脚本/本脚本写好）
#   2) 移走只在 Cinnamon 桌面有意义的右键动作（会报 cinnamon-settings 缺失）
#   3) 让 udisks2 忽略 sd*/loop*（nemo 侧栏「设备」里不再出现 UFS LUN 与嵌套镜像）
set -euo pipefail

ME=$(id -un)
[ "$ME" = root ] || { echo "请用 sudo 运行：sudo bash $0"; exit 1; }

USER_HOME=/home/brejce

echo "== 1. 菜单项 =="
install -Dm644 "$USER_HOME/.local/share/applications/nemo.desktop" /usr/share/applications/nemo.desktop
update-desktop-database -q /usr/share/applications 2>/dev/null || true
grep -E '^(Name|Exec)=' /usr/share/applications/nemo.desktop

echo "== 2. 移走 Cinnamon 专属右键动作 =="
mkdir -p /usr/local/share/nemo/actions.disabled
for f in 90_new-launcher 91_delete-workspace add-desklets change-background set-as-background set-resolution; do
  if [ -f "/usr/local/share/nemo/actions/$f.nemo_action" ]; then
    mv -f "/usr/local/share/nemo/actions/$f.nemo_action" "/usr/local/share/nemo/actions.disabled/"
    echo "  移走 $f"
  fi
done

echo "== 3. 隐藏内部块设备（udisks2） =="
cat > /etc/udev/rules.d/70-duo-hide-internal.rules <<'EOF'
# 隐藏不该触碰的内部块设备：
#   sd*   = UFS 的 6 个 LUN（sda 系统盘，sdb/sdc xbl，sdd cdt，sde Android，sdf 杂项）
#   loop* = sda17 内嵌 GPT 镜像（loop0p1 ESP、loop0p2 archroot）
# 依据：udisks2 会读 udev 属性 UDISKS_IGNORE，置 1 即不出现在文件管理器/挂载 UI 里。
ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sd*", ENV{UDISKS_IGNORE}="1"
ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="loop*", ENV{UDISKS_IGNORE}="1"
# SD 卡上的 Armada 系统分区：p2 是它的 /boot（ext4，1 GiB），别让文件管理器误碰
ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="mmcblk0p2", ENV{UDISKS_IGNORE}="1"
EOF
udevadm control --reload-rules
udevadm trigger --subsystem-match=block --action=change
systemctl restart udisks2 2>/dev/null || true
echo "  规则已生效（mmcblk0 仍是可见的 SD 卡，要连它也隐藏就加 KERNEL==\"mmcblk*\"）"

echo
echo "完成。重开 Nemo 查看：菜单里应叫「Nemo」，侧栏 Devices 只剩 SD 卡。"
