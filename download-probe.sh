#!/bin/bash
# ============================================================================
# AzDome M17 Pro - Download URL Format Probe
# ============================================================================
# Tests multiple HTTP URL formats to determine how to download files from
# the dashcam. Fetches the file list first, then tries each format.
# ============================================================================

DASHCAM_IP="192.168.1.254"
BASE_URL="http://${DASHCAM_IP}"
RESULTS_DIR="probe-results"
RESULTS_FILE="${RESULTS_DIR}/download-test.txt"
TIMEOUT=10

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

mkdir -p "$RESULTS_DIR"

# ============================================================================
# Logging helpers
# ============================================================================
log() {
    echo -e "$1"
    echo -e "$1" | sed 's/\x1b\[[0-9;]*m//g' >> "$RESULTS_FILE"
}

separator() {
    log "------------------------------------------------------------------------"
}

# Start fresh results file
echo "" > "$RESULTS_FILE"
log "${BOLD}========================================================================"
log "  AzDome M17 Pro - Download URL Format Probe"
log "  $(date '+%Y-%m-%d %H:%M:%S')"
log "========================================================================${NC}"
log ""

# ============================================================================
# Step 1: Fetch file list and extract first file info
# ============================================================================
log "${CYAN}[Step 1] Fetching file list from dashcam (cmd=3015)...${NC}"
log ""

FILELIST_URL="${BASE_URL}/?custom=1&cmd=3015"
FILELIST_RAW=$(curl -s --connect-timeout "$TIMEOUT" --max-time 30 "$FILELIST_URL" 2>&1)
CURL_EXIT=$?

if [ $CURL_EXIT -ne 0 ]; then
    log "${RED}ERROR: Could not connect to dashcam at ${DASHCAM_IP}${NC}"
    log "  curl exit code: ${CURL_EXIT}"
    log "  Make sure you are connected to the dashcam WiFi."
    exit 1
fi

log "  File list response received (${#FILELIST_RAW} bytes)"

# Extract first file's FPATH and NAME
# The XML format has <FPATH> and <NAME> and <SIZE> tags
FIRST_FPATH=$(echo "$FILELIST_RAW" | grep -o '<FPATH>[^<]*</FPATH>' | head -1 | sed 's/<[^>]*>//g')
FIRST_NAME=$(echo "$FILELIST_RAW" | grep -o '<NAME>[^<]*</NAME>' | head -1 | sed 's/<[^>]*>//g')
FIRST_SIZE=$(echo "$FILELIST_RAW" | grep -o '<SIZE>[^<]*</SIZE>' | head -1 | sed 's/<[^>]*>//g')

if [ -z "$FIRST_FPATH" ] || [ -z "$FIRST_NAME" ]; then
    log "${RED}ERROR: Could not extract file info from file list response.${NC}"
    log ""
    log "Raw response (first 2000 chars):"
    log "$(echo "$FILELIST_RAW" | head -c 2000)"
    exit 1
fi

log ""
log "  ${BOLD}First file found:${NC}"
log "    FPATH: ${FIRST_FPATH}"
log "    NAME:  ${FIRST_NAME}"
log "    SIZE:  ${FIRST_SIZE}"
log ""

# Derive path variants from FPATH
# FPATH example: A:/mnt/tfcard/AZDOME/Normal/F/2026_0220_221822_2160F.mp4
PATH_STRIP_DRIVE=$(echo "$FIRST_FPATH" | sed 's|^[A-Z]:||')           # /mnt/tfcard/AZDOME/Normal/F/file.mp4
PATH_STRIP_MNT=$(echo "$FIRST_FPATH" | sed 's|^[A-Z]:/mnt/tfcard/||') # AZDOME/Normal/F/file.mp4
PATH_RELATIVE=$(echo "$FIRST_FPATH" | sed 's|^.*/Normal/|Normal/|')    # Normal/F/file.mp4

# Backslash variant
FPATH_BACKSLASH=$(echo "$FIRST_FPATH" | sed 's|/|\\|g')               # A:\mnt\tfcard\AZDOME\Normal\F\file.mp4

log "  ${BOLD}Derived paths:${NC}"
log "    Strip drive:    ${PATH_STRIP_DRIVE}"
log "    Strip mnt:      ${PATH_STRIP_MNT}"
log "    Relative:       ${PATH_RELATIVE}"
log "    Backslash:      ${FPATH_BACKSLASH}"
log ""

# ============================================================================
# Step 2: Define URL formats to test
# ============================================================================
declare -a FORMAT_NAMES
declare -a FORMAT_URLS

FORMAT_NAMES+=("Format 1: Strip A: prefix")
FORMAT_URLS+=("${BASE_URL}${PATH_STRIP_DRIVE}")

FORMAT_NAMES+=("Format 2: Strip A:/mnt/tfcard")
FORMAT_URLS+=("${BASE_URL}/${PATH_STRIP_MNT}")

FORMAT_NAMES+=("Format 3: Relative path (Normal/...)")
FORMAT_URLS+=("${BASE_URL}/${PATH_RELATIVE}")

FORMAT_NAMES+=("Format 4: Just filename")
FORMAT_URLS+=("${BASE_URL}/${FIRST_NAME}")

FORMAT_NAMES+=("Format 5: Novatek cmd=4001")
FORMAT_URLS+=("${BASE_URL}/?custom=1&cmd=4001&str=${FIRST_FPATH}")

FORMAT_NAMES+=("Format 6: Novatek cmd=4002")
FORMAT_URLS+=("${BASE_URL}/?custom=1&cmd=4002&str=${FIRST_FPATH}")

FORMAT_NAMES+=("Format 7: DCIM path")
FORMAT_URLS+=("${BASE_URL}/DCIM/${FIRST_NAME}")

FORMAT_NAMES+=("Format 8: /tmp/SD0 path")
FORMAT_URLS+=("${BASE_URL}/tmp/SD0/${PATH_STRIP_MNT}")

FORMAT_NAMES+=("Format 9: Backslash FPATH (cmd=4001)")
FORMAT_URLS+=("${BASE_URL}/?custom=1&cmd=4001&str=${FPATH_BACKSLASH}")

FORMAT_NAMES+=("Format 10: Backslash FPATH (cmd=4002)")
FORMAT_URLS+=("${BASE_URL}/?custom=1&cmd=4002&str=${FPATH_BACKSLASH}")

# ============================================================================
# Step 3: Test each format
# ============================================================================
log "${CYAN}[Step 2] Testing ${#FORMAT_URLS[@]} URL formats...${NC}"
log ""

declare -a RESULTS_STATUS
declare -a RESULTS_SUMMARY

for i in "${!FORMAT_URLS[@]}"; do
    IDX=$((i + 1))
    NAME="${FORMAT_NAMES[$i]}"
    URL="${FORMAT_URLS[$i]}"

    separator
    log "${BOLD}${NAME}${NC}"
    log "  URL: ${URL}"
    log ""

    # -- HEAD request --
    HEAD_RESPONSE=$(curl -s -o /dev/null -w "%{http_code}|%{content_type}|%{size_download}" \
        --head --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT" "$URL" 2>&1)
    CURL_EXIT=$?

    if [ $CURL_EXIT -ne 0 ]; then
        log "  ${RED}HEAD: Connection failed (curl exit: ${CURL_EXIT})${NC}"
        RESULTS_STATUS+=("FAIL")
        RESULTS_SUMMARY+=("${NAME}: FAIL - connection error")
        log ""
        continue
    fi

    HTTP_STATUS=$(echo "$HEAD_RESPONSE" | cut -d'|' -f1)
    CONTENT_TYPE=$(echo "$HEAD_RESPONSE" | cut -d'|' -f2)

    log "  HEAD response:"
    log "    HTTP Status:   ${HTTP_STATUS}"
    log "    Content-Type:  ${CONTENT_TYPE}"

    # Also grab full headers for Content-Length
    FULL_HEADERS=$(curl -s -I --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT" "$URL" 2>/dev/null)
    CONTENT_LENGTH=$(echo "$FULL_HEADERS" | grep -i '^Content-Length:' | awk '{print $2}' | tr -d '\r\n')
    log "    Content-Length: ${CONTENT_LENGTH:-N/A}"

    if [ "$HTTP_STATUS" != "200" ]; then
        log "  ${RED}Status ${HTTP_STATUS} - skipping download test${NC}"
        RESULTS_STATUS+=("FAIL")
        RESULTS_SUMMARY+=("${NAME}: FAIL - HTTP ${HTTP_STATUS}")
        log ""
        continue
    fi

    # -- Size match check --
    SIZE_MATCH="N/A"
    if [ -n "$CONTENT_LENGTH" ] && [ -n "$FIRST_SIZE" ]; then
        if [ "$CONTENT_LENGTH" = "$FIRST_SIZE" ]; then
            SIZE_MATCH="YES"
            log "    Size match:    ${GREEN}YES (${CONTENT_LENGTH} == ${FIRST_SIZE})${NC}"
        else
            SIZE_MATCH="NO"
            log "    Size match:    ${YELLOW}NO (${CONTENT_LENGTH} != ${FIRST_SIZE})${NC}"
        fi
    fi

    # -- Range GET for first 1MB to check MP4 magic bytes --
    log ""
    log "  Downloading first 1MB for MP4 magic byte check..."

    SAMPLE_FILE=$(mktemp /tmp/azdome_probe_XXXXXX.bin)
    curl -s --connect-timeout "$TIMEOUT" --max-time 30 \
        -H "Range: bytes=0-1048575" \
        -o "$SAMPLE_FILE" "$URL" 2>/dev/null
    CURL_EXIT=$?

    SAMPLE_SIZE=$(wc -c < "$SAMPLE_FILE" | tr -d ' ')
    log "    Downloaded:    ${SAMPLE_SIZE} bytes"

    # Check for MP4 magic bytes: "ftyp" appears at offset 4
    MP4_MAGIC="NO"
    if [ "$SAMPLE_SIZE" -gt 8 ] 2>/dev/null; then
        MAGIC_BYTES=$(xxd -l 8 -p "$SAMPLE_FILE" 2>/dev/null)
        FTYP_CHECK=$(xxd -s 4 -l 4 -p "$SAMPLE_FILE" 2>/dev/null)

        log "    First 8 bytes: ${MAGIC_BYTES}"
        log "    Bytes 4-7:     ${FTYP_CHECK}"

        if [ "$FTYP_CHECK" = "66747970" ]; then
            MP4_MAGIC="YES"
            log "    MP4 ftyp:      ${GREEN}YES - valid MP4 file${NC}"
        else
            # Also check if ftyp appears at offset 0 (some files)
            FTYP_AT_ZERO=$(xxd -s 0 -l 4 -p "$SAMPLE_FILE" 2>/dev/null)
            if [ "$FTYP_AT_ZERO" = "66747970" ]; then
                MP4_MAGIC="YES"
                log "    MP4 ftyp:      ${GREEN}YES (at offset 0)${NC}"
            else
                log "    MP4 ftyp:      ${RED}NO - not a valid MP4${NC}"
            fi
        fi
    else
        log "    MP4 ftyp:      ${RED}NO - insufficient data${NC}"
    fi

    rm -f "$SAMPLE_FILE"

    # -- Determine overall result --
    if [ "$MP4_MAGIC" = "YES" ]; then
        RESULTS_STATUS+=("OK")
        RESULTS_SUMMARY+=("${NAME}: ${GREEN}OK${NC} - HTTP 200, MP4 valid, Size match: ${SIZE_MATCH}")
        log ""
        log "  ${GREEN}>>> RESULT: WORKS <<<${NC}"
    else
        RESULTS_STATUS+=("PARTIAL")
        RESULTS_SUMMARY+=("${NAME}: ${YELLOW}PARTIAL${NC} - HTTP 200 but no MP4 magic bytes, Size match: ${SIZE_MATCH}")
        log ""
        log "  ${YELLOW}>>> RESULT: PARTIAL (200 but not MP4 data) <<<${NC}"
    fi

    log ""
done

# ============================================================================
# Step 4: Summary
# ============================================================================
log ""
separator
log ""
log "${BOLD}========================================================================"
log "  SUMMARY"
log "========================================================================${NC}"
log ""

WORKING_COUNT=0
for i in "${!RESULTS_SUMMARY[@]}"; do
    STATUS="${RESULTS_STATUS[$i]}"
    case "$STATUS" in
        OK)
            log "  ${GREEN}[OK]${NC}      ${RESULTS_SUMMARY[$i]}"
            WORKING_COUNT=$((WORKING_COUNT + 1))
            ;;
        PARTIAL)
            log "  ${YELLOW}[PARTIAL]${NC} ${RESULTS_SUMMARY[$i]}"
            ;;
        FAIL)
            log "  ${RED}[FAIL]${NC}    ${RESULTS_SUMMARY[$i]}"
            ;;
    esac
done

log ""
separator
log ""

if [ "$WORKING_COUNT" -gt 0 ]; then
    log "${GREEN}${BOLD}  ${WORKING_COUNT} format(s) confirmed working for MP4 download.${NC}"
else
    log "${RED}${BOLD}  No formats confirmed working. Check dashcam connection and try again.${NC}"
    log ""
    log "  Possible issues:"
    log "    - Dashcam may require a session/auth step first"
    log "    - File list path format may differ from download path"
    log "    - Dashcam may only serve files over a different protocol"
fi

log ""
log "  Results saved to: ${RESULTS_FILE}"
log ""
