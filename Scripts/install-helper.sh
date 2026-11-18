#!/bin/bash
# Installs the DanielPower root helper as a LaunchDaemon.
# Run as root (the app calls this through an administrator prompt):
#   sudo ./install-helper.sh /path/to/DanielPower.app/Contents/Library/LaunchServices/com.daniel.DanielPower.helper
set -euo pipefail

LABEL="com.daniel.DanielPower.helper"
SRC="${1:-}"
DEST="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [ "$(id -u)" -ne 0 ]; then echo "must run as root" >&2; exit 1; fi
if [ -z "$SRC" ] || [ ! -f "$SRC" ]; then echo "helper binary not found: $SRC" >&2; exit 1; fi

# Stop any running copy first. Bootout sends SIGTERM, which makes the old helper restore stock charging.
launchctl bootout "system/$LABEL" 2>/dev/null || true

mkdir -p /Library/PrivilegedHelperTools
cp -f "$SRC" "$DEST"
chown root:wheel "$DEST"
chmod 755 "$DEST"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>AssociatedBundleIdentifiers</key>
    <array>
        <string>com.daniel.DanielPower</string>
    </array>
    <key>Program</key>
    <string>$DEST</string>
    <key>MachServices</key>
    <dict>
        <key>$LABEL</key>
        <true/>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
EOF
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

launchctl bootstrap system "$PLIST"
echo "Installed $LABEL"
