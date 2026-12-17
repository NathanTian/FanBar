#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/service.sh"

# 不支持的硬件在改动服务前直接退出。安装过程中不删除用户配置。
"$DAEMON" --check-hardware
BACKUP=$(mktemp -d /private/tmp/FanBar.XXXXXXXX)
previous=""
if loaded "$LABEL"; then previous=1; fi
if [ -f "$DIR/$LABEL.plist" ]; then cp -p "$DIR/$LABEL.plist" "$BACKUP/"; fi
if [ -f "$BIN" ]; then cp -p "$BIN" "$BACKUP/"; fi

rollback() {
    trap 'rm -f "$LOCK"' EXIT
    echo "安装未完成，备份位于 $BACKUP" >&2
    stop_daemon || exit 1
    rm -f "$DIR/$LABEL.plist" "$BIN"
    if [ -f "$BACKUP/fancontrold" ]; then cp -p "$BACKUP/fancontrold" "$BIN"; fi
    if [ -f "$BACKUP/$LABEL.plist" ]; then cp -p "$BACKUP/$LABEL.plist" "$DIR/"; fi
    if [ -n "$previous" ] && [ -f "$DIR/$LABEL.plist" ]; then
        launchctl bootstrap system "$DIR/$LABEL.plist"
        echo "已请求重新启动原来的后台服务，请确认风扇状态。" >&2
    fi
    exit 1
}

if ! stop_daemon; then
    echo "无法确认原服务已停止且风扇处于自动模式。未覆盖原文件，备份位于 $BACKUP" >&2
    exit 1
fi
trap rollback EXIT
install -d -o root -g wheel -m 755 /usr/local/libexec
install -o root -g wheel -m 755 "$DAEMON" "$BIN"
cat > "$DIR/$LABEL.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>/var/log/fancontrold.log</string>
</dict></plist>
PLIST
chown root:wheel "$DIR/$LABEL.plist"
chmod 644 "$DIR/$LABEL.plist"
plutil -lint "$DIR/$LABEL.plist"
launchctl bootstrap system "$DIR/$LABEL.plist"
for _ in $(seq 20); do
    if loaded "$LABEL" && "$BIN" --check-service; then
        trap 'rm -f "$LOCK"' EXIT
        rm -rf "$BACKUP"
        echo "已安装，后台服务通信正常。日志位于 /var/log/fancontrold.log"
        exit 0
    fi
    sleep 0.5
done
echo "新版服务健康检查失败。" >&2
exit 1
