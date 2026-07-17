#!/usr/bin/env bash
#
# JumpCloud macOS Log Rotation Setup
# Runs as ROOT (JumpCloud Command "Run As: root") — deploys a newsyslog
# config for /var/log/jumpcloud/*.log.
# Re-entrant: overwrites the config each run to ensure it stays current.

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
LOG_FILE="${LOG_DIR}/log-rotation.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as JumpCloud sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Log rotation setup script started ==="
log "Script PID: $$"
log "Running as user: $(whoami) (UID $(id -u))"
log "macOS version: $(/usr/bin/sw_vers -productVersion) build $(/usr/bin/sw_vers -buildVersion)"
log "Architecture: $(uname -m)"
log "Date (local): $(date)"

# ========== Deploy newsyslog Config ==========
NEWSYSLOG_CONF="/etc/newsyslog.d/jumpcloud.conf"

log "Writing newsyslog config to $NEWSYSLOG_CONF..."
cat > "$NEWSYSLOG_CONF" <<'EOF'
# JumpCloud script log rotation
# Wildcard covers every .log file in /var/log/jumpcloud/ automatically.
# logfilename                    [owner:group] mode count size(KB) when  flags
/var/log/jumpcloud/*.log                       644  5     1024     *     GN
EOF

chmod 0644 "$NEWSYSLOG_CONF"
log "newsyslog config written and permissions set."

# Validate by doing a dry-run rotation
if newsyslog -nv -f "$NEWSYSLOG_CONF" 2>&1; then
    log "newsyslog dry-run passed."
else
    log "WARNING: newsyslog dry-run reported issues (see output above)."
fi

log "Log rotation setup completed successfully."
exit 0
