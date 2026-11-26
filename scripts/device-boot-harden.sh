#!/usr/bin/env bash
# 掌机开机体验加固：
#  1) 禁掉 deep suspend —— 这台机器 suspend 之后唤不醒（上次黑屏就是它）
#  2) 修 fake-hwclock / shadow 两个开机失败单元
#  3) 把 ly 放到 tty1，开机直接进图形登录；tty2 留一个 getty 当后路
set -euo pipefail

say() { printf '\n== %s ==\n' "$*"; }

# 本脚本改的是「运行它的那台机器」的 systemd 和 /etc —— 必须先确认是掌机，别在宿主机上误跑
MODEL=""
for f in /sys/firmware/devicetree/base/model /proc/device-tree/model; do
  if [ -r "$f" ]; then MODEL=$(tr -d '\0' < "$f"); break; fi
done
if ! printf '%s' "$MODEL" | grep -qi 'retroid'; then
  if [ "${FORCE:-0}" != 1 ]; then
    echo "❌ 这台机器不是 Retroid Pocket（model: ${MODEL:-未知，无 device-tree}）"
    echo "   本脚本会改运行它的机器的 systemd unit 和 /etc/gshadow。请在掌机上执行："
    echo "     ssh rpduo 'bash -s' < scripts/device-boot-harden.sh"
    echo "   确认要在本机跑：FORCE=1 $0"
    exit 1
  fi
  echo "⚠ 机型不匹配（model: ${MODEL:-未知}），FORCE=1 继续"
fi

say "1. 禁用挂起/休眠（防止再睡死）"
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>&1 | tail -4

say "2. logind：合盖/挂起键不动作，电源键仍是关机"
mkdir -p /etc/systemd/logind.conf.d
cat > /etc/systemd/logind.conf.d/10-no-suspend.conf <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
HandlePowerKey=poweroff
EOF
systemctl restart systemd-logind 2>&1 | tail -2 || true

say "3. fake-hwclock：允许 hwclock 写 RTC 失败（RTC 只读）"
mkdir -p /etc/systemd/system/fake-hwclock.service.d
printf '[Service]\nSuccessExitStatus=1\n' > /etc/systemd/system/fake-hwclock.service.d/10-ignore-rtc.conf
systemctl daemon-reload
if systemctl start fake-hwclock.service 2>&1 | tail -2; then echo "fake-hwclock 现在 ok"; else echo "⚠ fake-hwclock 启动失败（继续）"; fi

say "4. 修 /etc/gshadow（shadow.service 失败）"
grpconv 2>&1 | tail -3 || true
if systemctl start shadow.service 2>&1 | tail -2; then echo "shadow 现在 ok"; else echo "⚠ shadow 启动失败（继续）"; fi

say "5. ly 放到 tty1，tty2 留后路控制台"
systemctl disable ly@tty2 2>&1 | tail -1 || true
systemctl enable getty@tty2 2>&1 | tail -1 || true
systemctl disable getty@tty1 2>&1 | tail -1 || true
systemctl enable ly@tty1 2>&1 | tail -1 || true

say "结果"
for u in ly@tty1 ly@tty2 getty@tty1 getty@tty2; do printf '%-14s %s\n' "$u" "$(systemctl is-enabled $u 2>&1)"; done
printf '%-14s %s\n' "sleep.target" "$(systemctl is-enabled sleep.target 2>&1)"
echo
echo "重启后应该直接看到 ly 登录界面；若没有，Ctrl+Alt+F2 是控制台后路。"
