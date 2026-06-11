#!/bin/zsh
#
# Live deployment-readiness test for HP 5 Series AI Noise Cancellation OFF.

set -u

SCRIPT_DIR="${0:A:h}"
APPLE_HELPER="${SCRIPT_DIR}/hp-vcp-set-apple-silicon"
CLASSIC_HELPER="${SCRIPT_DIR}/hp-vcp-set"
VCP_CODE="${HP_AI_NOISE_VCP_CODE:-E8}"
OFF_VALUE="${HP_AI_NOISE_OFF_VALUE:-3300}"
MAX_DISPLAY_INDEX="${HP_MAX_DISPLAY_INDEX:-8}"

host_arch() {
    /usr/bin/arch 2>/dev/null || /usr/bin/uname -m
}

print_inventory() {
    /usr/bin/printf 'macOS: %s\n' "$(/usr/bin/sw_vers -productVersion 2>/dev/null || /usr/bin/printf unknown)"
    /usr/bin/printf 'Arch: %s\n' "$(host_arch)"
    /usr/bin/printf '\nDisplay evidence:\n'
    /usr/sbin/system_profiler SPDisplaysDataType 2>/dev/null | /usr/bin/grep -i -E 'HP 534|HP 527|HP 524|Resolution|Connection Type|Display Serial|Online' || true
    /usr/sbin/ioreg -lw0 2>/dev/null | /usr/bin/grep -i -E 'HP 534|HP 527|HP 524|HP 5|HPN|534pm|527pm|524pm' || true
    /usr/sbin/ioreg -rc DCPAVServiceProxy -d 1 2>/dev/null | /usr/bin/grep -E 'DCPAVServiceProxy|Location|Unit|IOAVServiceUserInterfaceSupported' || true
    /usr/sbin/ioreg -rc DCPDPDeviceProxy -d 1 2>/dev/null | /usr/bin/grep -E 'DCPDPDeviceProxy|Location|SinkDeviceID|Unit' || true
}

target_detected() {
    local report
    report="$(/usr/sbin/system_profiler SPDisplaysDataType 2>/dev/null; /usr/sbin/ioreg -lw0 2>/dev/null | /usr/bin/grep -i -E 'HP 534|HP 527|HP 524|534pm|527pm|524pm' || true)"
    [[ "$(/usr/bin/printf '%s' "$report" | /usr/bin/tr '[:upper:]' '[:lower:]')" == *"534pm"* ||
       "$(/usr/bin/printf '%s' "$report" | /usr/bin/tr '[:upper:]' '[:lower:]')" == *"527pm"* ||
       "$(/usr/bin/printf '%s' "$report" | /usr/bin/tr '[:upper:]' '[:lower:]')" == *"524pm"* ]]
}

run_apple_silicon_test() {
    [[ "$(host_arch)" == "arm64" || "$(host_arch)" == "arm64e" ]] || return 2
    [[ -x "$APPLE_HELPER" ]] || return 2

    /usr/bin/printf '\nTesting Apple Silicon DCPAVService DDC path...\n'
    "$APPLE_HELPER" --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --repeats 6 --verbose
}

run_classic_test() {
    local display successes
    [[ -x "$CLASSIC_HELPER" ]] || return 2

    /usr/bin/printf '\nTesting classic IOFramebuffer DDC path...\n'
    /usr/bin/printf 'All detected framebuffers:\n'
    if "$CLASSIC_HELPER" --all --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --timeout 15 --verbose; then
        return 0
    fi

    /usr/bin/printf '\nAll-framebuffers classic test did not complete successfully. Trying display indexes 1-%s...\n' "$MAX_DISPLAY_INDEX"
    successes=0
    for display in $(/usr/bin/seq 1 "$MAX_DISPLAY_INDEX"); do
        /usr/bin/printf 'Display index %s:\n' "$display"
        if "$CLASSIC_HELPER" --display "$display" --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --timeout 15 --verbose; then
            successes=$((successes + 1))
        fi
    done

    [[ "$successes" -gt 0 ]]
}

print_inventory

if ! target_detected; then
    /usr/bin/printf '\nDEPLOYMENT READY: NO\n'
    /usr/bin/printf 'No supported HP 5-series display was detected by macOS.\n'
    exit 1
fi

if [[ "$(/usr/bin/id -u)" -ne 0 ]]; then
    /usr/bin/printf '\nDEPLOYMENT READY: NO\n'
    /usr/bin/printf 'Run this live test with sudo so the Apple Silicon display service can be opened.\n'
    exit 1
fi

if run_apple_silicon_test; then
    /usr/bin/printf '\nDEPLOYMENT READY: YES\n'
    /usr/bin/printf 'The Apple Silicon DCPAVService DDC path accepted the HP AI Noise Cancellation OFF command.\n'
    exit 0
fi

if run_classic_test; then
    /usr/bin/printf '\nDEPLOYMENT READY: YES\n'
    /usr/bin/printf 'The classic IOFramebuffer DDC path accepted the HP AI Noise Cancellation OFF command.\n'
    exit 0
fi

/usr/bin/printf '\nDEPLOYMENT READY: NO\n'
/usr/bin/printf 'No macOS DDC path accepted the HP AI Noise Cancellation OFF command.\n'
exit 1
