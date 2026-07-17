#!/usr/bin/env bash
#
# JumpCloud macOS Homebrew Installer
# Runs as ROOT (JumpCloud Command "Run As: root") — installs Homebrew for
# the currently logged-in console user.
# Re-entrant: checks before performing any action.

set -euo pipefail

# JumpCloud runs commands from a restricted working directory. Switching
# user context with `sudo -u ... <<EOF` later in this script fails with
# "shell-init: error retrieving current directory" unless we start
# somewhere the sandbox permits.
cd /Users/Shared

# ========== Logging Setup ==========
# All stdout & stderr are duplicated to a log file on disk AND to the
# console (so the JumpCloud command Results/log output still captures
# everything).
LOG_DIR="/var/log/jumpcloud"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/homebrew.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as JumpCloud sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Homebrew install script started ==="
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
CURRENT_USER_UID=$(id -u "$CURRENT_USER")
log "Detected console user: $CURRENT_USER (UID $CURRENT_USER_UID, home: $CURRENT_USER_HOME)"

# ========== Xcode Command Line Tools ==========
# NOTE: xcode-select --install opens a GUI dialog. For silent/automated
# deployment, use softwareupdate instead.
if ! xcode-select -p &>/dev/null; then
    log "Installing Xcode Command Line Tools silently..."
    touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
    CLT_PACKAGE=$(softwareupdate -l 2>/dev/null \
        | grep -o "Label: Command Line Tools.*" \
        | head -1 \
        | sed 's/^Label: //')
    if [[ -n "$CLT_PACKAGE" ]]; then
        softwareupdate -i "$CLT_PACKAGE" --verbose
    else
        log "WARNING: Could not find CLT package in softwareupdate catalog."
    fi
    rm -f /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
else
    log "Xcode Command Line Tools already installed."
fi

# ========== Check if Homebrew Already Installed ==========
ARCH="$(uname -m)"
if [[ "$ARCH" == "arm64" ]]; then
    BREW_PATH="/opt/homebrew/bin/brew"
else
    BREW_PATH="/usr/local/bin/brew"
fi

if [[ -x "$BREW_PATH" ]]; then
    log "Homebrew already installed at $BREW_PATH. Skipping install."
else
    # ========== Temporarily Grant Admin (if needed) ==========
    ADMIN_GRANTED=false
    if /usr/sbin/dseditgroup -o checkmember -m "$CURRENT_USER" admin &>/dev/null; then
        log "$CURRENT_USER is already an admin — no elevation needed."
    else
        log "$CURRENT_USER is NOT an admin. Granting temporary admin..."
        /usr/sbin/dseditgroup -o edit -a "$CURRENT_USER" -t user admin
        ADMIN_GRANTED=true
        # Verify it took effect
        if /usr/sbin/dseditgroup -o checkmember -m "$CURRENT_USER" admin &>/dev/null; then
            log "Confirmed: $CURRENT_USER is now in the admin group."
        else
            log "ERROR: Failed to add $CURRENT_USER to admin group!"
            exit 1
        fi
    fi

    # ========== Grant Temporary Passwordless Sudo ==========
    # The Homebrew installer calls `sudo -v` internally. When this script
    # runs via the JumpCloud agent as root and switches to the user with
    # `sudo -u`, there is no TTY / credential cache for sudo to
    # authenticate against, so sudo fails even though the user is an admin.
    # A temporary sudoers drop-in gives the user NOPASSWD access for the
    # duration of the install. It is removed immediately afterward.
    SUDOERS_TMP="/etc/sudoers.d/jumpcloud-homebrew-tmp"
    log "Granting temporary passwordless sudo via $SUDOERS_TMP..."
    echo "$CURRENT_USER ALL=(ALL) NOPASSWD:ALL" > "$SUDOERS_TMP"
    chmod 0440 "$SUDOERS_TMP"
    # Validate the file is syntactically correct
    if ! visudo -cf "$SUDOERS_TMP" &>/dev/null; then
        log "ERROR: Generated sudoers file is invalid! Removing and exiting."
        rm -f "$SUDOERS_TMP"
        exit 1
    fi
    log "Temporary sudoers file validated OK."

    # ========== Install Homebrew as the User ==========
    log "Installing Homebrew as $CURRENT_USER (this may take several minutes)..."
    log "--- Homebrew installer output begin ---"
    BREW_EXIT=0
    if sudo -u "$CURRENT_USER" /bin/bash -c \
        'NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'; then
        log "--- Homebrew installer output end (success) ---"
    else
        BREW_EXIT=$?
        log "--- Homebrew installer output end (FAILED with exit code $BREW_EXIT) ---"
    fi

    # ========== Cleanup: Always Remove Temp Sudoers & Revoke Admin ==========
    log "Removing temporary sudoers file $SUDOERS_TMP..."
    rm -f "$SUDOERS_TMP"
    log "Temporary passwordless sudo removed."

    if [[ "$ADMIN_GRANTED" == true ]]; then
        log "Revoking temporary admin from $CURRENT_USER..."
        /usr/sbin/dseditgroup -o edit -d "$CURRENT_USER" -t user admin
        log "Confirmed: temporary admin revoked."
    fi

    # Now exit if the install had failed
    if [[ "$BREW_EXIT" -ne 0 ]]; then
        exit "$BREW_EXIT"
    fi
fi

# ========== Ensure ~/.zshrc Has Homebrew Environment ==========
ZSHRC_FILE="${CURRENT_USER_HOME}/.zshrc"
SKIP_ZSHRC_MARKER="${CURRENT_USER_HOME}/.config/jumpcloud/skip-zshrc"

# Check 1: Explicit opt-out via marker file
if [[ -f "$SKIP_ZSHRC_MARKER" ]]; then
    log "Marker file $SKIP_ZSHRC_MARKER found — skipping .zshrc modification."
# Check 2: brew already available in user's login shell
elif sudo -u "$CURRENT_USER" /bin/bash -lc 'command -v brew' &>/dev/null; then
    log "brew is already on PATH in ${CURRENT_USER}'s login shell — skipping .zshrc modification."
else
    # Check 3 + append: only modify if our snippet is not already present
    BREW_ENV_SNIPPET="# Homebrew environment (added by JumpCloud script)"

    BREW_EXPORTS='
# Homebrew environment (added by JumpCloud script)
if [ -x "/opt/homebrew/bin/brew" ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x "/usr/local/bin/brew" ]; then
    eval "$(/usr/local/bin/brew shellenv)"
fi
'

    if [[ -f "$ZSHRC_FILE" ]] && grep -Fq "$BREW_ENV_SNIPPET" "$ZSHRC_FILE"; then
        log "Homebrew PATH exports already present in ${ZSHRC_FILE}"
    elif [[ -f "$ZSHRC_FILE" ]]; then
        log "Appending Homebrew PATH exports to ${ZSHRC_FILE}"
        printf "%s\n" "$BREW_EXPORTS" >> "$ZSHRC_FILE"
    else
        log "No .zshrc found — creating one with Homebrew PATH exports."
        printf "%s\n" "$BREW_EXPORTS" > "$ZSHRC_FILE"
    fi

    # Fix ownership on .zshrc (since we're running as root)
    chown "$CURRENT_USER" "${ZSHRC_FILE}"
fi

log "Homebrew install/configuration script completed successfully."
exit 0
