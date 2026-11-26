#!/bin/bash
# 性能档：eco / balanced / performance(满血+风扇)
# CPU 三簇: policy0(小核 1.84G) policy3(中核 2.4G) policy7(大核 2.8G)
set_max() { echo "$2" > /sys/devices/system/cpu/cpufreq/policy$1/scaling_max_freq 2>/dev/null; }
case "${1:-status}" in
  eco)
    for p in 0 3 7; do echo schedutil > /sys/devices/system/cpu/cpufreq/policy$p/scaling_governor; done
    set_max 0 1228800; set_max 3 1632000; set_max 7 1804800
    /usr/local/bin/fan.sh auto; echo "eco: 限频 + 风扇自动" ;;
  balanced)
    for p in 0 3 7; do echo schedutil > /sys/devices/system/cpu/cpufreq/policy$p/scaling_governor; done
    set_max 0 1843200; set_max 3 2400000; set_max 7 2803200
    /usr/local/bin/fan.sh auto; echo "balanced: 默认策略 + 风扇自动" ;;
  performance)
    for p in 0 3 7; do echo performance > /sys/devices/system/cpu/cpufreq/policy$p/scaling_governor; done
    /usr/local/bin/fan.sh 5; echo "performance: 满频 + 风扇 5 档" ;;
  status)
    for p in 0 3 7; do
      printf "policy%s gov=%s cur=%s max=%s\n" "$p" \
        "$(cat /sys/devices/system/cpu/cpufreq/policy$p/scaling_governor)" \
        "$(cat /sys/devices/system/cpu/cpufreq/policy$p/scaling_cur_freq)" \
        "$(cat /sys/devices/system/cpu/cpufreq/policy$p/scaling_max_freq)"
    done
    /usr/local/bin/fan.sh status ;;
  *) echo "用法: $0 eco|balanced|performance|status"; exit 1 ;;
esac
