#!/bin/sh
# 等 compositor 的 Wayland socket 出现（最多 ~30s），然后拉起会话栈
i=0
while [ "$i" -lt 150 ]; do
    ls "${XDG_RUNTIME_DIR:-/run/user/1000}"/wayland-* >/dev/null 2>&1 && break
    i=$((i+1))
    sleep 0.2
done
exec systemctl --user start duo-session.service
