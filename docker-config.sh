#!/usr/bin/env bash
#
# JumpCloud macOS Docker Desktop Configuration
# Runs as ROOT (JumpCloud Command "Run As: root") — pre-creates
# directories Docker needs for symlinks and installs Docker's privileged
# networking helper so users are never prompted for a password on first
# launch.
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
LOG_FILE="${LOG_DIR}/docker-config.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as JumpCloud sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Docker config script started ==="
log "Script PID: $$"
log "Running as user: $(whoami) (UID $(id -u))"
log "macOS version: $(/usr/bin/sw_vers -productVersion) build $(/usr/bin/sw_vers -buildVersion)"
log "Architecture: $(uname -m)"
log "Date (local): $(date)"

# ========== Identify the Console User ==========
# JumpCloud commands run as root/system, so we need to discover who is
# logged in at the console. This is JumpCloud's documented pattern
# (see: Run macOS Commands As Current Logged In User).
sleep 1 # allow ConsoleUser value to settle if this fired on a login event
CURRENT_USER=$(scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ { print $3 }')
if [[ -z "$CURRENT_USER" || "$CURRENT_USER" == "root" ]]; then
    log "No user is logged in at the console. Exiting."
    exit 1
fi
if [[ "$CURRENT_USER" == "_mbsetupuser" ]]; then
    log "Console user is _mbsetupuser — device is still in Setup Assistant/enrollment. Exiting."
    exit 1
fi

CURRENT_USER_HOME=$(dscl . -read /Users/"$CURRENT_USER" NFSHomeDirectory | awk '{print $2}')
log "Detected console user: $CURRENT_USER (home: $CURRENT_USER_HOME)"

# ========== Pre-create Directories Needed by Docker Desktop ==========
# Docker Desktop links binaries into /usr/local/bin and
# /usr/local/cli-plugins. On Apple Silicon Macs these directories are
# NOT managed by Homebrew, so the cask installer falls back to `sudo ln`
# which fails in a non-interactive JumpCloud command session.
# Create them here (as root) and hand ownership to the user so cask
# installs can link without privilege escalation.
for dir in /usr/local/bin /usr/local/cli-plugins; do
    if [[ ! -d "$dir" ]]; then
        log "Creating $dir ..."
        mkdir -p "$dir"
    fi
    # Ensure the user can write to it (idempotent)
    chown "$CURRENT_USER" "$dir"
    log "$dir is ready (owned by $CURRENT_USER)."
done

# ========== Locate Docker Desktop ==========
# dev-tools.sh installs casks to ~/Applications, but Docker may also
# live in /Applications (manual install, MDM profile, etc.).
DOCKER_APP=""
for candidate in "${CURRENT_USER_HOME}/Applications/Docker.app" "/Applications/Docker.app"; do
    if [[ -d "$candidate" ]]; then
        DOCKER_APP="$candidate"
        break
    fi
done

if [[ -z "$DOCKER_APP" ]]; then
    log "Docker Desktop is not installed yet. Skipping privileged helper setup."
    log "(Re-run this command after Docker Desktop is installed.)"
    log "Docker config script completed successfully."
    exit 0
fi

log "Found Docker Desktop at $DOCKER_APP"

# ========== Install Docker Privileged Networking Helper ==========
# Docker Desktop uses a privileged helper (com.docker.vmnetd) for VM
# networking. Without it pre-installed, Docker shows an osascript
# password prompt on first launch. Installing it here as root avoids
# that prompt entirely.

VMNETD_SRC="${DOCKER_APP}/Contents/Library/LaunchServices/com.docker.vmnetd"
VMNETD_DST="/Library/PrivilegedHelperTools/com.docker.vmnetd"
PLIST_DST="/Library/LaunchDaemons/com.docker.vmnetd.plist"

if [[ ! -f "$VMNETD_SRC" ]]; then
    log "WARNING: Expected vmnetd binary not found at $VMNETD_SRC."
    log "Docker Desktop version may have changed its internal layout. Skipping helper install."
    log "Docker config script completed (with warnings)."
    exit 0
fi

# Check if the installed helper already matches the current Docker version
if [[ -f "$VMNETD_DST" ]] && cmp -s "$VMNETD_SRC" "$VMNETD_DST"; then
    log "Privileged helper is already installed and up to date. Skipping."
    log "Docker config script completed successfully."
    exit 0
fi

log "Installing Docker privileged networking helper..."

# Copy the binary
mkdir -p /Library/PrivilegedHelperTools
cp -f "$VMNETD_SRC" "$VMNETD_DST"
chown root:wheel "$VMNETD_DST"
chmod 544 "$VMNETD_DST"
log "Helper binary installed at $VMNETD_DST."

# Write the launchd plist
log "Writing launchd plist to $PLIST_DST..."
cat > "$PLIST_DST" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.docker.vmnetd</string>
    <key>Program</key>
    <string>/Library/PrivilegedHelperTools/com.docker.vmnetd</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Library/PrivilegedHelperTools/com.docker.vmnetd</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>Sockets</key>
    <dict>
        <key>Listener</key>
        <dict>
            <key>SockPathMode</key>
            <integer>438</integer>
            <key>SockPathName</key>
            <string>/var/run/com.docker.vmnetd.sock</string>
        </dict>
    </dict>
</dict>
</plist>
PLIST
chown root:wheel "$PLIST_DST"
chmod 644 "$PLIST_DST"
log "Launchd plist written."

# Load (or reload) the daemon
DOMAIN="system/com.docker.vmnetd"
if launchctl print "$DOMAIN" &>/dev/null; then
    log "Unloading existing daemon before reload..."
    launchctl bootout "$DOMAIN" 2>/dev/null || true
fi

log "Loading daemon..."
launchctl bootstrap system "$PLIST_DST"
log "Docker privileged networking helper loaded successfully."

log "Docker config script completed successfully."
exit 0
