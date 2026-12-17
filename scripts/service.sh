# install.sh 和 uninstall.sh 共用。
[ "$(id -u)" = 0 ] || { echo "请用 sudo 运行" >&2; exit 1; }
LABEL=com.nathan.fancontrold
DIR=/Library/LaunchDaemons
BIN=/usr/local/libexec/fancontrold
DAEMON="$HERE/../MacOS/fancontrold"
[ -x "$DAEMON" ] || DAEMON="$HERE/../dist/FanBar.app/Contents/MacOS/fancontrold"
[ -x "$DAEMON" ] || { echo "找不到 fancontrold，请先运行 scripts/build.sh" >&2; exit 1; }

LOCK=/var/run/fanbar-install.lock
shlock -f "$LOCK" -p "$$" || { echo "已有安装或卸载操作正在进行。" >&2; exit 1; }
trap 'rm -f "$LOCK"' EXIT

loaded() { launchctl print "system/$1" >/dev/null 2>&1; }

stop_service() {
    local name="$1"
    if loaded "$name"; then
        launchctl bootout "system/$name" || return 1
        for _ in $(seq 30); do
            loaded "$name" || return 0
            sleep 0.5
        done
        echo "$name 未能停止，已中止操作。" >&2
        return 1
    fi
}

stop_daemon() {
    launchctl print system >/dev/null || return 1
    stop_service "$LABEL" || return 1
    # 等待进程真正退出，不能只依赖 launchd 标签消失。
    for _ in $(seq 20); do
        if ! pgrep -x fancontrold >/dev/null; then
            "$DAEMON" --release
            return $?
        fi
        sleep 0.5
    done
    echo "仍有 fancontrold 进程运行，保留原文件。" >&2
    return 1
}
