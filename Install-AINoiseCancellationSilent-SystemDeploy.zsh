#!/bin/zsh
#
# HP 5 Series - Silent AI Noise Cancellation OFF Installer for macOS.

set -u

INSTALL_PATH="/Library/Application Support/HP5SeriesAINoiseSilent"
LOG_ROOT="/Library/Logs/HP5SeriesAINoiseSilent"
WORKER_NAME="SetAINoiseOff.zsh"
CLASSIC_HELPER_NAME="hp-vcp-set"
CLASSIC_HELPER_SOURCE_NAME="hp-vcp-set.c"
APPLE_HELPER_NAME="hp-vcp-set-apple-silicon"
APPLE_HELPER_SOURCE_NAME="hp-vcp-set-apple-silicon.m"
CONFIG_TEMPLATE_NAME="config.env"
PLIST_PATH="/Library/LaunchDaemons/com.hp.hp5series.ainoisecancellation.off.plist"
LABEL="com.hp.hp5series.ainoisecancellation.off"
INSTALL_LOG="${LOG_ROOT}/install.log"
START_INTERVAL_SECONDS="${HP_START_INTERVAL_SECONDS:-300}" # Default to 300 seconds
PACKAGE_VERSION="2026.06.10.customer.1"

log() {
    /bin/mkdir -p "$LOG_ROOT"
    /usr/bin/printf '%s : %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$INSTALL_LOG"
}

fail() {
    log "Installation failed. $1"
    /usr/bin/printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

host_arch() {
    /usr/bin/arch 2>/dev/null || /usr/bin/uname -m
}

unload_existing_job() {
    /bin/launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true
    /bin/launchctl bootout "system/${LABEL}" >/dev/null 2>&1 || true
    /bin/launchctl unload -w "$PLIST_PATH" >/dev/null 2>&1 || true
}

install_executable() {
    local source="$1"
    local dest="$2"
    local name="$3"

    [[ -f "$source" ]] || fail "Required file not found: ${source}"
    /bin/cp "$source" "$dest" || fail "Unable to copy ${name}."
    /usr/sbin/chown root:wheel "$dest"
    /bin/chmod 755 "$dest"
    /usr/bin/xattr -d com.apple.quarantine "$dest" >/dev/null 2>&1 || true
    /usr/bin/xattr -d com.apple.provenance "$dest" >/dev/null 2>&1 || true
    log "Installed ${name} to '${dest}'."
}

compile_apple_helper_if_needed() {
    local arch
    arch="$(host_arch)"
    [[ "$arch" == "arm64" || "$arch" == "arm64e" ]] || return 0
    [[ -x "${INSTALL_PATH}/${APPLE_HELPER_NAME}" ]] && return 0
    [[ -f "${INSTALL_PATH}/${APPLE_HELPER_SOURCE_NAME}" ]] || fail "Apple Silicon helper source is missing."
    [[ -x /usr/bin/clang ]] || fail "Apple Silicon helper binary is missing and clang is not available to rebuild it."

    if CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/hp5series-clang-cache" /usr/bin/clang -Wall -Wextra -Werror -fmodules -framework CoreFoundation -framework IOKit "${INSTALL_PATH}/${APPLE_HELPER_SOURCE_NAME}" -o "${INSTALL_PATH}/${APPLE_HELPER_NAME}" >> "$INSTALL_LOG" 2>&1; then
        /usr/sbin/chown root:wheel "${INSTALL_PATH}/${APPLE_HELPER_NAME}"
        /bin/chmod 755 "${INSTALL_PATH}/${APPLE_HELPER_NAME}"
        log "Compiled Apple Silicon helper locally."
        return 0
    fi

    fail "Apple Silicon helper could not be compiled."
}

if [[ "$(/usr/bin/id -u)" -ne 0 ]]; then
    fail "Installer must run as root."
fi

SCRIPT_DIR="${0:A:h}"
SOURCE_WORKER="${SCRIPT_DIR}/${WORKER_NAME}"
SOURCE_CLASSIC_HELPER="${SCRIPT_DIR}/${CLASSIC_HELPER_NAME}"
SOURCE_CLASSIC_HELPER_C="${SCRIPT_DIR}/${CLASSIC_HELPER_SOURCE_NAME}"
SOURCE_APPLE_HELPER="${SCRIPT_DIR}/${APPLE_HELPER_NAME}"
SOURCE_APPLE_HELPER_M="${SCRIPT_DIR}/${APPLE_HELPER_SOURCE_NAME}"
SOURCE_CONFIG_TEMPLATE="${SCRIPT_DIR}/${CONFIG_TEMPLATE_NAME}"

[[ -f "$SOURCE_WORKER" ]] || fail "Worker script not found."
[[ -f "$SOURCE_CLASSIC_HELPER" ]] || fail "Classic DDC helper not found."
[[ -f "$SOURCE_APPLE_HELPER_M" ]] || fail "Apple Silicon DDC helper source not found."

log "Starting macOS_5series silent installation. PackageVersion=${PACKAGE_VERSION} macOS=$(/usr/bin/sw_vers -productVersion 2>/dev/null || /usr/bin/printf unknown) Arch=$(host_arch)."

unload_existing_job
/usr/bin/pkill -f "${INSTALL_PATH}/${WORKER_NAME}" >/dev/null 2>&1 || true
/usr/bin/pkill -f "${INSTALL_PATH}/${CLASSIC_HELPER_NAME}" >/dev/null 2>&1 || true
/usr/bin/pkill -f "${INSTALL_PATH}/${APPLE_HELPER_NAME}" >/dev/null 2>&1 || true

/bin/mkdir -p "$INSTALL_PATH" "$LOG_ROOT" || fail "Unable to create installation folders."
/usr/sbin/chown root:wheel "$INSTALL_PATH" "$LOG_ROOT"
/bin/chmod 755 "$INSTALL_PATH"
/bin/chmod 755 "$LOG_ROOT"
/usr/bin/touch "$INSTALL_LOG" "${LOG_ROOT}/SetAINoiseOff.log" "${LOG_ROOT}/${LABEL}.out" "${LOG_ROOT}/${LABEL}.err"
/usr/sbin/chown root:wheel "$INSTALL_LOG" "${LOG_ROOT}/SetAINoiseOff.log" "${LOG_ROOT}/${LABEL}.out" "${LOG_ROOT}/${LABEL}.err"
/bin/chmod 644 "$INSTALL_LOG" "${LOG_ROOT}/SetAINoiseOff.log" "${LOG_ROOT}/${LABEL}.out" "${LOG_ROOT}/${LABEL}.err"

install_executable "$SOURCE_WORKER" "${INSTALL_PATH}/${WORKER_NAME}" "worker script"
install_executable "$SOURCE_CLASSIC_HELPER" "${INSTALL_PATH}/${CLASSIC_HELPER_NAME}" "classic IOFramebuffer DDC helper"

if [[ -f "$SOURCE_CLASSIC_HELPER_C" ]]; then
    /bin/cp "$SOURCE_CLASSIC_HELPER_C" "${INSTALL_PATH}/${CLASSIC_HELPER_SOURCE_NAME}" || fail "Unable to copy classic helper source."
    /usr/sbin/chown root:wheel "${INSTALL_PATH}/${CLASSIC_HELPER_SOURCE_NAME}"
    /bin/chmod 644 "${INSTALL_PATH}/${CLASSIC_HELPER_SOURCE_NAME}"
fi

/bin/cp "$SOURCE_APPLE_HELPER_M" "${INSTALL_PATH}/${APPLE_HELPER_SOURCE_NAME}" || fail "Unable to copy Apple Silicon helper source."
/usr/sbin/chown root:wheel "${INSTALL_PATH}/${APPLE_HELPER_SOURCE_NAME}"
/bin/chmod 644 "${INSTALL_PATH}/${APPLE_HELPER_SOURCE_NAME}"
log "Installed Apple Silicon helper source."

if [[ -f "$SOURCE_APPLE_HELPER" ]]; then
    install_executable "$SOURCE_APPLE_HELPER" "${INSTALL_PATH}/${APPLE_HELPER_NAME}" "Apple Silicon DCPAVService DDC helper"
fi
compile_apple_helper_if_needed

if [[ -f "$SOURCE_CONFIG_TEMPLATE" ]]; then
    if [[ ! -f "${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}" ]]; then
        /bin/cp "$SOURCE_CONFIG_TEMPLATE" "${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}" || fail "Unable to copy configuration template."
        /usr/sbin/chown root:wheel "${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}"
        /bin/chmod 644 "${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}"
        log "Installed default configuration '${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}'."
    else
        log "Existing configuration '${INSTALL_PATH}/${CONFIG_TEMPLATE_NAME}' was preserved."
    fi
fi

/bin/cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/zsh</string>
        <string>${INSTALL_PATH}/${WORKER_NAME}</string>
    </array>
    <key>RunAtLoad</key>
    <true />
    <key>StartInterval</key>
    <integer>${START_INTERVAL_SECONDS}</integer>
    <key>StandardOutPath</key>
    <string>${LOG_ROOT}/${LABEL}.out</string>
    <key>StandardErrorPath</key>
    <string>${LOG_ROOT}/${LABEL}.err</string>
</dict>
</plist>
PLIST

/usr/sbin/chown root:wheel "$PLIST_PATH"
/bin/chmod 644 "$PLIST_PATH"
/usr/bin/plutil -lint "$PLIST_PATH" >/dev/null || fail "Generated LaunchDaemon plist is invalid."
log "Created LaunchDaemon '${PLIST_PATH}'."

unload_existing_job
if /bin/launchctl bootstrap system "$PLIST_PATH" >/dev/null 2>&1; then
    /bin/launchctl kickstart -k "system/${LABEL}" >/dev/null 2>&1 || true
    log "Loaded and started LaunchDaemon '${LABEL}' in the system domain."
elif /bin/launchctl load -w "$PLIST_PATH" >/dev/null 2>&1; then
    /bin/launchctl start "$LABEL" >/dev/null 2>&1 || true
    log "Loaded and started LaunchDaemon '${LABEL}' using launchctl load fallback."
else
    fail "LaunchDaemon was installed but could not be bootstrapped."
fi

log "macOS_5series silent installation completed successfully."

/usr/bin/printf 'Silent HP AI Noise Cancellation OFF package installed successfully.\n'
/usr/bin/printf 'Install log: %s\n' "$INSTALL_LOG"
/usr/bin/printf 'LaunchDaemon: %s\n' "$PLIST_PATH"
exit 0
