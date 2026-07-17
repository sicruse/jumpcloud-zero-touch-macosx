#!/usr/bin/env bash
#
# JumpCloud macOS Touch ID Sudo Enabler
# Runs as ROOT (JumpCloud Command "Run As: root") — enables Touch ID
# authentication for sudo.
# Re-entrant: checks before performing any action.

set -euo pipefail

# JumpCloud runs commands from a restricted working directory; start
# somewhere unrestricted to avoid sandbox getcwd errors.
cd /Users/Shared

# ========== Logging Setup ==========
# All stdout & stderr are duplicated to a log file on disk AND to the
# console (so the JumpCloud command Results/log output still captures
# everything).
LOG_DIR="/var/log/jumpcloud"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/touchid-sudo.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as JumpCloud sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Touch ID sudo script started ==="
log "Script PID: $$"
log "Running as user: $(whoami) (UID $(id -u))"
log "macOS version: $(/usr/bin/sw_vers -productVersion) build $(/usr/bin/sw_vers -buildVersion)"
log "Architecture: $(uname -m)"
log "Date (local): $(date)"

# ========== Enable Touch ID for Sudo ==========
if [[ -f /etc/pam.d/sudo_local.template ]]; then
    # Check if sudo_local already exists and has Touch ID enabled
    if [[ -f /etc/pam.d/sudo_local ]] && grep -q "^auth.*pam_tid.so" /etc/pam.d/sudo_local; then
        log "Touch ID sudo is already enabled. Skipping."
    else
        # Copy template and enable Touch ID
        log "Copying sudo_local template and enabling Touch ID..."
        cp /etc/pam.d/sudo_local.template /etc/pam.d/sudo_local
        sed -i '' 's/^#auth/auth/' /etc/pam.d/sudo_local
        log "Touch ID sudo has been enabled."
    fi
else
    log "WARNING: /etc/pam.d/sudo_local.template not found. Cannot enable Touch ID sudo."
    exit 1
fi

log "Touch ID sudo script completed successfully."
exit 0
