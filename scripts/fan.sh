#!/bin/bash
# 风扇控制：Retroid Pocket Duo 的 pwm-fan 是 7 档（cooling_device3），
# 内核没有任何 thermal trip 绑定它 —— 不手动驱动就永远不转。
# 用法: fan.sh status | fan.sh auto | fan.sh off | fan.sh <0-7>
CD=/sys/class/thermal/cooling_device3
MODE=/run/fan-mode
# hwmon 序号由 probe 顺序决定，不能写死 hwmon35；运行时按 name=pwmfan 找
HWM=""
for h in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$h/name" 2>/dev/null)" = pwmfan ] && { HWM="$h"; break; }
done
# 找不到（驱动还没加载）就退回旧硬编码，至少别让 status 直接炸
[ -n "$HWM" ] || HWM=/sys/class/hwmon/hwmon35

set_level() { echo "$1" > "$CD/cur_state"; }

case "${1:-status}" in
  status)
    echo "档位: $(cat $CD/cur_state)/$(cat $CD/max_state)  转速: $(cat $HWM/fan1_input 2>/dev/null) RPM  pwm: $(cat $HWM/pwm1 2>/dev/null)"
    [ -f $MODE ] && echo "模式: $(cat $MODE)" || echo "模式: auto(默认)"
    ;;
  auto)  echo auto > $MODE; echo "已切自动（按温度调速）" ;;
  off)   echo manual > $MODE; set_level 0; echo "风扇关闭" ;;
  [0-7]) echo manual > $MODE; set_level "$1"; echo "风扇固定 $1 档" ;;
  *)     echo "用法: $0 status|auto|off|0-7"; exit 1 ;;
esac
