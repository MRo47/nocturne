# Fedora 44 Migration to Niri + Noctalia

> A staged migration from Fedora Workstation with GNOME to a minimal Fedora graphical workstation using Niri and Noctalia.

**Document status:** working migration runbook  
**Verified against upstream/Fedora information:** 2026-09-14  
**Target release:** Fedora 44  
**Preferred window model:** large, full-height columns; maximize or fullscreen when useful

---

## 1. Goal

The final system should be a small, reproducible Fedora workstation without the GNOME desktop environment.

This is not a headless system. It remains a complete graphical Wayland workstation:

```text
Fedora 44
├── kernel, firmware and GPU drivers
├── systemd, SELinux and firewalld
├── NetworkManager and Tailscale
├── PipeWire and WirePlumber
├── BlueZ and removable-storage services
├── Wayland portals and polkit
├── login/session launcher
├── Niri                    window management and compositor
├── Noctalia                shell, bar, launcher and desktop UI
├── desktop applications
└── Podman/Docker           development containers
```

The migration should first prove Niri + Noctalia alongside GNOME. Only after the new environment is dependable should the machine move to a clean minimal Fedora installation.

### Why this stack fits

Niri is a scrollable tiling compositor. New windows normally become full-height columns on a horizontal strip instead of repeatedly shrinking every visible window. This fits a workflow based on large editors, browsers, terminals and documents.

Noctalia supplies much of the desktop shell that would otherwise require several separate programs:

- bar and workspace UI
- application launcher
- control center
- notifications and history
- clipboard UI
- volume, brightness, network and Bluetooth controls
- screenshots
- wallpaper and theming
- lock/session controls
- optional polkit agent

Fedora 44 currently packages both Niri and Noctalia in its default repositories. Prefer those packages over source builds or snapshot COPRs for the first migration.

---

## 2. Terminology

This guide uses **minimal Fedora graphical workstation** rather than **headless Fedora**.

| Term | Meaning in this guide |
|---|---|
| Fedora Workstation | Current Fedora installation with GNOME and GDM |
| Transition system | GNOME and Niri are both installed; GNOME is the rollback path |
| Minimal Fedora | Fedora base install without a full desktop environment |
| Niri session | Niri started through `niri-session`, directly or by a display manager |
| Noctalia | The v5+ native shell package named `noctalia`, not legacy Noctalia Shell v4 |

Noctalia does not eliminate the need for PipeWire, WirePlumber, portals, polkit, NetworkManager, BlueZ, a keyring, or storage services. It provides the user interface to parts of that underlying system.

---

## 3. Migration strategy

Use two passes.

### Pass A — Prove the desktop on the existing Workstation install

```text
Fedora Workstation
├── GNOME                 production fallback
└── Niri + Noctalia       candidate daily desktop
```

Keep GNOME and GDM installed. Test Niri for real work. Put all owned configuration in Git. Do not remove GNOME packages during this pass.

### Pass B — Reinstall a minimal Fedora base

```text
Fedora minimal base
└── install packages + deploy dotfiles
    └── Niri + Noctalia workstation
```

The preferred cutover is a clean Fedora Everything network installation with only the required base selected, followed by the dotfiles bootstrap. This is safer and more reproducible than trying to subtract GNOME from a Workstation package graph.

### Migration gates

Do not advance because a certain number of days have passed. Advance when the gate is satisfied.

| Gate | Requirement |
|---|---|
| A | Fedora baseline and user data are recoverable |
| B | Niri starts and exits cleanly from GDM |
| C | Noctalia, terminal, launcher, notifications and polkit work |
| D | Daily applications and development workflows work |
| E | Portals, meetings, Bluetooth, monitors, storage and suspend pass |
| F | Dotfiles can reproduce the session in a fresh test user or VM |
| G | A minimal Fedora install can be rebuilt without copying hidden state |

---

## 4. Phase 0 — Record the current machine

### 4.1 Fully update Fedora

```bash
sudo dnf upgrade --refresh
systemctl reboot
```

After reboot:

```bash
cat /etc/fedora-release
uname -r
```

### 4.2 Create a migration snapshot

Choose a backup destination with enough space. This example keeps a local snapshot; also copy irreplaceable data to a separate disk or remote backup.

```bash
backup_dir="${HOME}/migration-backup/fedora-44-pre-niri"
mkdir -p "${backup_dir}"

rpm -qa --qf '%{NAME}\n' | sort -u > "${backup_dir}/all-rpm-packages.txt"
dnf repoquery --userinstalled --qf '%{name}' | sort -u \
  > "${backup_dir}/user-installed-rpm-packages.txt"
dnf repolist --enabled > "${backup_dir}/enabled-repositories.txt"
flatpak list --app --columns=application,origin \
  > "${backup_dir}/flatpak-applications.txt"
systemctl list-unit-files --state=enabled \
  > "${backup_dir}/enabled-system-units.txt"
systemctl --user list-unit-files --state=enabled \
  > "${backup_dir}/enabled-user-units.txt"
dconf dump / > "${backup_dir}/dconf.ini"
```

Back up configuration without putting secrets in Git:

```bash
rsync -a "${HOME}/.config/" "${backup_dir}/config/"
rsync -a "${HOME}/.local/share/" "${backup_dir}/local-share/"
```

Review especially:

- SSH keys and config
- GPG keys
- browser profiles
- password-manager data
- VS Code settings and extensions
- container volumes that are not reproducible
- Tailscale recovery/authentication requirements
- NetworkManager VPN profiles
- local research data and notebooks

### 4.3 Record hardware and display information

```bash
lspci -nnk > "${backup_dir}/lspci.txt"
lsusb > "${backup_dir}/lsusb.txt"
inxi -Fazy > "${backup_dir}/inxi.txt"
```

If `inxi` is absent, install it or omit the final command.

### Gate A

- [x] Fedora 44 is fully updated and rebooted.
- [ ] User data exists on another recoverable medium.
- [x] Package, repository and service inventories are saved.
- [ ] SSH/HPC access can be restored without the current desktop.
- [x] A Fedora installer/rescue USB is available.

> **Status 2026-09-16:** Phase 0 snapshot is on `myrons-usb` (NTFS) at
> `migration-backup/fedora-44-pre-niri/`. Configs are stored as `config.tar.zst`
> and `local-share.tar.zst`, not rsync copies, because NTFS drops Unix modes and
> symlinks. Cache directories and Trash are excluded. `inxi` was skipped because
> it is not installed. The archive is unencrypted and includes the GNOME login
> keyring. Only eDP-1 was connected when the hardware inventory was taken.

---

## 5. Phase 1 — Create the dotfiles repository first

Do not wait until the desktop is “finished.” Start tracking intent before changing the session.

### 5.1 Recommended repository layout

GNU Stow provides a simple, inspectable mapping between the repository and the home directory.

```text
~/dev/nocturne/
├── README.md
├── Makefile
├── .gitignore
│
├── install/
│   ├── fedora.sh           entry point; sequences the steps below and stows
│   ├── fonts.sh            JetBrainsMono Nerd Font
│   ├── starship.sh         bash prompt binary
│   ├── gtk-theme.sh        Orchis GTK, GulfGlass palette
│   ├── icon-theme.sh       McMojave-circle icons
│   ├── services.sh
│   └── verify.sh
│
├── packages/
│   ├── base.txt
│   ├── desktop.txt
│   ├── hardware.txt
│   ├── applications.txt
│   └── development-host.txt
│
├── stow/
│   ├── niri/
│   │   └── .config/niri/
│   │       ├── config.kdl
│   │       └── conf.d/
│   │           ├── input.kdl
│   │           ├── outputs.kdl
│   │           ├── layout.kdl
│   │           ├── misc.kdl
│   │           ├── binds.kdl
│   │           ├── rules.kdl
│   │           └── startup.kdl
│   │
│   ├── noctalia/
│   │   └── .config/noctalia/
│   │       ├── theme.toml
│   │       ├── glass.toml
│   │       ├── session.toml
│   │       └── palettes/
│   │           ├── GulfGlass.json
│   │           └── StormGlass.json
│   │
│   ├── foot/
│   │   └── .config/foot/foot.ini
│   │
│   ├── fontconfig/
│   │   └── .config/fontconfig/conf.d/
│   │
│   └── bash/
│       └── .config/
│           ├── starship.toml
│           └── bash/terminal-setup.sh
│
├── scripts/
│   ├── tailscale-menu
│   └── doctor
│
├── host/
│   ├── README.md
│   └── example/
│       └── outputs.kdl
│
└── docs/
    ├── migration-checklist.md
    ├── keybindings.md
    └── recovery.md
```

Why this layout:

- `packages/` declares what is installed.
- `install/` makes provisioning repeatable.
- `theme/` holds the palette sources the theme builds are patched with.
- `stow/` mirrors the final home-directory paths.
- `host/` documents machine-specific settings without mixing them into shared defaults.
- `docs/` records operational knowledge that is easy to forget after the system works.

### 5.2 Initialize it

```bash
mkdir -p "${HOME}/dev/nocturne"
cd "${HOME}/dev/nocturne"
git init
```

Create a `.gitignore` that excludes generated state and secrets:

```gitignore
# Never commit credentials or generated state.
**/*.secret
**/*.token
**/id_*
**/.env
private/

# Noctalia GUI/runtime state is not source configuration.
.local/state/noctalia/

# Temporary and backup files.
*.bak
*.swp
*~
```

Do not commit:

- `~/.local/state/noctalia/settings.toml` without reviewing it
- SSH/GPG/private keys
- browser profiles or cookies
- NetworkManager connection files containing credentials
- Tailscale state
- tokens embedded in scripts

### 5.3 Commit strategy

Keep changes small and reversible:

```text
chore: record Fedora 44 package baseline
feat(niri): add initial large-column layout
feat(noctalia): add minimal bar and launcher config
feat(niri): add laptop and dock output rules
fix(portal): document Teams screen-sharing setup
feat(session): add greetd configuration
```

One subsystem per commit makes desktop regressions easy to bisect.

---

## 6. Phase 2 — Install Niri + Noctalia beside GNOME

Fedora 44's default repositories contain both packages. Start with stable distribution packages:

```bash
sudo dnf install \
  niri noctalia foot \
  xdg-desktop-portal xdg-desktop-portal-gnome xdg-desktop-portal-gtk \
  pipewire pipewire-pulseaudio wireplumber \
  NetworkManager NetworkManager-wifi nm-connection-editor \
  bluez blueman \
  udisks2 udiskie \
  polkit gnome-keyring \
  xwayland-satellite \
  wl-clipboard brightnessctl playerctl \
  git stow rsync jq
```

Notes:

- Some packages will already be present on Fedora Workstation.
- `xwayland-satellite` is also a Niri package dependency in Fedora 44, but keeping it in the manifest makes the X11 compatibility requirement explicit.
- Use `dnf info PACKAGE` if a name changes in a later Fedora update.
- Do not enable the snapshot COPR unless a specific verified bug requires it.

Enable the underlying hardware services if they are not already enabled:

```bash
sudo systemctl enable --now NetworkManager.service
sudo systemctl enable --now bluetooth.service
```

PipeWire and WirePlumber are normally user services activated by the session:

```bash
systemctl --user status pipewire.service wireplumber.service
```

### 6.1 First login without custom dotfiles

1. Log out of GNOME.
2. At GDM, select the Niri session.
3. Log in.
4. Open a terminal with Niri's default terminal binding.
5. Exit Niri with the default session-exit binding if required.
6. Confirm that GNOME still works.

The Fedora Niri package installs the session entry and starts Niri through its session wrapper. This is important because portals and graphical-session services expect a real session, not a bare `niri` process.

### Gate B

- [x] Niri appears in GDM.
- [x] Niri starts without a black screen.
- [x] Keyboard and pointer work.
- [x] A terminal opens.
- [x] Niri exits cleanly.
- [x] GNOME remains available as fallback.

> **Status 2026-09-16:** Niri 26.04 and Noctalia 5.1.0 are installed from Fedora
> `updates`. The first session ran 23:19–23:28 and exited through the confirm
> dialog. Niri pulled in alacritty, fuzzel, waybar and swaylock as weak
> dependencies, and the stock config uses them. xwayland-satellite exited with
> status 101 only at compositor shutdown; recheck X11 apps under Gate D.

If the screen is black, switch to a TTY with `Ctrl+Alt+F3`, log in, and inspect:

```bash
journalctl --user -b -u niri.service
journalctl -b --priority=warning
```

Do not remove GNOME while this gate is failing.

---

## 7. Phase 3 — Establish an owned Niri configuration

Niri creates `~/.config/niri/config.kdl` from its packaged default when needed. Preserve that default as a reference before replacing it.

```bash
mkdir -p "${HOME}/dev/nocturne/stow/niri/.config/niri/conf.d"
cp -a "${HOME}/.config/niri/config.kdl" \
  "${HOME}/migration-backup/fedora-44-pre-niri/niri-default-config.kdl"
```

### 7.1 Main `config.kdl`

Use the main file only to compose the configuration:

```kdl
// ~/.config/niri/config.kdl
// Files are intentionally ordered: later settings may override earlier ones.

include "conf.d/input.kdl"
include "conf.d/outputs.kdl"
include "conf.d/layout.kdl"
include "conf.d/misc.kdl"
include "conf.d/rules.kdl"
include "conf.d/startup.kdl"
include "conf.d/binds.kdl"
```

Niri includes are positional. Keep the order deliberate and avoid defining the same output or window rule twice accidentally.

### 7.2 Large-window layout

Start with full-height windows and widths biased toward 80–100% of the display:

```kdl
// conf.d/layout.kdl
layout {
    gaps 8
    center-focused-column "always"
    always-center-single-column

    preset-column-widths {
        proportion 0.66
        proportion 0.80
        proportion 1.00
    }

    default-column-width { proportion 0.80; }

    preset-window-heights {
        proportion 0.50
        proportion 0.75
        proportion 1.00
    }

    focus-ring {
        width 2
        active-color "#89b4fa"
        inactive-color "#45475a"
    }

    border { off; }
}
```

This gives each new window most of the display width while preserving a visible hint that more columns exist. If even that feels too tiled, set the default to `1.00`.

Use the three “large window” modes intentionally:

| Mode | Niri action | Best use |
|---|---|---|
| 100% column | `maximize-column` | Large normal window; keeps gaps/bar and scroll behavior |
| Maximize to edges | `maximize-window-to-edges` | Conventional maximized application; keeps the bar |
| True fullscreen | `fullscreen-window` | Video, presentations, focused reading or distraction-free work |

Avoid vertical stacks initially. Let each application occupy its own full-height column. Add a second window to the same column only when simultaneous vertical context is actually useful.

### 7.3 Startup

Noctalia recommends compositor autostart:

```kdl
// conf.d/startup.kdl
spawn-at-startup "noctalia"
spawn-at-startup "udiskie" "--tray"
```

Do not simultaneously launch another bar, notification daemon, wallpaper daemon, lock screen or polkit agent until you know whether Noctalia already owns that function. Duplicate desktop services cause confusing symptoms.

### 7.4 Essential bindings

Begin from the packaged Niri default and edit it rather than copying an arbitrary internet configuration. A minimal owned layer can include:

```kdl
// conf.d/binds.kdl
binds {
    Mod+Return { spawn "foot"; }
    Mod+Space { spawn "noctalia" "msg" "panel-toggle" "launcher"; }
    Mod+Comma { spawn "noctalia" "msg" "panel-toggle" "control-center"; }
    Mod+V { spawn "noctalia" "msg" "panel-toggle" "clipboard"; }
    Mod+Shift+E { spawn "noctalia" "msg" "panel-toggle" "session"; }

    Mod+Q repeat=false { close-window; }

    Mod+Left  { focus-column-left; }
    Mod+Down  { focus-window-down; }
    Mod+Up    { focus-window-up; }
    Mod+Right { focus-column-right; }

    Mod+Shift+Left  { move-column-left; }
    Mod+Shift+Right { move-column-right; }

    Mod+R       { switch-preset-column-width; }
    Mod+F       { maximize-column; }
    Mod+M       { maximize-window-to-edges; }
    Mod+Shift+F { fullscreen-window; }

    Print { spawn "noctalia" "msg" "screenshot-region"; }
}
```

Binding names can change across Niri releases. Validate before deploying:

```bash
niri validate --config "${HOME}/dev/nocturne/stow/niri/.config/niri/config.kdl"
```

After deployment, Niri live-reloads a valid configuration. Keep a terminal open while editing the first few times.

### 7.5 Outputs

Discover current connector names:

```bash
niri msg outputs
```

Keep machine-specific output rules in `conf.d/outputs.kdl`. Example only:

```kdl
// Replace names, modes, scale and positions with values reported by your system.
output "eDP-1" {
    scale 1.5
    position x=0 y=0
}

output "DP-1" {
    scale 1.0
    position x=1707 y=0
}
```

Commit output names only if the repository is for this machine. For a reusable repository, keep a documented example and generate or link the real `outputs.kdl` during host provisioning.

### 7.6 Deploy with Stow

Move any existing directories out of the way; do not use `stow --adopt` casually because it can import generated files into Git.

```bash
mv "${HOME}/.config/niri" \
  "${HOME}/migration-backup/fedora-44-pre-niri/niri-before-stow"

cd "${HOME}/dev/nocturne"
stow --dir=stow --target="${HOME}" niri
```

Validate the deployed path:

```bash
niri validate
readlink -f "${HOME}/.config/niri/config.kdl"
```

> **Status 2026-09-19:** Deployed and validated; `~/.config/niri` is a stow
> symlink into this repo. The default config and the pre-stow directory are in
> the USB backup. Deviations from §7.4: binds start from the full packaged set;
> `Mod+Shift+Left/Right` keep monitor focus (column moves stay on `Mod+Ctrl`);
> floating toggle moved to `Mod+Ctrl+V`; `Mod+T`/`Mod+Return` open foot,
> `Mod+D` keeps fuzzel and `Ctrl+Alt+Delete` quits as Noctalia-independent
> fallbacks; `Super+Alt+L` locks through Noctalia. `outputs.kdl` is empty
> until measured with `niri msg outputs`.

---

## 8. Phase 4 — Configure Noctalia deliberately

Noctalia v5 has two configuration layers:

1. Handwritten TOML under `~/.config/noctalia/`.
2. GUI-managed overrides under `~/.local/state/noctalia/settings.toml`.

Every top-level `*.toml` file in the config directory is merged alphabetically. GUI state can override handwritten configuration.

### 8.1 Minimal handwritten config

Start small:

```toml
# ~/.config/noctalia/config.toml
[theme]
mode = "dark"

[bar.default]
position = "top"
```

Use separate files only after the settings stabilize:

```text
~/.config/noctalia/
├── config.toml       base and includes
├── bar.toml          bar layout
├── theme.toml        palette and application theming
└── widgets.toml      widget configuration
```

### 8.2 GUI experimentation rule

The GUI is useful for discovering what you like, but it writes persistent state outside the main config directory.

After experimenting:

1. Inspect `~/.local/state/noctalia/settings.toml`.
2. Move intentional settings into the handwritten TOML when supported.
3. Remove obsolete GUI overrides.
4. Reload Noctalia.
5. Commit only the reviewed source configuration.

Useful commands:

```bash
noctalia msg status
noctalia msg config-reload
noctalia msg settings-toggle
```

Noctalia logs to:

```text
~/.cache/noctalia/noctalia.log
```

### 8.3 Deploy

```bash
mkdir -p "${HOME}/dev/nocturne/stow/noctalia/.config/noctalia"

if test -d "${HOME}/.config/noctalia"; then
  mv "${HOME}/.config/noctalia" \
    "${HOME}/migration-backup/fedora-44-pre-niri/noctalia-before-stow"
fi

cd "${HOME}/dev/nocturne"
stow --dir=stow --target="${HOME}" noctalia
noctalia msg config-reload
```

### Gate C

- [x] Noctalia starts once per Niri session.
- [x] Bar and workspace widget work on each monitor.
- [x] Launcher opens from the chosen binding.
- [x] Notifications appear and history works.
- [x] Clipboard panel works.
- [x] Volume, brightness, network and Bluetooth controls work.
- [x] Region screenshot works.
- [x] Lock screen accepts the correct password.
- [x] A graphical polkit prompt appears when required.
- [x] No duplicate notification daemon, bar or polkit agent is running.

---

## 9. Phase 5 — Move daily work to Niri

Do not customize appearance heavily yet. Use the session for normal work and record failures.

### 9.1 Application validation

| Workflow | Test |
|---|---|
| Zen Browser | Wayland rendering, downloads, file picker, media and notifications |
| VS Code | Native Wayland behavior, extensions, integrated terminal and credentials |
| Devcontainers | Podman/Docker socket, bind mounts, GPU access if required and rebuilds |
| SSH/HPC | Agent, key permissions, host aliases, multiplexing and long-running sessions |
| Obsidian | Vault access, links, clipboard and file dialogs |
| Todoist | Notifications, tray/PWA behavior and login persistence |
| Calendar | Notifications, links and authentication |
| Nautilus | Browsing, trash, network locations and removable media |
| GNOME Disks | Polkit prompt and safe device operations |
| Teams/web meetings | Camera, microphone, speakers, notifications and sharing |

### 9.2 A Niri workspace model for large windows

Niri workspaces are best treated as activity lanes rather than pre-divided screens:

```text
Workspace: Development

  VS Code 80–100%  →  test terminal 80%  →  docs browser 80%  →  logs 66%
                  horizontal focus/scroll
```

Suggested activities:

```text
1  Browser and research
2  Code and local terminals
3  SSH/HPC sessions
4  Notes and documentation
5  Communication
```

Do not add aggressive automatic window rules immediately. First observe actual application IDs:

```bash
niri msg windows
```

Then add rules one application at a time.

### Gate D

- [ ] A complete coding session works without returning to GNOME.
- [ ] VS Code devcontainers rebuild and attach.
- [ ] SSH agent and HPC connections survive normal use.
- [ ] Browser and Electron applications render correctly.
- [ ] X11-only applications work through `xwayland-satellite` or have a known replacement.
- [ ] Required credentials unlock after login.

---

## 10. Phase 6 — Validate desktop integration

This phase determines whether the GNOME desktop can eventually disappear.

### 10.1 Portals and screen sharing

Niri's supported screencast path is:

```text
Teams / Firefox / Chromium / Electron
                 │
                 ▼
        xdg-desktop-portal
                 │
                 ▼
    xdg-desktop-portal-gnome
                 │
                 ▼
          Niri + PipeWire
```

Niri must run as a real session through GDM or `niri-session`. A bare `niri` process launched from a TTY does not provide the same systemd graphical-session integration.

Inspect portal services inside Niri:

```bash
systemctl --user status \
  xdg-desktop-portal.service \
  xdg-desktop-portal-gnome.service

journalctl --user -b \
  -u xdg-desktop-portal.service \
  -u xdg-desktop-portal-gnome.service
```

Test in the application you actually use for meetings:

- [ ] share an entire monitor
- [ ] share one window
- [ ] stop and restart sharing
- [ ] reconnect after suspend
- [ ] use camera and microphone simultaneously
- [ ] attach a file through the portal picker
- [ ] verify that notification and launcher overlays do not leak unexpectedly

Consider using Niri's `block-out-from "screencast"` rule for password managers and private messaging windows.

### 10.2 Bluetooth audio

Test the complete path:

```text
BlueZ → WirePlumber/PipeWire → Noctalia or Blueman UI → application
```

- [ ] pair a headset
- [ ] reconnect after logout/login
- [ ] reconnect after suspend/resume
- [ ] select the high-quality output profile
- [ ] switch to a microphone-capable profile for a call
- [ ] switch the meeting app's input and output
- [ ] recover after powering the headset off and on

Keep Blueman installed during migration even if Noctalia's Bluetooth UI is sufficient. Remove it only after the Noctalia workflow proves complete.

### 10.3 Removable media

- [ ] insert a USB drive
- [ ] confirm it mounts through `udisks2`/`udiskie`
- [ ] browse it in Nautilus
- [ ] unmount/eject safely
- [ ] verify a graphical polkit prompt appears when appropriate
- [ ] repeat with an encrypted volume if used

### 10.4 Displays

- [ ] cold boot with laptop display only
- [ ] cold boot docked
- [ ] hotplug the dock
- [ ] unplug the dock while applications are open
- [ ] validate scale, refresh rate, orientation and relative position
- [ ] move columns between monitors
- [ ] suspend docked and resume undocked
- [ ] present/share the correct output

Niri gives each output its own set of workspaces. Design around that instead of copying a single global-workspace model from GNOME.

### 10.5 Power, lock and recovery

- [ ] manual lock
- [ ] idle lock
- [ ] display power-off after idle
- [ ] suspend from Noctalia
- [ ] lid close/open
- [ ] resume with external monitor
- [ ] resume with Bluetooth audio
- [ ] wrong-password and correct-password lock behavior
- [ ] switch to a TTY while the session is locked

### Gate E

Every required hardware and meeting scenario passes at least twice, including once after a full reboot.

---

## 11. Phase 7 — Make the repository rebuild the session

### 11.1 Package manifests

Keep one package per line, comments allowed if the installer filters them.

`packages/base.txt`:

```text
git
stow
rsync
jq
curl
firewalld
openssh-clients
```

`packages/desktop.txt`:

```text
niri
noctalia
foot
xwayland-satellite
xdg-desktop-portal
xdg-desktop-portal-gnome
xdg-desktop-portal-gtk
pipewire
pipewire-pulseaudio
wireplumber
polkit
gnome-keyring
wl-clipboard
brightnessctl
playerctl
```

`packages/hardware.txt`:

```text
NetworkManager
NetworkManager-wifi
nm-connection-editor
bluez
blueman
udisks2
udiskie
```

`packages/development-host.txt` should contain only host-level tools:

```text
podman
toolbox
git
openssh-clients
```

Keep Python environments, compilers, CUDA user libraries and project dependencies inside project devcontainers unless the host genuinely needs them.

### 11.2 Installer design

`install/fedora.sh` should be:

- idempotent: a second run is safe
- fail-fast: use `set -Eeuo pipefail`
- layered: package install, services and dotfiles are separate functions
- observable: print the action before changing state
- conservative: never overwrite a real config directory silently
- testable: support `--dry-run` where practical

Conceptual flow:

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

# 1. Assert Fedora 44 or require an explicit override.
# 2. Read package manifests, ignoring blank/comment lines.
# 3. Install missing packages with DNF.
# 4. Enable only required system services.
# 5. Deploy Stow packages after conflict checks.
# 6. Validate Niri configuration.
# 7. Print manual verification steps; do not hide failures.
```

Do not put workstation-specific credentials into the installer. Provide a checklist for restoring them interactively.

### 11.3 Verification script

`install/verify.sh` should check, without changing state:

- required RPM packages are installed
- `niri validate` succeeds
- dotfile links resolve into the repository
- NetworkManager and Bluetooth system services are enabled
- PipeWire and WirePlumber are active in a graphical session
- the expected portal backends are active in Niri
- Noctalia responds to `noctalia msg status`
- no duplicate notification or polkit agent is running

### 11.4 Reproduce in a fresh test environment

Test one of these before reinstalling the workstation:

1. A new local user on the current machine.
2. A Fedora 44 VM with 3D acceleration and a basic graphical login.
3. A spare drive or spare machine.

The test succeeds only if cloning the repository and running the documented bootstrap produces a usable session without copying `~/.config` wholesale.

### Gate F

- [ ] Fresh user/VM can launch Niri.
- [ ] Noctalia autostarts.
- [ ] Large-window defaults and bindings are present.
- [ ] Package manifests install all required runtime dependencies.
- [ ] Recovery instructions work from a TTY.
- [ ] Secrets are restored separately.

---

## 12. Phase 8 — Choose the final login model

There are two reasonable choices.

### Option A — Keep GDM

Advantages:

- already proven during the transition
- polished graphical login
- easy session selection
- lower migration risk

Tradeoff: GDM retains some GNOME-related dependencies even if GNOME Shell is not your desktop.

This is acceptable if “no GNOME desktop” matters more than removing every GNOME library.

### Option B — Use greetd + agreety

Fedora 44 packages `greetd`, and that package includes the terminal greeter `agreety`. This is the leaner final option.

Install it only after Niri works reliably from a TTY:

```bash
sudo dnf install greetd greetd-selinux
```

The intended session command is:

```text
niri-session
```

A typical `/etc/greetd/config.toml` uses `agreety` to authenticate and launch that command. Before enabling greetd:

1. Keep at least one working TTY.
2. Back up the current display-manager configuration.
3. Verify `niri-session` works when run after a TTY login.
4. Verify SELinux is enforcing and inspect any denials rather than disabling it.
5. Ensure only one display manager is enabled.

Do not switch display managers remotely unless an out-of-band recovery console is available.

For the leanest system, greetd is the eventual target. For the least risky system, keep GDM.

---

## 13. Phase 9 — Clean Fedora 44 minimal installation

### Recommended route

Use the Fedora Everything 44 network installer for x86_64. It permits package selection during installation. Choose the smallest normal base suitable for the hardware; do not select a full desktop environment.

The separately advertised Fedora Minimal 44 image is currently an ARM-oriented raw image, so it is not the normal x86_64 workstation installer. For an Intel/AMD workstation, Fedora Everything is the practical route.

### 13.1 Before wiping the current installation

- [ ] Gate A through Gate F are complete.
- [ ] Dotfiles repository is pushed to a remote.
- [ ] A second copy of all important data exists.
- [ ] Fedora Everything media is verified.
- [ ] Secure Boot/GPU-driver requirements are documented.
- [ ] Wi-Fi credentials or Ethernet access are available.
- [ ] SSH, GPG and password-manager recovery is documented.
- [ ] Container volumes that matter are exported.
- [ ] The old system or disk image can be recovered.
- [ ] At least one full working day is available for the cutover.

### 13.2 Installation sequence

1. Boot the verified Fedora Everything 44 installer.
2. Select a minimal/base environment without GNOME, KDE or another full desktop.
3. Configure disk encryption, partitions, hostname, locale, time zone and user.
4. Complete installation and boot to a TTY.
5. Connect through Ethernet or `nmcli`.
6. Update and reboot.
7. Install Git, clone the dotfiles repository and run the bootstrap.
8. Install the chosen login manager.
9. Start `niri-session` from a TTY once before enabling automatic graphical login.
10. Run the verification script.
11. Restore credentials and application data separately.
12. Re-run the complete Gate E hardware/integration checklist.

First boot commands:

```bash
sudo dnf upgrade --refresh
sudo systemctl enable --now firewalld.service NetworkManager.service
systemctl reboot
```

Then:

```bash
sudo dnf install git
git clone YOUR_DOTFILES_REMOTE "${HOME}/dev/nocturne"
cd "${HOME}/dev/nocturne"
./install/fedora.sh
./install/verify.sh
```

### 13.3 Minimal graphical runtime inventory

The final system still needs these layers:

| Layer | Components |
|---|---|
| Base OS | systemd, DNF, SELinux, firewalld, firmware, kernel |
| Graphics | Mesa/vendor driver, Wayland libraries, Niri |
| Legacy compatibility | `xwayland-satellite` for required X11 applications |
| Session | `niri-session`; GDM or greetd |
| Desktop shell | Noctalia |
| Portals | `xdg-desktop-portal`, GNOME backend, GTK backend |
| Audio/video | PipeWire and WirePlumber |
| Authentication | polkit agent and keyring/secret service |
| Network | NetworkManager, Wi-Fi support and Tailscale |
| Bluetooth | BlueZ plus Noctalia and/or Blueman UI |
| Storage | `udisks2`, optionally `udiskie`, file manager |
| Applications | browser, editor, terminal, notes, communication tools |
| Development host | Podman/Docker, Toolbox, Git and SSH |

### Gate G

- [ ] Machine boots without GNOME installed.
- [ ] Login launches `niri-session` reliably.
- [ ] Niri and Noctalia pass `verify.sh`.
- [ ] All Gate E checks pass again.
- [ ] SELinux remains enforcing.
- [ ] A TTY recovery path is documented and tested.

---

## 14. In-place GNOME removal: fallback, not preferred

Removing GNOME from the existing Fedora Workstation install can work, but package groups and shared dependencies make it less deterministic than a clean minimal install.

If this route is ever chosen:

1. Complete every migration gate first.
2. Make a full filesystem backup or snapshot.
3. Install and verify the final login manager before touching GDM.
4. Inspect installed environment groups.
5. Preview every removal transaction.
6. Save the proposed removal list.
7. Abort if Niri, portals, PipeWire, NetworkManager, polkit, keyring, drivers or required applications appear in the removal set.

Use DNF's non-destructive transaction preview rather than copying a generic destructive command from a guide:

```bash
dnf environment list --installed
sudo dnf remove --assumeno PACKAGE_OR_GROUP_TO_REVIEW
```

Package group names and DNF behavior can change. Determine the exact installed group on the machine at cutover time.

---

## 15. Recovery procedures

### Invalid Niri config

From a TTY:

```bash
niri validate
git -C "${HOME}/dev/nocturne" diff
git -C "${HOME}/dev/nocturne" restore stow/niri
```

If necessary, replace the symlink with the saved packaged default and start again.

### Noctalia fails

Niri should remain usable without the shell if a terminal binding exists.

```bash
tail -n 200 "${HOME}/.cache/noctalia/noctalia.log"
noctalia
noctalia msg status
```

Keep a direct terminal binding in Niri that does not depend on Noctalia.

### Portal failure

```bash
systemctl --user status xdg-desktop-portal.service
systemctl --user status xdg-desktop-portal-gnome.service
journalctl --user -b -u xdg-desktop-portal.service
journalctl --user -b -u xdg-desktop-portal-gnome.service
```

Log out and back into a proper `niri-session` after changing portal packages or configuration.

### Graphical login failure

1. Switch to a TTY with `Ctrl+Alt+F3`.
2. Log in.
3. Check the display-manager service.
4. Run `niri validate`.
5. Try `niri-session` manually.
6. Re-enable the previously working display manager if necessary.

### Last known good desktop

During Pass A, select GNOME in GDM. During Pass B, use a known-good dotfiles Git tag:

```bash
git -C "${HOME}/dev/nocturne" tag --list 'desktop-*'
git -C "${HOME}/dev/nocturne" switch --detach desktop-known-good
```

Create known-good tags only after completing the validation checklist.

---

## 16. Update policy

Use stable Fedora packages and update the system normally:

```bash
sudo dnf upgrade --refresh
```

Before a major Niri or Noctalia update:

1. Commit or stash dotfile changes.
2. Read the Fedora update notes and upstream release notes.
3. Run `niri validate` after the update.
4. Log out and back in.
5. Test launcher, lock, polkit and portals.
6. Run a short screen-sharing and suspend/resume check.

Avoid mixing stable Fedora packages with git snapshot packages unless the reason and rollback are recorded in `README.md`.

---

## 17. Definition of done

The migration is complete when:

- Fedora 44 runs without a full GNOME desktop environment.
- Niri is the only compositor/session used for normal work.
- Noctalia is the only bar, launcher, notification center and desktop shell.
- Large/full-height columns are the default workflow.
- Maximize-to-edges and fullscreen bindings are effortless.
- Portals and screen sharing work in the real meeting application.
- Bluetooth, monitors, suspend/resume and removable storage are reliable.
- VS Code, devcontainers and SSH/HPC workflows are unchanged or improved.
- The complete configuration is version-controlled without secrets.
- A clean Fedora base can be rebuilt from package manifests and bootstrap scripts.
- A TTY recovery path remains available.

The desired final architecture is:

```text
HOST — Fedora 44 minimal graphical workstation
├── OS, security, drivers and hardware services
├── Niri + Noctalia
├── browser, editor, terminal and communication apps
├── Git, SSH, Tailscale and container runtime
└── ~/dev/nocturne as the configuration source of truth

PROJECT ENVIRONMENTS — devcontainers
├── Ubuntu or project-specific userland
├── Python and compilers
├── CUDA/project libraries
└── reproducible project dependencies
```

Fedora owns the machine. Niri owns window placement. Noctalia owns the shell. The dotfiles repository owns the intent.

---

## 18. Short execution checklist

### Now: existing Fedora Workstation

- [ ] Update and reboot Fedora 44.
- [ ] Back up data, configs, package lists and recovery credentials.
- [ ] Create `~/dev/nocturne`.
- [ ] Install stable `niri`, `noctalia` and integration packages.
- [ ] Log into stock Niri once from GDM.
- [ ] Add the large-window Niri configuration.
- [ ] Autostart Noctalia.
- [ ] Stow and commit the first working config.

### Next: prove it

- [ ] Use Niri for complete development sessions.
- [ ] Validate VS Code, devcontainers and SSH/HPC.
- [ ] Validate Teams/browser screen sharing and file pickers.
- [ ] Validate Bluetooth and audio profiles.
- [ ] Validate dock, monitors and hotplug.
- [ ] Validate lock, idle and suspend/resume.
- [ ] Validate USB mount/eject and polkit.
- [ ] Reproduce the session in a fresh user or VM.

### Later: minimal Fedora cutover

- [ ] Choose GDM or greetd.
- [ ] Push and tag known-good dotfiles.
- [ ] Verify Fedora Everything installation media.
- [ ] Install a minimal Fedora 44 base without a desktop environment.
- [ ] Clone dotfiles and run the bootstrap.
- [ ] Start `niri-session` manually once.
- [ ] Enable the chosen login manager.
- [ ] Repeat the full integration checklist.

---

## 19. Primary references

- [Fedora 44 miscellaneous downloads: Fedora Minimal and Fedora Everything](https://fedoraproject.org/misc/)
- [Fedora 44 Niri package](https://packages.fedoraproject.org/pkgs/niri/niri/fedora-44.html)
- [Fedora Noctalia package](https://packages.fedoraproject.org/pkgs/noctalia/)
- [Fedora 44 greetd package](https://packages.fedoraproject.org/pkgs/greetd/greetd/fedora-44.html)
- [Niri: Getting Started](https://github.com/niri-wm/niri/wiki/Getting-Started)
- [Niri: Configuration Overview](https://github.com/niri-wm/niri/wiki/Configuration:-Overview)
- [Niri: Include Configuration](https://github.com/niri-wm/niri/wiki/Configuration:-Include)
- [Niri: Layout Configuration](https://github.com/niri-wm/niri/wiki/Configuration:-Layout)
- [Niri: Fullscreen and Maximize](https://github.com/niri-wm/niri/wiki/Fullscreen-and-Maximize)
- [Niri: Screencasting](https://github.com/niri-wm/niri/wiki/Screencasting)
- [Niri: Example systemd Setup](https://github.com/niri-wm/niri/wiki/Example-systemd-Setup)
- [Noctalia v5: Installation](https://docs.noctalia.dev/noctalia/getting-started/installation/)
- [Noctalia v5: Running the Shell](https://docs.noctalia.dev/noctalia/getting-started/running-the-shell/)
- [Noctalia v5: Configuration](https://docs.noctalia.dev/noctalia/configuration/)
- [Noctalia v5: Surface IPC](https://docs.noctalia.dev/noctalia/ipc/surfaces/)
- [Noctalia v5: Shell IPC](https://docs.noctalia.dev/noctalia/ipc/shell/)
- [Noctalia v5: Media and UI IPC](https://docs.noctalia.dev/noctalia/ipc/media-and-ui/)

