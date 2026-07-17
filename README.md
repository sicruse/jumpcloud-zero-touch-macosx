# JumpCloud macOS Workstation Provisioning

Shell scripts for automated macOS workstation setup, deployed via [JumpCloud Commands](https://jumpcloud.com/support/get-started-commands). These scripts silently install and configure applications and system-level preferences — without requiring user interaction or password prompts — for two workstation profiles:

- **Business Workstation** — window management and productivity tools for all employees; most business apps are provisioned via the JumpCloud Software catalogue rather than these scripts.
- **Developer Workstation** — coding assistants, database clients, CLI utilities, and team messaging layered on top of the business baseline.

## Table of Contents

- [Overview](#overview)
- [Workstation Profiles](#workstation-profiles)
- [Apps Provisioned via JumpCloud Catalogue](#apps-provisioned-via-jumpcloud-catalogue)
- [Architecture](#architecture)
- [Scripts](#scripts)
  - [homebrew.sh](#homebrewsh)
  - [business-apps.sh](#business-appssh)
  - [dev-tools.sh](#dev-toolssh)
  - [docker-config.sh](#docker-configsh)
  - [touchid-sudo.sh](#touchid-sudosh)
  - [log-rotation.sh](#log-rotationsh)
- [Setting Up JumpCloud Commands](#setting-up-jumpcloud-commands)
- [Execution Order](#execution-order)
- [Logging](#logging)
- [Design Principles](#design-principles)
- [Porting Notes: Differences from the Intune Version](#porting-notes-differences-from-the-intune-version)
- [Requirements](#requirements)
- [License](#license)

## Overview

When a Mac is enrolled in JumpCloud, the JumpCloud agent can execute Commands on the device. This project uses that capability to provision workstations in a zero-touch, unattended fashion. Each script is self-contained, idempotent, and safe to re-run — suitable for both initial provisioning and ongoing configuration drift remediation.

Scripts are assigned to workstation profiles using JumpCloud **Device Groups**: a Command is bound to the group(s) it should run against, and a business workstation's device group receives the base Commands, while a developer workstation's device group receives those plus the developer-specific Commands.

Unlike Intune (which lets a script declare "run as signed-in user" vs. "run as root" as a deployment-time setting), **every JumpCloud Command for macOS executes as root by default**. Scripts that need real user context (installing casks into `~/Applications`, writing to `~/.zshrc`, running `brew bundle`) detect the console user with `scutil` and re-exec themselves under that user via `sudo -u`, following [JumpCloud's documented pattern for running commands as the logged-in user](https://jumpcloud.com/support/run-macos-commands-as-current-logged-in-user).

Some applications are provisioned through **JumpCloud's Software Management catalogue** rather than Homebrew — see [Apps Provisioned via JumpCloud Catalogue](#apps-provisioned-via-jumpcloud-catalogue). Those apps are deliberately absent from `business-apps.sh` and `dev-tools.sh`; assign them to the relevant Device Group in the JumpCloud Admin Portal instead.

## Workstation Profiles

| Profile | Scripts Deployed |
|---------|-----------------|
| **Business** | `homebrew.sh` &#8594; `business-apps.sh` + `touchid-sudo.sh` + `log-rotation.sh` |
| **Developer** | Everything in Business + `dev-tools.sh` &#8594; `docker-config.sh` |

### Business Workstation

Covers the standard employee toolset — window management. Chrome, Claude Desktop, ChatGPT Desktop, and Loom are provisioned via the JumpCloud catalogue instead (see below). Slack moved to the Developer workstation profile (developer workstations are a superset of Business, so it's still installed there); ChatGPT **Atlas** is a separate app with no catalogue entry, so it stays in the Brewfile.

| Cask | Application |
|------|-------------|
| `rectangle` | Rectangle Window Manager |
| `chatgpt-atlas` | ChatGPT Atlas Browser |

### Developer Workstation

Adds development-specific tools on top of the business baseline — AI coding assistants, database clients, CLI utilities, and team messaging. Cursor, GitHub Desktop, and Docker Desktop are provisioned via the JumpCloud catalogue instead (see below); `1password-cli` is the `op` command-line binary, distinct from the catalogued 1Password desktop app, so it stays in the Brewfile.

| Cask | Application |
|------|-------------|
| `1password-cli` | 1Password CLI (`op` binary) |
| `claude-code` | Claude Code |
| `pgadmin4` | pgAdmin 4 |
| `dbvisualizer` | DbVisualizer |
| `slack` | Slack |

## Apps Provisioned via JumpCloud Catalogue

The following apps are managed through JumpCloud's Software Management catalogue and assigned directly to Device Groups in the Admin Portal. They are **not** installed by any script in this repo — do not add them back to a Brewfile, or the catalogue and Homebrew installs will conflict over the same app.

| Catalogue App | Workstation Profile(s) | Was Previously In |
|---------------|------------------------|--------------------|
| 1Password | Business, Developer | — (desktop app; `1password-cli` CLI binary still ships via `dev-tools.sh`) |
| ChatGPT | Business, Developer | `business-apps.sh` (`chatgpt` cask, now removed) |
| Chrome | Business, Developer | `business-apps.sh` (`google-chrome` cask, now removed) |
| Claude | Business, Developer | `business-apps.sh` (`claude` cask, now removed) |
| Cursor | Developer | `dev-tools.sh` (`cursor` cask, now removed) |
| Docker Desktop | Developer | `dev-tools.sh` (`docker-desktop` cask, now removed) |
| GitHub Desktop | Developer | `dev-tools.sh` (`github` cask, now removed) |
| Loom | Business, Developer | `business-apps.sh` (`loom` cask, now removed) |
| NordVPN | Business, Developer | not previously scripted |
| VLC | Business, Developer | not previously scripted |
| Warp | Business, Developer | not previously scripted |

`docker-config.sh` still runs on developer workstations and is unaffected by this change — it locates Docker Desktop in either `~/Applications` or `/Applications` regardless of how it got installed, so it works the same whether Docker arrived via Homebrew or the JumpCloud catalogue.

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│                       JumpCloud                          │
│           (Device Management / Commands)                 │
└──────────────┬───────────────────────────────────────────┘
               │  Deploys & executes Commands (as root)
               ▼
┌──────────────────────────────────────────────────────────┐
│                    macOS Device                          │
│                                                         │
│  ┌─────────────────────────────────────────────────────┐ │
│  │  Phase 1 — Foundation (root)                        │ │
│  │  ┌──────────────┐  ┌────────────────────────┐      │ │
│  │  │ homebrew.sh  │  │ touchid-sudo.sh        │      │ │
│  │  │ Xcode CLT +  │  │ Enable Touch ID        │      │ │
│  │  │ Homebrew     │  │ for sudo               │      │ │
│  │  └──────┬───────┘  └────────────────────────┘      │ │
│  │         │                                           │ │
│  │         ▼                                           │ │
│  │  Phase 2 — Applications (root Command,              │ │
│  │            self-elevates to console user)           │ │
│  │  ┌──────────────────┐  ┌──────────────┐            │ │
│  │  │ business-apps.sh │  │ dev-tools.sh │            │ │
│  │  │ All workstations │  │ Dev only     │            │ │
│  │  └──────────────────┘  └──────┬───────┘            │ │
│  │                               │                     │ │
│  │                               ▼                     │ │
│  │  Phase 3 — Post-Install Config (root, dev only)     │ │
│  │  ┌──────────────────┐  ┌────────────────────┐      │ │
│  │  │ docker-config.sh │  │ log-rotation.sh    │      │ │
│  │  │ Docker helper +  │  │ newsyslog for      │      │ │
│  │  │ dir setup        │  │ /var/log/jumpcloud │      │ │
│  │  └──────────────────┘  └────────────────────┘      │ │
│  └─────────────────────────────────────────────────────┘ │
│                                                         │
│  Logs: /var/log/jumpcloud/          (root scripts)      │
│        ~/Library/Logs/jumpcloud/    (user-context runs) │
└──────────────────────────────────────────────────────────┘
```

## Scripts

### `homebrew.sh`

**Runs as:** root (JumpCloud Command "Run As" = `root`)
**Logs to:** `/var/log/jumpcloud/homebrew.log`

Installs [Homebrew](https://brew.sh) for the logged-in console user. This is the foundational script — all application installs depend on it.

**What it does:**

1. Detects the currently logged-in console user via `scutil <<< "show State:/Users/ConsoleUser"` (JumpCloud commands run as root/system, so we must discover who is logged in).
2. Installs Xcode Command Line Tools silently via `softwareupdate` (avoids the GUI dialog that `xcode-select --install` would trigger).
3. Temporarily grants the user admin privileges and passwordless sudo (required by the Homebrew installer), then **revokes both immediately** after installation completes.
4. Installs Homebrew non-interactively under the user's account via `sudo -u`.
5. Ensures the user's `~/.zshrc` includes Homebrew's shell environment (`eval "$(brew shellenv)"`), with support for both Apple Silicon (`/opt/homebrew`) and Intel (`/usr/local`) paths.
6. Respects an opt-out marker file at `~/.config/jumpcloud/skip-zshrc` for users who manage their own shell configuration.

### `business-apps.sh`

**Runs as:** root Command that self-elevates to the console user
**Logs to:** `~/Library/Logs/jumpcloud/business-apps.log`

Installs standard business applications via `brew bundle` using a dynamically generated Brewfile. Deployed to all workstation profiles. All casks are installed to `~/Applications` (user-scoped, not system-wide).

JumpCloud has no per-Command "run as logged-in user" setting for macOS, so this script starts as root, detects the console user with `scutil`, and re-execs itself under that user with `sudo -u "$user" /bin/bash -lc ...` before doing any cask installs.

**Platform gating:**

- `chatgpt-atlas` — skipped on macOS < 14 or Intel Macs (requires Apple Silicon).

### `dev-tools.sh`

**Runs as:** root Command that self-elevates to the console user
**Logs to:** `~/Library/Logs/jumpcloud/dev-tools.log`

Installs developer applications via `brew bundle` using a dynamically generated Brewfile. Deployed only to developer workstations. All casks are installed to `~/Applications`. Uses the same self-elevation pattern as `business-apps.sh`.

### `docker-config.sh`

**Runs as:** root
**Logs to:** `/var/log/jumpcloud/docker-config.log`

Performs privileged post-install configuration for Docker Desktop so that the user is **never prompted for a password** on first launch. Only deployed to developer workstations.

**What it does:**

1. Pre-creates `/usr/local/bin` and `/usr/local/cli-plugins` with user ownership (required for Docker's symlinks on Apple Silicon, where these directories aren't managed by Homebrew).
2. Locates Docker Desktop in `~/Applications` or `/Applications`.
3. Installs Docker's privileged networking helper (`com.docker.vmnetd`) and its launchd plist, then loads the daemon. This eliminates the `osascript` password prompt Docker would otherwise show on first launch.
4. Compares the installed helper binary to the current Docker version and skips if already up to date.

### `touchid-sudo.sh`

**Runs as:** root
**Logs to:** `/var/log/jumpcloud/touchid-sudo.log`

Enables Touch ID authentication for `sudo` commands in the terminal.

**What it does:**

1. Copies `/etc/pam.d/sudo_local.template` to `/etc/pam.d/sudo_local` (the Apple-recommended approach since macOS Sonoma).
2. Uncomments the `pam_tid.so` authentication line.
3. Skips if Touch ID sudo is already enabled.

### `log-rotation.sh`

**Runs as:** root
**Logs to:** `/var/log/jumpcloud/log-rotation.log`

Deploys a `newsyslog` configuration to automatically rotate all JumpCloud script logs in `/var/log/jumpcloud/`.

**Rotation policy:**

- Applies to all `*.log` files in `/var/log/jumpcloud/`.
- Retains **5** rotated copies per log file.
- Rotates when a log reaches **1 MB**.
- Uses gzip compression and sequential numbering (`GN` flags).
- Performs a dry-run validation after writing the config.

## Setting Up JumpCloud Commands

For each script:

1. In the JumpCloud Admin Portal, go to **Device Management > Commands** and click **+ Command > Command**.
2. Set **Type** to **Mac**.
3. Paste the script contents into the **Command** field.
4. Set **Run As** to `root` (all scripts in this repo assume root; user-scoped scripts self-elevate internally — see above).
5. Choose an **Event** appropriate to the script's role:
   - `homebrew.sh`, `touchid-sudo.sh`, `log-rotation.sh`, `docker-config.sh` — good candidates for **Run on Every Login** (idempotent, catches configuration drift) or **Command After Agent Install** (one-shot at enrollment).
   - `business-apps.sh`, `dev-tools.sh` — **Run on Next Login** works well so the cask install runs the first time the real user signs in, rather than during the `_mbsetupuser` Setup Assistant phase.
6. Under the **Device Groups** tab, bind the Command to the **Business Workstations** group, the **Developer Workstations** group, or both, matching the [Workstation Profiles](#workstation-profiles) table above.
7. Set **Timeout After** generously for `homebrew.sh`, `business-apps.sh`, and `dev-tools.sh` — Homebrew installs and multi-cask `brew bundle` runs can take several minutes over a slow connection.
8. Save, then use **Run Now** to test against a pilot device before binding to a production Device Group.

Create two Device Groups — e.g. `Workstations - Business` and `Workstations - Developer` — and bind Commands to the appropriate group(s) to reproduce Intune's assignment-group-based profile composition.

## Execution Order

### Business Workstation

| Order | Script | Depends On | Effective Context |
|-------|--------|------------|-----------|
| 1 | `homebrew.sh` | — | root |
| 2 | `business-apps.sh` | `homebrew.sh` | root Command, self-elevates to user |
| — | `touchid-sudo.sh` | none (independent) | root |
| — | `log-rotation.sh` | none (independent) | root |

### Developer Workstation

| Order | Script | Depends On | Effective Context |
|-------|--------|------------|-----------|
| 1 | `homebrew.sh` | — | root |
| 2 | `business-apps.sh` | `homebrew.sh` | root Command, self-elevates to user |
| 3 | `dev-tools.sh` | `homebrew.sh` | root Command, self-elevates to user |
| 4 | `docker-config.sh` | `dev-tools.sh` (installs Docker) | root |
| — | `touchid-sudo.sh` | none (independent) | root |
| — | `log-rotation.sh` | none (independent) | root |

`touchid-sudo.sh` and `log-rotation.sh` have no dependencies on the other scripts and can run at any point. Because JumpCloud Commands are queued and run independently rather than chained in a single deployment pipeline like Intune's script sequencing, use **Run on Next Login** / **Run on Every Login** events with idempotent checks (already built into every script) so re-runs and out-of-order delivery are harmless — a script waiting on a dependency (e.g. `business-apps.sh` waiting on Homebrew) simply exits 1 and lets JumpCloud's retry/repeat cadence catch it on the next pass.

## Logging

Every script follows a consistent logging pattern:

- **Dual output** — all output is written to both a log file and stdout/stderr (captured in the JumpCloud Command Results log).
- **ISO 8601 timestamps** — every log line is prefixed with a UTC timestamp.
- **Diagnostic header** — each script logs its PID, executing user, macOS version, architecture, and local date at startup.
- **Exit trap** — the final exit code is always logged, regardless of how the script terminates. This exit code is also what JumpCloud reports in the Command's Result Code — see [Understand Command Results](https://jumpcloud.com/support/understand-command-results).

**Log locations:**

| Script | Log File |
|--------|----------|
| `homebrew.sh` | `/var/log/jumpcloud/homebrew.log` |
| `docker-config.sh` | `/var/log/jumpcloud/docker-config.log` |
| `touchid-sudo.sh` | `/var/log/jumpcloud/touchid-sudo.log` |
| `log-rotation.sh` | `/var/log/jumpcloud/log-rotation.log` |
| `business-apps.sh` | `~/Library/Logs/jumpcloud/business-apps.log` |
| `dev-tools.sh` | `~/Library/Logs/jumpcloud/dev-tools.log` |

## Design Principles

- **Idempotent / Re-entrant** — every script checks current state before acting and is safe to run repeatedly. Running a script twice produces the same result as running it once.
- **Zero-touch** — no user interaction, no password prompts, no GUI dialogs. Everything runs silently in the background.
- **Composable** — scripts are building blocks bound to workstation Device Groups in JumpCloud. Business gets the base set; developers get additional Commands layered on top.
- **Least privilege** — temporary privilege escalations (admin group membership, passwordless sudo) are granted only when necessary and revoked immediately after use.
- **Defensive** — `set -euo pipefail` is enabled in every script. Exit traps ensure cleanup runs even on failure. Sudoers files are validated with `visudo` before use.
- **Enrollment-aware** — scripts that depend on the console user detect and abort when the active session belongs to `_mbsetupuser`, the transient account macOS uses during Setup Assistant / device enrollment. This prevents configuration from targeting a temporary account before the real user has signed in.
- **Architecture-aware** — scripts detect Apple Silicon vs. Intel and adjust Homebrew paths and application compatibility accordingly.
- **Observable** — comprehensive logging with timestamps, diagnostic context, and exit status tracking makes troubleshooting straightforward from the JumpCloud Admin Portal's Command Results view or on-device.

## Porting Notes: Differences from the Intune Version

This repo was adapted from an [Intune-based version](https://github.com/sicruse/intune-zero-touch-macosx) of the same provisioning scripts. Key differences accounted for in this port:

- **No native "run as logged-in user" setting.** Intune lets a script declare its execution context (root vs. signed-in user) as a deployment property. JumpCloud Commands for macOS always run as root/system. `business-apps.sh` and `dev-tools.sh` now detect the console user via `scutil` and re-exec themselves with `sudo -u "$user" /bin/bash -lc ...`, following [JumpCloud's documented pattern](https://jumpcloud.com/support/run-macos-commands-as-current-logged-in-user).
- **Console user detection method changed.** The Intune scripts used `stat -f "%Su" /dev/console`. This port uses JumpCloud's recommended `scutil <<< "show State:/Users/ConsoleUser" | awk '/Name :/ && ! /loginwindow/ { print $3 }'`, which is the pattern JumpCloud's own support documentation and command templates use, and is asserted to behave more predictably around login/logout transitions.
- **Working directory guard added.** JumpCloud's documentation calls out that switching user context with `sudo -u ... <<EOF` from a Command's default working directory can trigger `shell-init: error retrieving current directory: getcwd: cannot access parent directories: Permission denied`. Every script now starts with `cd /Users/Shared` to avoid this.
- **`su -l` replaced with `sudo -u ... /bin/bash -lc`.** Matches JumpCloud's documented template for user-context execution.
- **Log paths renamed** from `/var/log/intune` and `~/Library/Logs/intune` to `/var/log/jumpcloud` and `~/Library/Logs/jumpcloud`; sudoers drop-in renamed from `/etc/sudoers.d/intune-homebrew-tmp` to `/etc/sudoers.d/jumpcloud-homebrew-tmp`; newsyslog config renamed from `/etc/newsyslog.d/intune.conf` to `/etc/newsyslog.d/jumpcloud.conf`; opt-out marker renamed from `~/.config/intune/skip-zshrc` to `~/.config/jumpcloud/skip-zshrc`.
- **Orchestration model changed** from Intune assignment groups (which can chain script dependency and platform script sequencing) to JumpCloud Device Groups plus per-Command Event triggers (`Command After Agent Install`, `Run on Next Login`, `Run on Every Login`). Because there's no native pipeline/ordering guarantee across Commands, every script leans harder on its existing idempotent, re-entrant design: a script whose dependency (e.g. Homebrew) isn't ready yet exits 1 cleanly and is expected to be retried by a repeating or every-login event rather than fail permanently.

## Requirements

- **macOS 13** (Ventura) or later
- **macOS 14** (Sonoma) or later for Docker Desktop, ChatGPT, and ChatGPT Atlas
- **Apple Silicon** required for ChatGPT Desktop and ChatGPT Atlas
- **JumpCloud** enrollment (agent version 2.38.0+ recommended) for automated deployment
- **Internet access** for Homebrew and cask downloads
- **Full Disk Access** granted to the JumpCloud agent — required on some macOS versions to avoid `Operation Not Permitted` (result code 1) failures; see [Grant Full Disk Access Permissions to the JumpCloud Agent for MacOS](https://jumpcloud.com/support/grant-full-disk-access-permissions-to-the-jumpcloud-agent-for-macos)

## License

Copyright (c) 2025–2026 **Si Cruse Consulting, LLC**. All rights reserved.

**Author:** Si Cruse

This software is proprietary. Unauthorized copying, distribution, or use of this software, via any medium, is strictly prohibited without prior written permission from Si Cruse Consulting, LLC.
