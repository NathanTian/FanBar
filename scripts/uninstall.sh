#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/service.sh"
stop_daemon
rm -f "$DIR/$LABEL.plist" "$BIN" /var/run/fancontrol.sock
rm -f "/Library/Application Support/FanControl/config.json"
rmdir "/Library/Application Support/FanControl" 2>/dev/null || true
echo "已确认风扇处于自动模式，后台服务已卸载。"
