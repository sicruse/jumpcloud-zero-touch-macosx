#!/usr/bin/env bash
#
# JumpCloud macOS Dev Tools Installer
# JumpCloud Commands for Mac execute as root/system by default (there is
# no per-command "logged-in user" run-as option like Intune's). This
# script self-elevates: when invoked as root it detects the console user
# and re-execs itself under that user's login shell; the cask install
# itself then runs in real user context (required for ~/Applications
# installs and Homebrew's own guard against running as root).
# Re-entrant: safe to run multiple times.

set -euo pipefail

# JumpCloud runs commands from a restricted working directory that trips
# the shell sandbox ("getcwd: cannot access parent directories") once we
# switch user context below. Start somewhere unrestricted first.
cd /Users/Shared

# ========== Self-Elevation: Re-exec as Console User ==========
if [[ "$(id -u)" -eq 0 ]]; then
    sleep 1 # allow ConsoleUser value to settle if this fired on a login event
    CONSOLE_USER=$(scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ { print $3 }')
    if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" ]]; then
        echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] No user is logged in at the console. Exiting."
        exit 1
    fi
    if [[ "$CONSOLE_USER" == "_mbsetupuser" ]]; then
        echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] Console user is _mbsetupuser — device is still in Setup Assistant/enrollment. Exiting."
        exit 1
    fi
    exec sudo -u "$CONSOLE_USER" /bin/bash -lc "$(printf '%q ' "$0" "$@")"
fi

# ========== Logging Setup ==========
# Running as the logged-in user now, so log to ~/Library/Logs (the
# macOS-standard user log location) instead of /var/log/jumpcloud
# which is only writable by root.
LOG_DIR="$HOME/Library/Logs/jumpcloud"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/dev-tools.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as JumpCloud sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Dev tools install script started ==="
log "Script PID: $$"
log "Running as user: $(whoami) (UID $(id -u))"
log "macOS version: $(/usr/bin/sw_vers -productVersion) build $(/usr/bin/sw_vers -buildVersion)"
log "Architecture: $(uname -m)"
log "Date (local): $(date)"

CURRENT_USER=$(whoami)
if [[ "$CURRENT_USER" == "_mbsetupuser" ]]; then
    log "Console user is _mbsetupuser — device is still in Setup Assistant/enrollment. Exiting."
    exit 1
fi

# ========== Locate Homebrew ==========
# Locate brew explicitly (JumpCloud's command environment PATH can be minimal)
BREW=""
for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [[ -x "$b" ]]; then
    BREW="$b"
    break
  fi
done

if [[ -z "$BREW" ]]; then
  log "Homebrew not found yet. Exiting 1 so JumpCloud can retry or rerun on schedule."
  exit 1
fi

# Path to your Brewfile (could also curl from a hosted repo instead)
BREWFILE="$HOME/.config/homebrew/Brewfile.devtools"
mkdir -p "$(dirname "$BREWFILE")"

cat > "$BREWFILE" <<'EOF'
cask_args appdir: "~/Applications"

cask "1password-cli"
cask "claude-code"
cask "pgadmin4"
cask "dbvisualizer"
cask "slack"
EOF

# cursor, github (GitHub Desktop), and docker-desktop are provisioned
# through the JumpCloud Software Management catalogue instead of
# Homebrew — see README.md "Apps Provisioned via JumpCloud Catalogue".
# Only apps with no catalogue entry stay in this Brewfile. 1password-cli
# is the `op` CLI binary, distinct from the catalogued 1Password desktop
# app, so it stays here. slack moved here from business-apps.sh — the
# Developer workstation profile now installs it directly since dev
# workstations are a superset of Business.

# Suppress the macOS "downloaded from the Internet" Gatekeeper dialog
# by preventing Homebrew from setting the quarantine extended attribute.
export HOMEBREW_CASK_OPTS="--no-quarantine"

log "Running brew bundle install"
"$BREW" bundle install --file "$BREWFILE" --no-upgrade --verbose

log "Dev tools install completed successfully."
exit 0
