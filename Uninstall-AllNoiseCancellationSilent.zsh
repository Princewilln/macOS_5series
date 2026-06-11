#!/bin/zsh
#
# HP 5 Series - Silent AI Noise Cancellation OFF Uninstaller for macOS.

set -u

INSTALL_PATH="/Library/Application Support/HP5SeriesAINoiseSilent"
LOG_ROOT="/Library/Logs/HP5SeriesAINoiseSilent"
PLIST_PATH="/Library/LaunchDaemons/com.hp.hp5series.ainoisecancellation.off.plist"
LABEL="com.hp.hp5series.ainoisecancellation.off"
LEGACY_INSTALL_PATH="/Library/Application Support/HP5SeriesAINoiseSilentV4"
LEGACY_PLIST_PATH="/Library/LaunchDaemons/com.hp.hp5series.ainoisecancellation.off.v4.plist"
LEGACY_LABEL="com.hp.hp5series.ainoisecancellation.off.v4"
UNINSTALL_LOG="${LOG_ROOT}/uninstall.log"

log() {
    /bin/mkdir -p "$LOG_ROOT"
    /usr/bin/printf '%s : %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$UNINSTALL_LOG"
}

if [[ "$(/usr/bin/id -u)" -ne 0 ]]; then
    /usr/bin/printf 'ERROR: Uninstaller must run as root.\n' >&2
    exit 1
fi

log "Starting macOS_5series silent uninstall."

/bin/launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true
/bin/launchctl bootout "system/${LABEL}" >/dev/null 2>&1 || true
/bin/launchctl unload -w "$PLIST_PATH" >/dev/null 2>&1 || true
/bin/launchctl bootout system "$LEGACY_PLIST_PATH" >/dev/null 2>&1 || true
/bin/launchctl bootout "system/${LEGACY_LABEL}" >/dev/null 2>&1 || true
/bin/launchctl unload -w "$LEGACY_PLIST_PATH" >/dev/null 2>&1 || true
log "Unloaded LaunchDaemon '${LABEL}' if present."

if [[ -f "$PLIST_PATH" ]]; then
    /bin/rm -f "$PLIST_PATH"
    log "Removed LaunchDaemon '${PLIST_PATH}'."
fi

if [[ -f "$LEGACY_PLIST_PATH" ]]; then
    /bin/rm -f "$LEGACY_PLIST_PATH"
    log "Removed legacy LaunchDaemon '${LEGACY_PLIST_PATH}'."
fi

if [[ -d "$INSTALL_PATH" ]]; then
    /bin/rm -rf "$INSTALL_PATH"
    log "Removed install folder '${INSTALL_PATH}'."
fi

if [[ -d "$LEGACY_INSTALL_PATH" ]]; then
    /bin/rm -rf "$LEGACY_INSTALL_PATH"
    log "Removed legacy install folder '${LEGACY_INSTALL_PATH}'."
fi

log "macOS_5series silent uninstall completed. Logs were left in place for audit/troubleshooting."

/usr/bin/printf 'Silent HP AI Noise Cancellation OFF LaunchDaemon and worker removed.\n'
/usr/bin/printf 'Logs remain at: %s\n' "$LOG_ROOT"
exit 0
