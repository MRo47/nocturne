# nocturne

A niri + Noctalia desktop on a Fedora 44 **minimal** install: no GNOME
session, no GDM. Fedora provides the base system; this repository adds the rest:
the login screen (greetd + Noctalia Greeter), the compositor and shell, the
system services they rely on, the Flatpak apps and the theming that ties them
together. Recovery and desktop troubleshooting are in
[docs/recovery.md](docs/recovery.md).

## Fresh install

### 1. Before wiping the old system

- Push every repository under `~/dev`. Anything unpushed is lost:
  `for d in ~/dev/*/; do git -C "$d" status -sb | head -1; done`
- Refresh the USB backup and make a new secrets archive (`~/.ssh`, keyrings),
  following [docs/recovery.md](docs/recovery.md#create-it). The repository is
  private, so the SSH keys in that archive are what let the new system clone it.
- Copy `~/Videos` and `~/Pictures` (wallpapers included) to the media disk.

### 2. Install Fedora

Boot the Fedora 44 **Everything** netinstall image and choose **Minimal
Install** with no additional software. Turn on disk encryption, and create
your user as an administrator (wheel). Install over Ethernet or USB phone
tethering if you can: Wi-Fi support (`NetworkManager-wifi`) is part of what this
repository installs, so a minimal system may not join Wi-Fi from the TTY yet.

### 3. First boot: restore keys, clone

Log in on the text console.

```bash
sudo dnf install -y git gnupg2 zstd

# The USB stick, by its filesystem label.
sudo mount /dev/disk/by-label/myrons-usb /mnt

# SSH keys and the login keyring, before the first graphical login, so the
# greeter's PAM stack unlocks the restored keyring. It only opens if the
# account password is the same one it was created with.
gpg -d /mnt/secrets/<date>/secrets.tar.zst.gpg | zstd -dc | tar -C ~ -xf - .ssh .local/share/keyrings
chmod 700 ~/.ssh && chmod 600 ~/.ssh/* && chmod 644 ~/.ssh/*.pub ~/.ssh/config

git clone git@github.com:MRo47/nocturne.git ~/dev/nocturne
```

No keys at hand? Clone the bundle on the USB, then point it back at GitHub:

```bash
git clone /mnt/migration-backup/fedora-44-pre-niri/nocturne-repo.bundle ~/dev/nocturne
git -C ~/dev/nocturne remote set-url origin git@github.com:MRo47/nocturne.git
```

### 4. Run the installer

```bash
cd ~/dev/nocturne
./install/fedora.sh --dry-run    # print every action, change nothing
./install/fedora.sh
sudo reboot
```

The machine boots to Noctalia Greeter; pick the niri session.

### 5. After the first login

- Open Zen once so it creates a profile, then run `./install/fedora.sh` again.
  It wires the Noctalia palette into that profile and finds nothing else to do.
- Open Noctalia's settings → Security → Noctalia Greeter → **Sync Now**. After
  that, `auto_sync` (in `stow/noctalia/.config/noctalia/theme.toml`) pushes every
  wallpaper or palette change to the greeter. To stop it asking for a password
  each time: `sudo noctalia-greeter passwordless-sync enable "$USER"`.
- `niri msg windows`: check the App ID Chrome reports, then drop whichever of
  `com.google.Chrome` / `google-chrome` does not appear from
  `stow/niri/.config/niri/conf.d/{rules,startup}.kdl`.
- On a new monitor, run `./install/display-scale.sh` (see
  [Per-machine](#per-machine-not-in-this-repository)).
- Docker and Tailscale are installed but not switched on:
  `sudo systemctl enable --now docker tailscaled`, `sudo tailscale up`, and
  `sudo usermod -aG docker "$USER"` if docker should run without sudo.
- Once launcher, lock screen, portals, screen sharing and suspend all work, tag
  it: `git tag desktop-known-good` ([docs/recovery.md](docs/recovery.md#last-known-good-desktop)).

## What `install/fedora.sh` does

It is idempotent: a second run reports what is already in place and exits
without changing anything. System changes go through `sudo`. Nothing is started
or stopped, and the greeter takes effect on the next boot.

| Step | What it does |
|---|---|
| `install/repos.sh` | Installs `repos/*.repo` into `/etc/yum.repos.d/` and `repos/keys/` into `/etc/pki/rpm-gpg/`: VS Code, Docker CE, Tailscale, Proton VPN, and Terra filtered to `noctalia-greeter` only |
| packages | Installs missing entries from `packages/*.txt` with `sudo dnf`: base system, this laptop's firmware, niri, Noctalia, greetd, portals, keyring, PipeWire, foot, Nautilus, VS Code, Proton VPN, Docker, Tailscale, dev tools |
| prune | Removes broken links pointing into `stow/`, left behind when a package is deleted from the repository without being unstowed |
| stow | Links `stow/{bash,environment,fontconfig,foot,kanshi,niri,noctalia}` into `$HOME` |
| `~/.bashrc` | Appends the prompt hook, once, if it is not already there |
| `install/fonts.sh` | JetBrainsMono Nerd Font v3.5.1, checksum-verified |
| `install/starship.sh` | starship v1.26.0 into `~/.local/bin`, checksum-verified |
| `install/icon-theme.sh` | McMojave-circle (blue) built from a pinned commit |
| `install/flatpaks.sh` | Removes Fedora's filter from the Flathub remote (or adds Flathub), then installs `packages/flatpaks.list`: Zen, Chrome, Planify, Clapper, Obsidian, Signal |
| `install/zen-theme.sh` | Points Flatpak Zen at the palette CSS Noctalia renders |
| `install/flatpak-theme.sh` | Installs the `adw-gtk3-dark` Flatpak theme, removes old Orchis ones, and lets every Flatpak read `~/.config/gtk-{3,4}.0` so they get the Noctalia GTK colours, and sets `GDK_DEBUG=gl-no-fractional` for them (stale lines at fractional scale) |
| `install/services.sh` | Enables `gcr-ssh-agent.socket`; `stow/environment` exports `SSH_AUTH_SOCK` to match |
| `install/noctalia-state.sh` | Deletes the tables listed in it from `~/.local/state/noctalia/settings.toml`, so the handwritten `stow/noctalia` config wins (restart Noctalia after) |
| `install/noctalia-plugins.sh` | Seeds the World Clock plugin's zones from `system/noctalia-plugins/`; the plugins themselves are enabled in `stow/noctalia/.config/noctalia/plugins.toml` and Noctalia installs them |
| `install/greeter.sh` | Installs `system/greetd/config.toml`, sets up Noctalia Greeter's state and installs `system/noctalia-greeter/greeter.toml` (niri by default, lock-screen-like layout), checks that `/etc/pam.d/greetd` unlocks gnome-keyring, and enables `greetd.service` and `graphical.target` |

Each step script also runs on its own and takes `--dry-run` and `--force`.

Apps are Flatpaks except where that does not work: foot and Nautilus have no
Flatpak, and VS Code stays an RPM so its terminal and toolchains run on the host.

### Flags

| Flag | Effect |
|---|---|
| `--dry-run` | Print every action, including the `dnf` command, and change nothing |
| `--force` | Rewrite repo files and rebuild the fonts and themes even when they already match |
| `--skip-packages` | Do not call `dnf` at all: no repositories, no packages |
| `--backup-conflicts` | Move unmanaged files that stow would overwrite into `~/migration-backup/nocturne-<timestamp>/` first |
| `--allow-other-release` | Proceed on something that is not Fedora 44 |
| `--replace-dm` | Disable another enabled display manager (GDM) so greetd takes over on the next boot. Without it, the greeter step skips while one is enabled |

Without `--backup-conflicts`, a real file sitting where a stow link belongs
stops the run and is listed rather than replaced.

Running it on an existing Fedora Workstation installs everything alongside
GNOME and leaves GDM as the login screen unless `--replace-dm` is passed. GNOME
itself is not removed; the supported route is the fresh minimal install above.

### Per-machine, not in this repository

- `packages/hardware.txt` names this laptop's firmware and drivers (Intel Meteor Lake: AX211, Arc, SOF audio). Another machine needs its own list from `lspci -nn` and `lsusb`.
- `stow/niri/.config/niri/conf.d/outputs.kdl` holds this laptop's displays (panel, home BenQ, Dell); a block only applies while its output is connected. On a new monitor or machine, run `install/display-scale.sh` from inside a niri session: it shows each connected display's resolution, physical size and PPI, prompts for a scale, updates existing blocks in place and appends new ones. `stow/kanshi/.config/kanshi/config` switches between the setups on hotplug.
- The wallpaper path in `stow/noctalia/.config/noctalia/theme.toml`.
- The lock-screen avatar, `stow/noctalia/.config/noctalia/avatar.png`. It is committed, so `install/avatar.sh` only needs running when the picture changes: it crops the account picture (or a path you pass) into a 256px circular PNG. Needs `python3-pillow`.
- Noctalia's runtime state in `~/.local/state/noctalia/`, which is gitignored and wins over the stowed config at runtime.

## Upstream pins

The icon theme and the two binaries are pinned by commit or release tag with
a checksum where upstream publishes one. Bump them deliberately.

Noctalia Greeter comes from [Terra](https://terrapkg.com), because Fedora's own
repositories do not carry it yet. `repos/terra.repo` limits Terra to that one
package with `includepkgs`. Terra signs each Fedora release with its own key; the
44 and 45 keys are committed in `repos/keys/`, so a release after 45 needs its key
added first (see the comment in `repos/terra.repo`). As of 2026-11-29 neither
Fedora 45 nor Rawhide carries the greeter and no Fedora package review is open. **Once Fedora packages
`noctalia-greeter`**, delete `repos/terra.repo` and `repos/keys/RPM-GPG-KEY-terra*`.
`install/repos.sh` checks for that on every run and says so when it happens.

GTK has no theme of its own: Noctalia's `gtk3` and `gtk4` templates (enabled in
`stow/noctalia/.config/noctalia/theme.toml`) write the palette into
`~/.config/gtk-{3,4}.0/noctalia.css` on every theme change. libadwaita apps
read it directly; GTK3 apps read it through adw-gtk3-dark, which the template
selects as `gtk-theme`. Flatpaks get both via `install/flatpak-theme.sh`.
