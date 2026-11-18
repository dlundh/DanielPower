#!/bin/bash
# Removes the DanielPower helper. Stopping it restores stock charging, adapter, LED and sleep.
set -uo pipefail

LABEL="com.daniel.DanielPower.helper"
if [ "$(id -u)" -ne 0 ]; then echo "must run as root" >&2; exit 1; fi

launchctl bootout "system/$LABEL" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL"
# Belt and braces in case the helper wasn't running.
pmset -a disablesleep 0 2>/dev/null || true
echo "Removed $LABEL"
