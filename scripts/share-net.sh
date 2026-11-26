#!/usr/bin/env bash
# 把有线网口 enp5s0 设成「从 WiFi 共享」：固定地址 + DHCP 服务器 + NAT 到 wlan0。
# NetworkManager 的 ipv4.method shared 会自己起 dnsmasq 并加 masquerade 规则。
# 用法: sudo bash scripts/share-net.sh [up|down|status]
set -uo pipefail

IFACE="${IFACE:-enp5s0}"
CON="${CON:-rpduo-share}"
SUBNET="${SUBNET:-192.168.50}"
ADDR="$SUBNET.1/24"

case "${1:-up}" in
up)
  echo "== 检查网段冲突：$SUBNET.0/24 =="
  if ip route | grep -qE "^$SUBNET\.0/24 "; then
    echo "❌ $SUBNET.0/24 已被占用，换 SUBNET= 再跑"; exit 1
  fi

  echo "== 删除同名旧连接（幂等）=="
  nmcli connection delete "$CON" 2>/dev/null || true

  echo "== 创建共享连接：$IFACE -> $ADDR =="
  # autoconnect-priority 要压过 home(10)，否则 NM 会一直去等路由器的 DHCP 而不发地址
  nmcli connection add type ethernet ifname "$IFACE" con-name "$CON" \
    ipv4.method shared ipv4.addresses "$ADDR" ipv6.method ignore \
    connection.autoconnect-priority 100 || exit 1

  echo "== 启用 =="
  nmcli connection up "$CON" || exit 1

  echo
  echo "== 结果 =="
  ip -4 addr show "$IFACE" | grep -E "inet |state"
  echo "--- DHCP 服务是否在监听 ---"
  ss -ulpn 2>/dev/null | grep -E ":67\b" || echo "⚠️ 未见 :67 监听"
  echo "--- NAT 规则 ---"
  nft list ruleset 2>/dev/null | grep -iE "masquerade" | head -3 \
    || iptables -t nat -L POSTROUTING -n 2>/dev/null | grep -i masq | head -3 \
    || echo "⚠️ 未见 masquerade 规则"
  echo
  echo "✅ 完成。掌机连上后应在 $SUBNET.2~254 拿到地址。"
  echo "   查租约: journalctl -u NetworkManager -f | grep -i dnsmasq"
  ;;
down)
  echo "== 停用共享连接 =="
  nmcli connection down "$CON" 2>/dev/null || true
  nmcli connection delete "$CON" 2>/dev/null || true
  echo "== 把网口还给原来的连接 =="
  nmcli connection up home 2>/dev/null || true
  ip -br -4 addr show "$IFACE"
  ;;
status)
  echo "== $IFACE =="
  ip -4 addr show "$IFACE" | grep -E "inet " || echo "无 IPv4"
  echo "== 连接 =="
  nmcli -t -f NAME,DEVICE,STATE connection show --active | grep -E "$IFACE|$CON" || true
  echo "== 邻居（掌机可能在这）=="
  ip neigh show dev "$IFACE" 2>/dev/null
  echo "== DHCP 租约 =="
  journalctl -u NetworkManager --since "10 min ago" --no-pager 2>/dev/null \
    | grep -iE "DHCPACK|dnsmasq.*DHCP" | tail -5 || echo "（无）"
  ;;
*)
  echo "用法: $0 [up|down|status]"; exit 1;;
esac
