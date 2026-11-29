#!/bin/bash
# Build ad-hoc signed, stop any running copy, install to /Applications/NTS Radio.app,
# register and launch once, then prove the running host is the freshly installed one.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

export LC_ALL=C
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
INSTALLED="/Applications/NTS Radio.app"
BUILD_DIR="build"
APP="$BUILD_DIR/Build/Products/Release/NTSWidgetHost.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost -configuration Release \
    -derivedDataPath "$BUILD_DIR" build CODE_SIGN_IDENTITY=- | tail -5

# Stop the old host and extension first: replacing the bundle under a running
# process leaves the desktop widget talking to stale code.
OLD_PIDS="$(pgrep -x NTSWidgetHost || true) $(pgrep -x NTSWidgetExtension || true)"

any_alive() {
    local pid
    for pid in $OLD_PIDS; do
        if kill -0 "$pid" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

wait_for_exit() {
    local _
    for _ in $(seq 1 30); do
        any_alive || return 0
        sleep 0.1
    done
    return 1
}

pkill -x NTSWidgetHost || true
pkill -x NTSWidgetExtension || true
if ! wait_for_exit; then
    for pid in $OLD_PIDS; do
        if kill -0 "$pid" 2>/dev/null; then
            echo "warning: old process $pid still running after 3s; sending SIGKILL" >&2
            kill -9 "$pid" 2>/dev/null || true
        fi
    done
    if ! wait_for_exit; then
        for pid in $OLD_PIDS; do
            kill -0 "$pid" 2>/dev/null && echo "error: old process $pid survived SIGKILL; not replacing the bundle" >&2
        done
        exit 1
    fi
fi

# Every process started from here on postdates the install: the sleep moves the
# clock past INSTALL_EPOCH so a strict comparison against 1 s lstart works.
INSTALL_EPOCH="$(date +%s)"
sleep 1
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
rm -rf "$BUILD_DIR"
"$LSREGISTER" -f -R "$INSTALLED"
open -g "$INSTALLED"

# The new host must be a fresh process, running the installed binary, started
# after the install began.
BINARY="$INSTALLED/Contents/MacOS/NTSWidgetHost"
is_old_pid() {
    local old
    for old in $OLD_PIDS; do
        [ "$old" = "$1" ] && return 0
    done
    return 1
}

NEW_PID=""
for _ in $(seq 1 50); do
    for pid in $(pgrep -x NTSWidgetHost || true); do
        is_old_pid "$pid" && continue
        [ "$(ps -o comm= -p "$pid")" = "$BINARY" ] || continue
        NEW_PID="$pid"
        break
    done
    [ -n "$NEW_PID" ] && break
    sleep 0.1
done
if [ -z "$NEW_PID" ]; then
    echo "error: no new NTSWidgetHost running $BINARY" >&2
    pgrep -lx NTSWidgetHost >&2 || true
    exit 1
fi

LSTART="$(ps -o lstart= -p "$NEW_PID")"
START_EPOCH="$(date -j -f "%a %b %d %T %Y" "$(echo "$LSTART" | xargs)" +%s)"
echo "install started: $(date -r "$INSTALL_EPOCH")"
echo "binary mtime: $(date -r "$(stat -f %m "$BINARY")")"
echo "host pid $NEW_PID lstart: $LSTART"
if [ "$START_EPOCH" -le "$INSTALL_EPOCH" ]; then
    echo "error: host pid $NEW_PID did not start after the install; a stale host is running" >&2
    exit 1
fi
echo "ok: host pid $NEW_PID ($BINARY) started after the install"
