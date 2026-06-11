#!/bin/zsh
#
# HP 5 Series - AI Noise Cancellation OFF worker for macOS.

set -u

LABEL="com.hp.hp5series.ainoisecancellation.off"
PACKAGE_VERSION="2026.06.10.customer.1"
SCRIPT_DIR="${0:A:h}"
INSTALL_PATH="/Library/Application Support/HP5SeriesAINoiseSilent"
CONFIG_FILE="${INSTALL_PATH}/config.env"
LOG_ROOT="/Library/Logs/HP5SeriesAINoiseSilent"
RUNTIME_LOG="${LOG_ROOT}/SetAINoiseOff.log"

DEFAULT_SUPPORTED_MODELS="534pm 527pm 524pm"

if [[ -r "$CONFIG_FILE" ]]; then
    source "$CONFIG_FILE"
fi

VCP_CODE="${HP_AI_NOISE_VCP_CODE:-E8}"
OFF_VALUE="${HP_AI_NOISE_OFF_VALUE:-3300}"
MAX_DISPLAY_INDEX="${HP_MAX_DISPLAY_INDEX:-8}"
HELPER_TIMEOUT_SECONDS="${HP_HELPER_TIMEOUT_SECONDS:-15}"
APPLE_SILICON_REPEATS="${HP_APPLE_SILICON_REPEATS:-6}"

log() {
    local line
    line="$(/usr/bin/printf '%s : %s' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$1")"
    /bin/mkdir -p "$LOG_ROOT" 2>/dev/null || true
    /usr/bin/printf '%s\n' "$line" >> "$RUNTIME_LOG" 2>/dev/null || true
    /usr/bin/printf '%s\n' "$line"
}

log_output() {
    local prefix="$1"
    local output="$2"

    [[ -n "$output" ]] || return 0
    while IFS= read -r line; do
        log "${prefix}: ${line}"
    done <<< "$output"
}

host_arch() {
    /usr/bin/arch 2>/dev/null || /usr/bin/uname -m
}

macos_version() {
    /usr/bin/sw_vers -productVersion 2>/dev/null || /usr/bin/printf 'unknown'
}

display_report() {
    /usr/sbin/system_profiler SPDisplaysDataType 2>/dev/null || true
    /usr/sbin/ioreg -lw0 2>/dev/null | /usr/bin/grep -i -E 'HP 534|HP 527|HP 524|HP 5|HPN|534pm|527pm|524pm' || true
    /usr/sbin/ioreg -rc DCPAVServiceProxy -d 1 2>/dev/null || true
    /usr/sbin/ioreg -rc DCPDPDeviceProxy -d 1 2>/dev/null || true
}

target_display_detected() {
    local report lower_report model supported_models

    report="$(display_report)"
    log "Display inventory completed. OutputBytes=${#report}."
    lower_report="$(/usr/bin/printf '%s' "$report" | /usr/bin/tr '[:upper:]' '[:lower:]')"
    supported_models="${HP_SUPPORTED_MONITOR_MATCHES:-$DEFAULT_SUPPORTED_MODELS}"

    for model in ${(z)supported_models}; do
        [[ -n "$model" ]] || continue
        if [[ "$lower_report" == *"${model:l}"* ]]; then
            log "Detected supported HP monitor match '${model}'."
            return 0
        fi
    done

    log "No supported HP 5-series target model was detected. No VCP command was sent."
    return 1
}

run_command_with_timeout() {
    local timeout_seconds="$1"
    local output_file pid elapsed exit_code output
    shift

    output_file="${TMPDIR:-/tmp}/${LABEL}.$$.out"
    : > "$output_file" 2>/dev/null || output_file="/tmp/${LABEL}.$$.out"
    : > "$output_file" || return 125

    "$@" > "$output_file" 2>&1 &
    pid=$!
    elapsed=0

    while /bin/kill -0 "$pid" 2>/dev/null; do
        if [[ "$elapsed" -ge "$timeout_seconds" ]]; then
            /bin/kill -TERM "$pid" 2>/dev/null || true
            /bin/sleep 1
            /bin/kill -KILL "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            output="$(/bin/cat "$output_file" 2>/dev/null || true)"
            /bin/rm -f "$output_file" 2>/dev/null || true
            /usr/bin/printf '%s' "$output"
            return 124
        fi
        /bin/sleep 1
        elapsed=$((elapsed + 1))
    done

    wait "$pid"
    exit_code=$?
    output="$(/bin/cat "$output_file" 2>/dev/null || true)"
    /bin/rm -f "$output_file" 2>/dev/null || true
    /usr/bin/printf '%s' "$output"
    return "$exit_code"
}

run_apple_silicon_helper() {
    local helper output exit_code
    helper="${INSTALL_PATH}/hp-vcp-set-apple-silicon"
    [[ -x "$helper" ]] || helper="${SCRIPT_DIR}/hp-vcp-set-apple-silicon"
    [[ -x "$helper" ]] || return 2

    if [[ "$(host_arch)" != "arm64" && "$(host_arch)" != "arm64e" ]]; then
        return 2
    fi

    log "Attempting Apple Silicon DCPAVService DDC helper '${helper}' with VCP=0x${VCP_CODE} Value=0x${OFF_VALUE} Repeats=${APPLE_SILICON_REPEATS}."
    output="$(run_command_with_timeout "$HELPER_TIMEOUT_SECONDS" "$helper" --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --repeats "$APPLE_SILICON_REPEATS" --verbose)"
    exit_code=$?
    log_output "Apple Silicon helper output exit=${exit_code}" "$output"

    return "$exit_code"
}

run_classic_helper_displays() {
    local helper display output exit_code successes attempts timed_out
    helper="${INSTALL_PATH}/hp-vcp-set"
    [[ -x "$helper" ]] || helper="${SCRIPT_DIR}/hp-vcp-set"
    [[ -x "$helper" ]] || return 2

    successes=0
    attempts=0
    timed_out=0

    log "Attempting classic IOFramebuffer DDC helper '${helper}' across all detected framebuffers with VCP=0x${VCP_CODE} Value=0x${OFF_VALUE}."
    output="$(run_command_with_timeout "$HELPER_TIMEOUT_SECONDS" "$helper" --all --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --timeout "$HELPER_TIMEOUT_SECONDS" --verbose)"
    exit_code=$?
    log_output "Classic helper output all-framebuffers exit=${exit_code}" "$output"
    if [[ "$exit_code" -eq 0 ]]; then
        return 0
    elif [[ "$exit_code" -eq 124 ]]; then
        timed_out=$((timed_out + 1))
    fi

    for display in $(/usr/bin/seq 1 "$MAX_DISPLAY_INDEX"); do
        attempts=$((attempts + 1))
        log "Attempting classic IOFramebuffer DDC helper '${helper}' for display index ${display} with VCP=0x${VCP_CODE} Value=0x${OFF_VALUE}."
        output="$(run_command_with_timeout "$HELPER_TIMEOUT_SECONDS" "$helper" --display "$display" --vcp "0x${VCP_CODE}" --value "0x${OFF_VALUE}" --timeout "$HELPER_TIMEOUT_SECONDS" --verbose)"
        exit_code=$?
        log_output "Classic helper output display=${display} exit=${exit_code}" "$output"

        if [[ "$exit_code" -eq 0 ]]; then
            successes=$((successes + 1))
        elif [[ "$exit_code" -eq 124 ]]; then
            timed_out=$((timed_out + 1))
        fi
    done

    log "Classic helper display attempts: ${attempts}. Successes: ${successes}. Timeouts: ${timed_out}."
    [[ "$successes" -gt 0 ]]
}

set_ai_noise_off() {
    local result

    run_apple_silicon_helper
    result=$?
    if [[ "$result" -eq 0 ]]; then
        log "Set AI Noise Cancellation OFF succeeded using Apple Silicon DCPAVService DDC helper."
        return 0
    fi
    [[ "$result" -ne 2 ]] && log "Apple Silicon helper was present but did not complete successfully. ExitCode=${result}."

    run_classic_helper_displays
    result=$?
    if [[ "$result" -eq 0 ]]; then
        log "Set AI Noise Cancellation OFF succeeded using classic IOFramebuffer DDC helper."
        return 0
    fi
    [[ "$result" -ne 2 ]] && log "Classic helper was present but did not complete successfully. ExitCode=${result}."

    return 1
}

log "Starting AI Noise Cancellation OFF run as '$(/usr/bin/id -un)' uid=$(/usr/bin/id -u). PackageVersion=${PACKAGE_VERSION} macOS=$(macos_version) Arch=$(host_arch)."
log "Configuration: VCP=0x${VCP_CODE} OffValue=0x${OFF_VALUE} MaxDisplayIndex=${MAX_DISPLAY_INDEX} Timeout=${HELPER_TIMEOUT_SECONDS}s."

if ! target_display_detected; then
    exit 0
fi

applied=0
for run_attempt in 1 2 3; do
    if set_ai_noise_off; then
        applied=1
        break
    fi

    log "Run attempt ${run_attempt} did not apply successfully. Retrying after delay."
    /bin/sleep 5
done

if [[ "$applied" -eq 0 ]]; then
    log "AI Noise Cancellation OFF was not applied after retries."
fi

exit 0
