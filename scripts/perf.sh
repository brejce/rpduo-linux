#!/bin/bash
# 性能档：eco / balanced / performance(满血+风扇)
# CPU 三簇: policy0(小核 1.84G) policy3(中核 2.4G) policy7(大核 2.8G)
# 写 sysfs 失败不再静默：累计到 FAIL，最后汇总并以非 0 退出（非 root / policy 布局变化都能看见）
CPUFREQ=/sys/devices/system/cpu/cpufreq
FAIL=0

w() {  # w <sysfs 路径> <值>
  if printf '%s\n' "$2" > "$1" 2>/dev/null; then return 0; fi
  echo "  ❌ 写失败: $1 ← $2" >&2
  FAIL=1
  return 1
}
set_max() { w "$CPUFREQ/policy$1/scaling_max_freq" "$2"; }
set_gov() { w "$CPUFREQ/policy$1/scaling_governor" "$2"; }
fan() { /usr/local/bin/fan.sh "$1" || { echo "  ⚠ fan.sh $1 失败" >&2; FAIL=1; }; }
finish() {
  if [ "$FAIL" = 0 ]; then
    echo "$1"
  else
    echo "❌ $1 —— 有写入失败（可能非 root，或 policy/档位与当前内核不符）"
    exit 1
  fi
}

case "${1:-status}" in
  eco)
    for p in 0 3 7; do set_gov "$p" schedutil; done
    set_max 0 1228800; set_max 3 1632000; set_max 7 1804800
    fan auto; finish "eco: 限频 + 风扇自动" ;;
  balanced)
    for p in 0 3 7; do set_gov "$p" schedutil; done
    set_max 0 1843200; set_max 3 2400000; set_max 7 2803200
    fan auto; finish "balanced: 默认策略 + 风扇自动" ;;
  performance)
    for p in 0 3 7; do set_gov "$p" performance; done
    fan 5; finish "performance: 满频 + 风扇 5 档" ;;
  status)
    for p in 0 3 7; do
      printf "policy%s gov=%s cur=%s max=%s\n" "$p" \
        "$(cat "$CPUFREQ/policy$p/scaling_governor" 2>/dev/null)" \
        "$(cat "$CPUFREQ/policy$p/scaling_cur_freq" 2>/dev/null)" \
        "$(cat "$CPUFREQ/policy$p/scaling_max_freq" 2>/dev/null)"
    done
    /usr/local/bin/fan.sh status ;;
  *) echo "用法: $0 eco|balanced|performance|status"; exit 1 ;;
esac
