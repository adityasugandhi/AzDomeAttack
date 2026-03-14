#!/bin/bash
set -euo pipefail

# =============================================================================
# AzDome Dashcam Sync Daemon
# Continuously syncs dashcam footage over WiFi, uploads to YouTube, and manages
# local storage. Designed to run as a systemd service on Ubuntu/Debian.
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.env"

# ---------------------------------------------------------------------------
# Load configuration
# ---------------------------------------------------------------------------
if [[ ! -f "$CONFIG_FILE" ]]; then
    echo "[FATAL] Config file not found: $CONFIG_FILE"
    exit 1
fi
# shellcheck source=config.env
source "$CONFIG_FILE"

# Defaults for optional config values
DASHCAM_IP="${DASHCAM_IP:-192.168.1.254}"
SYNC_INTERVAL="${SYNC_INTERVAL:-30}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-${SCRIPT_DIR}/downloads}"
WIFI_IFACE="${WIFI_IFACE:-wlan0}"
WIFI_SSID="${WIFI_SSID:-M17 Pro_6a7841}"
WIFI_PASS="${WIFI_PASS:-12345678}"
DELETE_AFTER_UPLOAD="${DELETE_AFTER_UPLOAD:-false}"
MAX_PARALLEL_DOWNLOADS="${MAX_PARALLEL_DOWNLOADS:-3}"
HEARTBEAT_INTERVAL="${HEARTBEAT_INTERVAL:-60}"
CURL_TIMEOUT="${CURL_TIMEOUT:-30}"
CURL_DOWNLOAD_TIMEOUT="${CURL_DOWNLOAD_TIMEOUT:-600}"
MANIFEST_FILE="${SCRIPT_DIR}/synced-manifest.txt"
UPLOAD_SCRIPT="${SCRIPT_DIR}/youtube-upload.py"

BASE_URL="http://${DASHCAM_IP}"

# ---------------------------------------------------------------------------
# Runtime state
# ---------------------------------------------------------------------------
SHUTDOWN_REQUESTED=0
HEARTBEAT_PID=0
declare -a ACTIVE_DOWNLOAD_PIDS=()

# ---------------------------------------------------------------------------
# Signal handling
# ---------------------------------------------------------------------------
cleanup() {
    echo "[INFO] Shutdown requested, waiting for active downloads to finish..."
    SHUTDOWN_REQUESTED=1

    # Stop heartbeat keeper
    if [[ $HEARTBEAT_PID -ne 0 ]] && kill -0 "$HEARTBEAT_PID" 2>/dev/null; then
        kill "$HEARTBEAT_PID" 2>/dev/null || true
        wait "$HEARTBEAT_PID" 2>/dev/null || true
    fi

    # Wait for any active download jobs
    for pid in "${ACTIVE_DOWNLOAD_PIDS[@]}"; do
        if kill -0 "$pid" 2>/dev/null; then
            echo "[INFO] Waiting for download PID $pid ..."
            wait "$pid" 2>/dev/null || true
        fi
    done

    echo "[INFO] Daemon stopped cleanly."
    exit 0
}

trap cleanup SIGTERM SIGINT

# ---------------------------------------------------------------------------
# Logging helper
# ---------------------------------------------------------------------------
log() {
    local level="$1"; shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*"
}

# ---------------------------------------------------------------------------
# Ensure download directory exists
# ---------------------------------------------------------------------------
mkdir -p "$DOWNLOAD_DIR"
touch "$MANIFEST_FILE"

# ---------------------------------------------------------------------------
# WiFi connection management
# ---------------------------------------------------------------------------
wifi_has_ip() {
    local ip
    ip=$(ip -4 addr show "$WIFI_IFACE" 2>/dev/null \
         | grep -oP 'inet \K[0-9.]+' || true)
    [[ -n "$ip" ]]
}

wifi_connect() {
    log INFO "Attempting WiFi connection to '$WIFI_SSID' on $WIFI_IFACE ..."

    # Create a temporary wpa_supplicant config
    local wpa_conf
    wpa_conf=$(mktemp /tmp/wpa_azdome.XXXXXX.conf)
    cat > "$wpa_conf" <<WPAEOF
network={
    ssid="$WIFI_SSID"
    psk="$WIFI_PASS"
    key_mgmt=WPA-PSK
}
WPAEOF

    # Kill any existing wpa_supplicant on this interface
    sudo killall wpa_supplicant 2>/dev/null || true
    sleep 1

    sudo ip link set "$WIFI_IFACE" up 2>/dev/null || true
    sudo wpa_supplicant -B -i "$WIFI_IFACE" -c "$wpa_conf" 2>/dev/null || {
        log WARN "wpa_supplicant failed to start"
        rm -f "$wpa_conf"
        return 1
    }

    # Request DHCP lease
    sudo dhclient -timeout 15 "$WIFI_IFACE" 2>/dev/null || {
        log WARN "DHCP lease failed on $WIFI_IFACE"
        rm -f "$wpa_conf"
        return 1
    }

    rm -f "$wpa_conf"

    # Verify we got an IP
    sleep 2
    if wifi_has_ip; then
        log INFO "WiFi connected on $WIFI_IFACE"
        return 0
    else
        log WARN "WiFi connected but no IP assigned"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Dashcam API helpers
# ---------------------------------------------------------------------------
dashcam_request() {
    local cmd="$1"
    local timeout="${2:-$CURL_TIMEOUT}"
    curl -sf --max-time "$timeout" \
         --interface "$WIFI_IFACE" \
         "${BASE_URL}/?custom=1&cmd=${cmd}" 2>/dev/null
}

heartbeat() {
    local response
    response=$(dashcam_request 3016 10) || return 1
    if echo "$response" | grep -q '<Status>1</Status>'; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# Heartbeat keeper — runs in background to keep dashcam alive during downloads
# ---------------------------------------------------------------------------
start_heartbeat_keeper() {
    (
        while [[ $SHUTDOWN_REQUESTED -eq 0 ]]; do
            sleep "$HEARTBEAT_INTERVAL"
            if ! heartbeat; then
                log WARN "Background heartbeat failed"
            fi
        done
    ) &
    HEARTBEAT_PID=$!
}

stop_heartbeat_keeper() {
    if [[ $HEARTBEAT_PID -ne 0 ]] && kill -0 "$HEARTBEAT_PID" 2>/dev/null; then
        kill "$HEARTBEAT_PID" 2>/dev/null || true
        wait "$HEARTBEAT_PID" 2>/dev/null || true
    fi
    HEARTBEAT_PID=0
}

# ---------------------------------------------------------------------------
# XML parsing helpers (no xmllint dependency — uses grep/sed)
# ---------------------------------------------------------------------------
parse_file_list() {
    # Input: raw XML from cmd=3015
    # Output: lines of "NAME|FPATH|SIZE|TIME" (pipe-delimited)
    local xml="$1"

    # Flatten XML onto fewer lines so each <File>...</File> can be processed
    # Strategy: extract each <File> block, then pull fields from it
    echo "$xml" | tr -d '\r' | sed 's/<File>/\n<File>/g' | while IFS= read -r block; do
        # Only process lines that contain a <File> block
        echo "$block" | grep -q '<NAME>' || continue

        local name fpath size time_str
        name=$(echo "$block"  | grep -oP '<NAME>\K[^<]+' || true)
        fpath=$(echo "$block" | grep -oP '<FPATH>\K[^<]+' || true)
        size=$(echo "$block"  | grep -oP '<SIZE>\K[^<]+' || true)
        time_str=$(echo "$block" | grep -oP '<TIME>\K[^<]+' || true)

        if [[ -n "$name" && -n "$fpath" && -n "$size" ]]; then
            echo "${name}|${fpath}|${size}|${time_str}"
        fi
    done
}

# ---------------------------------------------------------------------------
# Determine download URL — try multiple formats
# ---------------------------------------------------------------------------
resolve_download_url() {
    local fpath="$1"
    local http_code

    # Format 1: strip "A:" prefix
    local url1="${BASE_URL}${fpath#A:}"
    http_code=$(curl -sf --max-time 10 --interface "$WIFI_IFACE" \
                -o /dev/null -w '%{http_code}' "$url1" 2>/dev/null || echo "000")
    if [[ "$http_code" == "200" ]]; then
        echo "$url1"
        return 0
    fi

    # Format 2: strip "A:/mnt/tfcard/" prefix
    local relative="${fpath#A:/mnt/tfcard/}"
    local url2="${BASE_URL}/${relative}"
    http_code=$(curl -sf --max-time 10 --interface "$WIFI_IFACE" \
                -o /dev/null -w '%{http_code}' "$url2" 2>/dev/null || echo "000")
    if [[ "$http_code" == "200" ]]; then
        echo "$url2"
        return 0
    fi

    # Format 3: cmd=4001 download endpoint
    local url3="${BASE_URL}/?custom=1&cmd=4001&str=${fpath}"
    http_code=$(curl -sf --max-time 10 --interface "$WIFI_IFACE" \
                -o /dev/null -w '%{http_code}' "$url3" 2>/dev/null || echo "000")
    if [[ "$http_code" == "200" ]]; then
        echo "$url3"
        return 0
    fi

    log WARN "All download URL formats failed for: $fpath"
    return 1
}

# ---------------------------------------------------------------------------
# Download a single file
# ---------------------------------------------------------------------------
download_file() {
    local name="$1"
    local fpath="$2"
    local expected_size="$3"

    # Determine subdirectory based on path (Normal vs Event)
    local subdir="Normal"
    if echo "$fpath" | grep -q "Event"; then
        subdir="Event"
    fi
    local dest_dir="${DOWNLOAD_DIR}/${subdir}"
    mkdir -p "$dest_dir"
    local dest_file="${dest_dir}/${name}"

    # If file already exists and matches expected size, skip download
    if [[ -f "$dest_file" ]]; then
        local existing_size
        existing_size=$(stat -c%s "$dest_file" 2>/dev/null || stat -f%z "$dest_file" 2>/dev/null || echo "0")
        if [[ "$existing_size" -eq "$expected_size" ]]; then
            log INFO "File already complete locally: $name ($existing_size bytes)"
            echo "$dest_file"
            return 0
        fi
        log INFO "Partial file detected ($existing_size / $expected_size bytes), resuming: $name"
    fi

    # Resolve the working download URL
    local url
    url=$(resolve_download_url "$fpath") || return 1

    log INFO "Downloading: $name ($(( expected_size / 1048576 )) MB)"
    local start_time
    start_time=$(date +%s)

    # Download with resume support
    if ! curl -f --max-time "$CURL_DOWNLOAD_TIMEOUT" \
              --interface "$WIFI_IFACE" \
              -C - \
              --retry 3 --retry-delay 5 --retry-max-time 120 \
              -o "$dest_file" \
              "$url" 2>/dev/null; then
        log ERROR "Download failed: $name"
        return 1
    fi

    local end_time
    end_time=$(date +%s)
    local elapsed=$(( end_time - start_time ))
    [[ $elapsed -eq 0 ]] && elapsed=1

    # Verify file size
    local actual_size
    actual_size=$(stat -c%s "$dest_file" 2>/dev/null || stat -f%z "$dest_file" 2>/dev/null || echo "0")
    if [[ "$actual_size" -ne "$expected_size" ]]; then
        log ERROR "Size mismatch for $name: expected=$expected_size actual=$actual_size"
        rm -f "$dest_file"
        return 1
    fi

    local speed_mbps
    speed_mbps=$(awk "BEGIN { printf \"%.2f\", $actual_size / 1048576 / $elapsed }")
    log INFO "Download complete: $name (${speed_mbps} MB/s, ${elapsed}s)"

    echo "$dest_file"
    return 0
}

# ---------------------------------------------------------------------------
# Upload to YouTube and manage manifest
# ---------------------------------------------------------------------------
upload_and_record() {
    local name="$1"
    local fpath="$2"
    local local_file="$3"

    if [[ ! -f "$UPLOAD_SCRIPT" ]]; then
        log ERROR "Upload script not found: $UPLOAD_SCRIPT"
        return 1
    fi

    log INFO "Uploading to YouTube: $name"

    # Build upload arguments from config
    local upload_args=("$local_file" "--privacy" "${YOUTUBE_PRIVACY:-private}")
    [[ -n "${YOUTUBE_PLAYLIST:-}" ]] && upload_args+=("--playlist" "$YOUTUBE_PLAYLIST")
    [[ -n "${YOUTUBE_TITLE_PREFIX:-}" ]] && upload_args+=("--title-prefix" "$YOUTUBE_TITLE_PREFIX")
    # Mark event recordings
    if echo "$fpath" | grep -q "Event"; then
        upload_args+=("--event")
    fi

    if python3 "$UPLOAD_SCRIPT" "${upload_args[@]}"; then
        log INFO "YouTube upload successful: $name"

        # Record in manifest
        echo "$fpath" >> "$MANIFEST_FILE"

        # Optionally delete local file
        if [[ "$DELETE_AFTER_UPLOAD" == "true" ]]; then
            rm -f "$local_file"
            log INFO "Deleted local file: $local_file"
        fi
        return 0
    else
        log ERROR "YouTube upload failed: $name"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Process a single file (download + upload) — meant to run as a background job
# ---------------------------------------------------------------------------
process_file() {
    local name="$1"
    local fpath="$2"
    local size="$3"

    local local_file
    local_file=$(download_file "$name" "$fpath" "$size") || return 1
    upload_and_record "$name" "$fpath" "$local_file" || return 1
}

# ---------------------------------------------------------------------------
# Check if a file path is already in the manifest
# ---------------------------------------------------------------------------
is_synced() {
    local fpath="$1"
    grep -qxF "$fpath" "$MANIFEST_FILE" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Main sync cycle
# ---------------------------------------------------------------------------
sync_cycle() {
    # Step 1: Check WiFi connectivity
    if ! wifi_has_ip; then
        log WARN "No IP on $WIFI_IFACE, attempting connection..."
        if ! wifi_connect; then
            log WARN "WiFi connection failed, skipping cycle"
            return 1
        fi
    fi

    # Step 2: Heartbeat check
    if ! heartbeat; then
        log WARN "Dashcam heartbeat failed, not reachable — skipping cycle"
        return 1
    fi
    log INFO "Dashcam heartbeat OK"

    # Step 3: Fetch file list
    local file_list_xml
    file_list_xml=$(dashcam_request 3015 30) || {
        log ERROR "Failed to fetch file list (cmd=3015)"
        return 1
    }

    # Step 4: Parse file list
    local parsed
    parsed=$(parse_file_list "$file_list_xml") || {
        log ERROR "Failed to parse file list XML"
        return 1
    }

    local total_files new_files
    total_files=$(echo "$parsed" | grep -c '.' || true)
    log INFO "Dashcam reports $total_files files"

    # Step 5: Filter out already-synced files
    local pending_files=()
    while IFS='|' read -r name fpath size time_str; do
        [[ -z "$name" ]] && continue
        if is_synced "$fpath"; then
            continue
        fi
        pending_files+=("${name}|${fpath}|${size}|${time_str}")
    done <<< "$parsed"

    new_files=${#pending_files[@]}
    if [[ $new_files -eq 0 ]]; then
        log INFO "All files are synced, nothing to do"
        return 0
    fi
    log INFO "$new_files new files to sync"

    # Step 6: Start heartbeat keeper for long download sessions
    start_heartbeat_keeper

    # Step 7: Process files in batches of MAX_PARALLEL_DOWNLOADS
    ACTIVE_DOWNLOAD_PIDS=()
    local batch_count=0

    for entry in "${pending_files[@]}"; do
        [[ $SHUTDOWN_REQUESTED -ne 0 ]] && break

        IFS='|' read -r name fpath size time_str <<< "$entry"

        process_file "$name" "$fpath" "$size" &
        ACTIVE_DOWNLOAD_PIDS+=($!)
        batch_count=$(( batch_count + 1 ))

        # When batch is full, wait for all to finish before starting next batch
        if [[ $batch_count -ge $MAX_PARALLEL_DOWNLOADS ]]; then
            for pid in "${ACTIVE_DOWNLOAD_PIDS[@]}"; do
                wait "$pid" 2>/dev/null || true
            done
            ACTIVE_DOWNLOAD_PIDS=()
            batch_count=0
        fi
    done

    # Wait for any remaining downloads in the final batch
    for pid in "${ACTIVE_DOWNLOAD_PIDS[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
    ACTIVE_DOWNLOAD_PIDS=()

    # Step 8: Stop heartbeat keeper
    stop_heartbeat_keeper

    log INFO "Sync cycle complete"
    return 0
}

# ---------------------------------------------------------------------------
# Main daemon loop
# ---------------------------------------------------------------------------
main() {
    log INFO "========================================="
    log INFO "AzDome Sync Daemon starting"
    log INFO "  Dashcam IP:   $DASHCAM_IP"
    log INFO "  WiFi IFACE:   $WIFI_IFACE"
    log INFO "  WiFi SSID:    $WIFI_SSID"
    log INFO "  Download dir: $DOWNLOAD_DIR"
    log INFO "  Manifest:     $MANIFEST_FILE"
    log INFO "  Interval:     ${SYNC_INTERVAL}s"
    log INFO "  Parallel DLs: $MAX_PARALLEL_DOWNLOADS"
    log INFO "  Delete after: $DELETE_AFTER_UPLOAD"
    log INFO "========================================="

    while [[ $SHUTDOWN_REQUESTED -eq 0 ]]; do
        # Run sync cycle; errors are caught so the daemon stays alive
        sync_cycle || true

        # Sleep in small increments so we can respond to signals quickly
        local remaining=$SYNC_INTERVAL
        while [[ $remaining -gt 0 && $SHUTDOWN_REQUESTED -eq 0 ]]; do
            local chunk=5
            [[ $remaining -lt $chunk ]] && chunk=$remaining
            sleep "$chunk"
            remaining=$(( remaining - chunk ))
        done
    done
}

main "$@"
