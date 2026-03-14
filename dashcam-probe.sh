#!/bin/zsh
# AzDome M17 Pro Probe — zsh compatible
# Run after connecting to: M17 Pro_6a7841 / 12345678

OUT="./probe-results"
mkdir -p "$OUT"
BASE="http://192.168.1.254"

echo "========================================="
echo "  AzDome M17 Pro Probe"
echo "========================================="

# Check connectivity
echo "\n[*] Pinging dashcam..."
if ping -c 2 -t 3 192.168.1.254 > /dev/null 2>&1; then
    echo "  ✓ Dashcam reachable"
else
    echo "  ✗ Not reachable. Connect to M17 Pro_6a7841 first"
    exit 1
fi

# Send heartbeat first (might be needed to wake it up)
echo "\n[*] Sending heartbeat (cmd 3016)..."
curl -s -m 5 "$BASE/?custom=1&cmd=3016" > "$OUT/cmd-3016-heartbeat.txt" 2>&1
cat "$OUT/cmd-3016-heartbeat.txt"
echo ""

# Wait a beat
sleep 1

# Root URL
echo "\n[*] Root URL..."
curl -s -m 10 "$BASE/" > "$OUT/root-listing.txt" 2>&1
echo "  $(wc -c < "$OUT/root-listing.txt" | tr -d ' ')b saved"

# Camera status
echo "\n[*] CMD 3014 — Camera status..."
curl -s -m 10 "$BASE/?custom=1&cmd=3014" > "$OUT/cmd-3014-status.txt" 2>&1
cat "$OUT/cmd-3014-status.txt"
echo ""

# File list
echo "\n[*] CMD 3015 — File list..."
curl -s -m 15 "$BASE/?custom=1&cmd=3015" > "$OUT/cmd-3015-files.txt" 2>&1
echo "  $(wc -c < "$OUT/cmd-3015-files.txt" | tr -d ' ')b saved"

# Storage
echo "\n[*] CMD 3017 — Storage info..."
curl -s -m 10 "$BASE/?custom=1&cmd=3017" > "$OUT/cmd-3017-storage.txt" 2>&1
cat "$OUT/cmd-3017-storage.txt"
echo ""

# Battery
echo "\n[*] CMD 3019 — Battery..."
curl -s -m 10 "$BASE/?custom=1&cmd=3019" > "$OUT/cmd-3019-battery.txt" 2>&1
cat "$OUT/cmd-3019-battery.txt"
echo ""

# SD card
echo "\n[*] CMD 3024 — SD card status..."
curl -s -m 10 "$BASE/?custom=1&cmd=3024" > "$OUT/cmd-3024-sdcard.txt" 2>&1
cat "$OUT/cmd-3024-sdcard.txt"
echo ""

# Try browsing directories directly
echo "\n[*] Trying directory paths..."
for DIR in "/DCIM" "/DCIM/" "/DCIM/MOVIE" "/DCIM/MOVIE/" "/SD" "/sd" "/tmp/SD0" "/tmp/SD0/DCIM"; do
    CODE=$(curl -s -o "$OUT/dir-$(echo $DIR | tr '/' '_').txt" -w "%{http_code}" -m 5 "$BASE$DIR" 2>/dev/null)
    SIZE=$(wc -c < "$OUT/dir-$(echo $DIR | tr '/' '_').txt" 2>/dev/null | tr -d ' ')
    [ "$CODE" != "000" ] && echo "  $DIR → HTTP $CODE (${SIZE}b)"
done

# Try some alternate command formats
echo "\n[*] Trying alternate API formats..."
curl -s -m 5 "$BASE/?custom=1&cmd=3015&par=0" > "$OUT/cmd-3015-par0.txt" 2>&1
echo "  cmd=3015&par=0: $(wc -c < "$OUT/cmd-3015-par0.txt" | tr -d ' ')b"

curl -s -m 5 "$BASE/?custom=1&cmd=3015&par=1" > "$OUT/cmd-3015-par1.txt" 2>&1
echo "  cmd=3015&par=1: $(wc -c < "$OUT/cmd-3015-par1.txt" | tr -d ' ')b"

curl -s -m 5 "$BASE/cgi-bin/Config.cgi?action=get&property=Camera" > "$OUT/cgi-config.txt" 2>&1
echo "  CGI config: $(wc -c < "$OUT/cgi-config.txt" | tr -d ' ')b"

# Download speed test — grab first 1MB of a file if we find one
echo "\n[*] Quick speed test..."
FIRST_FILE=$(grep -oE '<FPATH>[^<]+' "$OUT/cmd-3015-files.txt" 2>/dev/null | head -1 | sed 's/<FPATH>//')
if [ -z "$FIRST_FILE" ]; then
    FIRST_FILE=$(grep -oE '<NAME>[^<]+' "$OUT/cmd-3015-files.txt" 2>/dev/null | head -1 | sed 's/<NAME>//')
fi
if [ -z "$FIRST_FILE" ]; then
    # Try extracting href from HTML
    FIRST_FILE=$(grep -oE 'href="[^"]+\.(MP4|mp4|AVI|avi)"' "$OUT/cmd-3015-files.txt" "$OUT/root-listing.txt" 2>/dev/null | head -1 | sed 's/href="//' | sed 's/"//')
fi

if [ -n "$FIRST_FILE" ]; then
    CLEAN=$(echo "$FIRST_FILE" | sed 's/^[A-Z]:\\/\//' | sed 's/\\/\//g')
    [[ "$CLEAN" != /* ]] && CLEAN="/$CLEAN"
    echo "  File: $CLEAN"

    # Headers first
    curl -s -m 10 -I "$BASE$CLEAN" > "$OUT/download-headers.txt" 2>&1
    echo "  Headers:"
    grep -iE "content-length|content-type|HTTP" "$OUT/download-headers.txt" 2>/dev/null | sed 's/^/    /'

    # Download 1MB with timing
    echo "  Downloading first 1MB..."
    curl -s -m 15 -r 0-1048575 -o "$OUT/speed-test-1mb.bin" -w "  Speed: %{speed_download} bytes/sec\n  Time: %{time_total}s\n" "$BASE$CLEAN" 2>&1
else
    echo "  ✗ No video files found to test"
fi

echo "\n========================================="
echo "  Done! Results in $OUT/"
echo "========================================="
ls -lh "$OUT/"
echo "\nReconnect to home WiFi and come back."
