#!/bin/zsh
# ===========================================================================
# AzDome M17 Pro — Download All Videos
# ===========================================================================
# Downloads every video from the dashcam into a local folder, organized by
# subfolder (Normal/F, Event/F, etc.). Safe to re-run — skips files that
# already exist with the correct size.
#
# Usage:
#   1. Connect to dashcam WiFi: M17 Pro_6a7841 / 12345678
#   2. ./download-all.sh [output_dir]
#
# Default output: ./dashcam-backup/
# ===========================================================================

set -uo pipefail

DASHCAM_IP="192.168.1.254"
BASE_URL="http://${DASHCAM_IP}"
OUTPUT_DIR="${1:-./dashcam-backup}"
CURL_TIMEOUT=600

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
echo ""
echo "${BOLD}=========================================${NC}"
echo "${BOLD}  AzDome M17 Pro — Download All Videos${NC}"
echo "${BOLD}=========================================${NC}"
echo ""

echo "${CYAN}[1/4] Checking dashcam connection...${NC}"
if ! ping -c 1 -t 3 "$DASHCAM_IP" > /dev/null 2>&1; then
    echo "${RED}  Cannot reach ${DASHCAM_IP}${NC}"
    echo "  Connect to WiFi: M17 Pro_6a7841 / 12345678"
    exit 1
fi
echo "${GREEN}  Dashcam reachable${NC}"

echo "${CYAN}[*] Sending heartbeat...${NC}"
curl -sf --max-time 10 "${BASE_URL}/?custom=1&cmd=3016" > /dev/null 2>&1 || true
sleep 3

# ---------------------------------------------------------------------------
# Fetch file list
# ---------------------------------------------------------------------------
echo ""
echo "${CYAN}[2/4] Fetching file list (cmd=3015)...${NC}"

FILELIST_XML=""
for attempt in 1 2 3; do
    FILELIST_XML=$(curl -sf --max-time 30 "${BASE_URL}/?custom=1&cmd=3015" 2>&1) && break
    echo "${YELLOW}  Attempt ${attempt} failed, retrying...${NC}"
    curl -sf --max-time 5 "${BASE_URL}/?custom=1&cmd=3016" > /dev/null 2>&1 || true
    sleep 3
done

if [[ -z "$FILELIST_XML" ]]; then
    echo "${RED}  Failed to fetch file list after 3 attempts${NC}"
    exit 1
fi

# ---------------------------------------------------------------------------
# Parse XML: flatten each <File> block to one line, extract FPATH and SIZE
# ---------------------------------------------------------------------------
TMPFILE=$(mktemp /tmp/azdome_filelist.XXXXXX)

# Flatten XML: join each <File>...</File> block into a single line
echo "$FILELIST_XML" | tr -d '\r\n' | sed 's|<File>|\n<File>|g' | while IFS= read -r line; do
    fpath=$(echo "$line" | grep -o '<FPATH>[^<]*' | sed 's/<FPATH>//')
    size=$(echo "$line" | grep -o '<SIZE>[^<]*' | sed 's/<SIZE>//')
    [[ -n "$fpath" && -n "$size" ]] && echo "${fpath}|${size}"
done > "$TMPFILE"

TOTAL=$(wc -l < "$TMPFILE" | tr -d ' ')
echo "${GREEN}  Found ${TOTAL} files on dashcam${NC}"

if [[ "$TOTAL" -eq 0 ]]; then
    echo "${YELLOW}  Nothing to download.${NC}"
    rm -f "$TMPFILE"
    exit 0
fi

# Total size
TOTAL_BYTES=0
while IFS='|' read -r fpath size; do
    TOTAL_BYTES=$((TOTAL_BYTES + size))
done < "$TMPFILE"
TOTAL_GB=$(awk "BEGIN { printf \"%.1f\", $TOTAL_BYTES / 1073741824 }")
echo "  Total size: ${BOLD}${TOTAL_GB} GB${NC}"

# ---------------------------------------------------------------------------
# Prepare output directory
# ---------------------------------------------------------------------------
echo ""
echo "${CYAN}[3/4] Preparing output directory...${NC}"
mkdir -p "$OUTPUT_DIR"
echo "  Saving to: ${BOLD}${OUTPUT_DIR}${NC}"

# ---------------------------------------------------------------------------
# Download — sequential to avoid overloading the dashcam
# ---------------------------------------------------------------------------
echo ""
echo "${CYAN}[4/4] Downloading files...${NC}"
echo ""

DOWNLOADED=0
SKIPPED=0
FAILED=0
IDX=0

# Send heartbeat periodically in background
(
    while true; do
        sleep 30
        curl -sf --max-time 5 "${BASE_URL}/?custom=1&cmd=3016" > /dev/null 2>&1 || true
    done
) &
HEARTBEAT_PID=$!
trap "kill $HEARTBEAT_PID 2>/dev/null; wait $HEARTBEAT_PID 2>/dev/null; rm -f '$TMPFILE'; exit" INT TERM

while IFS='|' read -r fpath expected_size; do
    IDX=$((IDX + 1))

    # Extract subfolder: A:/mnt/tfcard/AZDOME/Normal/F/file.mp4 → Normal/F
    subdir=$(echo "$fpath" | sed 's|^A:/mnt/tfcard/AZDOME/||' | sed 's|/[^/]*$||')
    filename=$(basename "$fpath")
    size_mb=$((expected_size / 1048576))

    dest_dir="${OUTPUT_DIR}/${subdir}"
    mkdir -p "$dest_dir"
    dest_file="${dest_dir}/${filename}"

    # Skip if already downloaded with correct size
    if [[ -f "$dest_file" ]]; then
        existing_size=$(stat -f%z "$dest_file" 2>/dev/null || echo "0")
        if [[ "$existing_size" -eq "$expected_size" ]]; then
            echo "  ${DIM}[${IDX}/${TOTAL}] SKIP ${filename} (${size_mb} MB, already complete)${NC}"
            SKIPPED=$((SKIPPED + 1))
            continue
        fi
    fi

    # Build download URL — strip A: prefix (confirmed working format)
    url="${BASE_URL}${fpath#A:}"

    echo "  ${CYAN}[${IDX}/${TOTAL}]${NC} ${filename} (${size_mb} MB)..."

    # Retry loop with resume — dashcam drops connections frequently
    max_retries=10
    retry=0
    success=false

    while [[ $retry -lt $max_retries ]]; do
        # Check how much we already have
        if [[ -f "$dest_file" ]]; then
            partial=$(stat -f%z "$dest_file" 2>/dev/null || echo "0")
            if [[ "$partial" -eq "$expected_size" ]]; then
                success=true
                break
            fi
            pct=$((partial * 100 / expected_size))
            [[ $retry -gt 0 ]] && echo "  ${DIM}  resuming from ${pct}% (attempt $((retry + 1)))...${NC}"
        fi

        # -C - = resume from where it left off
        curl -f --max-time "$CURL_TIMEOUT" \
            -C - \
            --progress-bar \
            -o "$dest_file" \
            "$url" 2>&1 && { success=true; break; }

        retry=$((retry + 1))

        # Quick heartbeat before retry
        curl -sf --max-time 5 "${BASE_URL}/?custom=1&cmd=3016" > /dev/null 2>&1 || true
        sleep 2
    done

    if $success; then
        actual_size=$(stat -f%z "$dest_file" 2>/dev/null || echo "0")
        if [[ "$actual_size" -eq "$expected_size" ]]; then
            echo "  ${GREEN}[${IDX}/${TOTAL}] OK   ${filename}${NC}"
            DOWNLOADED=$((DOWNLOADED + 1))
        else
            echo "  ${YELLOW}[${IDX}/${TOTAL}] SIZE MISMATCH ${filename} (got ${actual_size}, expected ${expected_size})${NC}"
            FAILED=$((FAILED + 1))
        fi
    else
        echo "  ${RED}[${IDX}/${TOTAL}] FAIL ${filename} (gave up after ${max_retries} retries)${NC}"
        FAILED=$((FAILED + 1))
    fi

done < "$TMPFILE"

# Cleanup
kill "$HEARTBEAT_PID" 2>/dev/null
wait "$HEARTBEAT_PID" 2>/dev/null || true
rm -f "$TMPFILE"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "${BOLD}=========================================${NC}"
echo "${BOLD}  Download Complete${NC}"
echo "${BOLD}=========================================${NC}"
echo ""
echo "  ${GREEN}Downloaded:${NC} ${DOWNLOADED}"
echo "  ${DIM}Skipped:${NC}    ${SKIPPED} (already existed)"
[[ $FAILED -gt 0 ]] && echo "  ${RED}Failed:${NC}     ${FAILED}"
echo ""
echo "  Files saved to: ${BOLD}${OUTPUT_DIR}/${NC}"
echo ""
du -sh "$OUTPUT_DIR" 2>/dev/null | awk '{print "  Total on disk: " $1}'
echo ""

if [[ $FAILED -gt 0 ]]; then
    echo "${YELLOW}  Some downloads failed. Re-run the script to retry.${NC}"
    echo ""
fi

echo "  You can now format the dashcam SD card safely."
echo ""
