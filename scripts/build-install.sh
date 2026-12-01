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
EXTENSION_SUBPATH="Contents/PlugIns/NTSWidgetExtension.appex"
HOST_ENTITLEMENTS="NTSWidgetHost/NTSWidgetHost.entitlements"
EXTENSION_ENTITLEMENTS="NTSWidgetExtension/NTSWidgetExtension.entitlements"
PROCESS_NAMES="NTSWidgetHost NTSWidgetExtension"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

die() {
    echo "error: $*" >&2
    exit 1
}

# Fail-closed pgrep: exit 0 prints the PIDs, exit 1 means none, and anything
# else (bad arguments, sysctl failure) aborts rather than reading as "none".
# Callers assign the output first and add `|| exit 1`: a `for` over a command
# substitution swallows its status, and `set -e` is suspended inside functions
# called from an `if` / `||` condition.
list_pids() {
    local out rc=0
    out="$(pgrep -x "$1")" || rc=$?
    case "$rc" in
        0) echo "$out" ;;
        1) ;;
        *) echo "error: pgrep -x $1 failed with exit $rc" >&2; exit 1 ;;
    esac
}

# Every live host or extension PID, from pgrep rather than `kill -0`: kill -0
# also fails with EPERM for a process that is very much alive.
live_pids() {
    local name pids all=""
    for name in $PROCESS_NAMES; do
        pids="$(list_pids "$name")" || exit 1
        all="$all $pids"
    done
    echo "$all" | xargs
}

wait_until_none_alive() {
    local _ pids
    for _ in $(seq 1 30); do
        pids="$(live_pids)" || exit 1
        [ -z "$pids" ] && return 0
        sleep 0.1
    done
    return 1
}

require_none_alive() {
    local pids
    pids="$(live_pids)" || exit 1
    [ -z "$pids" ] || die "NTSWidgetHost/NTSWidgetExtension still running (pids: $pids) $1; not replacing the bundle"
}

# Prints the entitlements of a signed bundle as compact JSON, `{}` for none.
entitlements_json() {
    local xml
    xml="$(codesign -d --entitlements :- "$1" 2>/dev/null)" || die "codesign could not read $1"
    if [ -z "$xml" ]; then
        echo "{}"
        return
    fi
    printf '%s' "$xml" | plutil -convert json -o - - || die "could not parse the entitlements of $1"
}

has_get_task_allow() {
    local json
    json="$(entitlements_json "$1")" || exit 1
    case "$json" in
        *com.apple.security.get-task-allow*) return 0 ;;
        *) return 1 ;;
    esac
}

# --- Build -----------------------------------------------------------------

# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO stops Xcode adding get-task-allow to
# the ad-hoc signature.
xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost -configuration Release \
    -derivedDataPath "$BUILD_DIR" build \
    CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO | tail -5

if has_get_task_allow "$APP/$EXTENSION_SUBPATH" || has_get_task_allow "$APP"; then
    echo "get-task-allow found in the build; re-signing with the checked-in entitlements"
    # Inner bundle first: re-signing the host seals the extension's signature.
    codesign --force --sign - --entitlements "$EXTENSION_ENTITLEMENTS" "$APP/$EXTENSION_SUBPATH"
    codesign --force --sign - --entitlements "$HOST_ENTITLEMENTS" "$APP"
fi

# --- Stop the running copy --------------------------------------------------

# Replacing the bundle under a running process leaves the desktop widget
# talking to stale code.
OLD_PIDS="$(live_pids)" || exit 1
if [ -n "$OLD_PIDS" ]; then
    echo "stopping old processes: $OLD_PIDS"
    for pid in $OLD_PIDS; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    if ! wait_until_none_alive; then
        SURVIVORS="$(live_pids)" || exit 1
        echo "warning: still running after 3s SIGTERM (pids: $SURVIVORS); sending SIGKILL" >&2
        for pid in $SURVIVORS; do
            kill -KILL "$pid" 2>/dev/null || true
        done
        wait_until_none_alive || require_none_alive "after SIGKILL"
    fi
    echo "stopped old processes: $OLD_PIDS"
else
    echo "no old NTSWidgetHost/NTSWidgetExtension processes running"
fi
require_none_alive "after stopping"

# --- Install ----------------------------------------------------------------

# Every process started from here on postdates the install: the sleep moves the
# clock past INSTALL_EPOCH so a strict comparison against 1 s lstart works.
INSTALL_EPOCH="$(date +%s)"
sleep 1
# Nothing may have respawned in the meantime (chronod relaunching the extension).
require_none_alive "immediately before install"
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
rm -rf "$BUILD_DIR"

# --- Verify the installed signature ------------------------------------------

codesign --verify --deep --strict "$INSTALLED" || die "codesign --verify --deep --strict failed for $INSTALLED"
HOST_JSON="$(entitlements_json "$INSTALLED")" || exit 1
EXTENSION_JSON="$(entitlements_json "$INSTALLED/$EXTENSION_SUBPATH")" || exit 1
[ "$HOST_JSON" = "{}" ] || die "installed host entitlements must be empty, got $HOST_JSON"
[ "$EXTENSION_JSON" = '{"com.apple.security.app-sandbox":true}' ] \
    || die "installed extension entitlements must be only app-sandbox=true, got $EXTENSION_JSON"
echo "ok: host entitlements $HOST_JSON, extension entitlements $EXTENSION_JSON"

# --- Launch -----------------------------------------------------------------

BINARY="$INSTALLED/Contents/MacOS/NTSWidgetHost"
BINARY_MTIME="$(stat -f %m "$BINARY")"
# lstart has 1 s resolution: never launch in the binary's mtime second, so a
# strict START_EPOCH > BINARY_MTIME is meaningful.
while [ "$(date +%s)" -le "$BINARY_MTIME" ]; do
    sleep 0.2
done

"$LSREGISTER" -f -R "$INSTALLED"
open -g "$INSTALLED"

# --- Prove the new host is fresh ------------------------------------------------

# The new host must be a fresh process, running the installed binary, started
# after both the install began and the binary was written.
is_old_pid() {
    local old
    for old in $OLD_PIDS; do
        [ "$old" = "$1" ] && return 0
    done
    return 1
}

NEW_PID=""
for _ in $(seq 1 50); do
    CANDIDATES="$(list_pids NTSWidgetHost)" || exit 1
    for pid in $CANDIDATES; do
        is_old_pid "$pid" && continue
        [ "$(ps -ww -o comm= -p "$pid" || true)" = "$BINARY" ] || continue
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
is_old_pid "$NEW_PID" && die "host pid $NEW_PID is one of the old pids ($OLD_PIDS)"

# UTC on both sides so a DST shift cannot skew the comparison.
LSTART="$(TZ=UTC LC_ALL=C ps -o lstart= -p "$NEW_PID" | xargs)"
[ -n "$LSTART" ] || die "host pid $NEW_PID exited before its start time could be read"
START_EPOCH="$(TZ=UTC LC_ALL=C date -j -f "%a %b %d %T %Y" "$LSTART" +%s)"
echo "install started: $(TZ=UTC date -r "$INSTALL_EPOCH") ($INSTALL_EPOCH)"
echo "binary mtime:    $(TZ=UTC date -r "$BINARY_MTIME") ($BINARY_MTIME)"
echo "host pid $NEW_PID lstart: $LSTART UTC ($START_EPOCH)"
if [ "$START_EPOCH" -le "$INSTALL_EPOCH" ]; then
    die "host pid $NEW_PID did not start after the install; a stale host is running"
fi
if [ "$START_EPOCH" -le "$BINARY_MTIME" ]; then
    die "host pid $NEW_PID did not start after the installed binary was written"
fi
echo "ok: host pid $NEW_PID ($BINARY) is new and started after the install and the binary mtime"
