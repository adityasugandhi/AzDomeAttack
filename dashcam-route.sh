#!/usr/bin/env bash
# dashcam-route.sh — Network routing for AzDome dashcam WiFi
#
# Ensures the dashcam WiFi interface is used ONLY to reach the dashcam subnet
# (192.168.1.0/24) and never becomes the default gateway, so internet traffic
# continues to flow through the primary ethernet connection.
#
# Usage:
#   dashcam-route.sh <wifi-interface>
#
# Can also be called as a dhclient exit hook (reason=BOUND|RENEW).

set -euo pipefail

IFACE="${1:-}"

if [[ -z "$IFACE" ]]; then
    echo "Usage: $0 <wifi-interface>" >&2
    exit 1
fi

DASHCAM_SUBNET="192.168.1.0/24"

echo "[dashcam-route] Configuring routes for interface: $IFACE"

# Remove any default route that was added via the dashcam WiFi interface.
# This prevents the dashcam network from hijacking internet traffic.
if ip route show default dev "$IFACE" 2>/dev/null | grep -q .; then
    echo "[dashcam-route] Removing default route via $IFACE"
    ip route del default dev "$IFACE" 2>/dev/null || true
fi

# Add a specific route so that only dashcam-subnet traffic goes through the
# WiFi interface. The "replace" verb is idempotent — safe to call repeatedly.
echo "[dashcam-route] Adding route ${DASHCAM_SUBNET} via $IFACE"
ip route replace "$DASHCAM_SUBNET" dev "$IFACE"

echo "[dashcam-route] Routing configured. Internet stays on primary interface."
