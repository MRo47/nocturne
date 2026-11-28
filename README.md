# nocturne

Fedora 44 Niri + Noctalia workstation dotfiles. Recovery and desktop
troubleshooting are in [docs/recovery.md](docs/recovery.md).

## Install on another Fedora 44 machine

```bash
sudo dnf install -y git
git clone <this repo> ~/dev/nocturne
cd ~/dev/nocturne
./install/fedora.sh --dry-run    # print every action, change nothing
./install/fedora.sh
```

`install/fedora.sh` installs the declared packages, stows the dotfiles, and
runs the install steps in order. It is idempotent: a second run reports
what is already in place and exits without changing anything.

### What it covers today

The session and its appearance. It installs the DNF packages declared in
`packages/*.txt` -- niri and Noctalia among them -- writes inside `$HOME`, and
sets one gsettings key (the icon theme). The only service it enables is the per-user SSH agent
socket. It does **not** configure the display manager or touch anything else
about the system; those are still done by hand.
niri's own RPM ships `/usr/share/wayland-sessions/niri.desktop`, so the session
turns up at the login screen without this repository touching the DM.

| Step | What it does |
|---|---|
| packages | Installs missing entries from `packages/*.txt` with `sudo dnf`, including niri, Noctalia, foot, fuzzel and the helpers the binds call |
| prune | Removes broken links pointing into `stow/`, left behind when a package is deleted from the repository without being unstowed |
| stow | Links `stow/{bash,environment,fontconfig,foot,kanshi,niri,noctalia}` into `$HOME` |
| `~/.bashrc` | Appends the prompt hook, once, if it is not already there |
| `install/fonts.sh` | JetBrainsMono Nerd Font v3.5.1, checksum-verified |
| `install/starship.sh` | starship v1.26.0 into `~/.local/bin`, checksum-verified |
| `install/icon-theme.sh` | McMojave-circle (blue) built from a pinned commit |
| `install/zen-theme.sh` | Points Flatpak Zen at the palette CSS Noctalia renders |
| `install/flatpak-theme.sh` | Installs the `adw-gtk3-dark` Flatpak theme, removes old Orchis ones, and lets every Flatpak read `~/.config/gtk-{3,4}.0` so they get the Noctalia GTK colours |
| `install/services.sh` | Enables `gcr-ssh-agent.socket`; `stow/environment` exports `SSH_AUTH_SOCK` to match (log out and in once) |
| `install/noctalia-state.sh` | Deletes the tables listed in it from `~/.local/state/noctalia/settings.toml`, so the handwritten `stow/noctalia` config wins (restart Noctalia after) |

Each step script also runs on its own and takes `--dry-run` and `--force`.

### Flags

| Flag | Effect |
|---|---|
| `--dry-run` | Print every action, including the `dnf` command, and change nothing |
| `--force` | Rebuild the fonts and themes even when the pins already match |
| `--skip-packages` | Do not call `dnf` at all |
| `--backup-conflicts` | Move unmanaged files that stow would overwrite into `~/migration-backup/nocturne-<timestamp>/` first |
| `--allow-other-release` | Proceed on something that is not Fedora 44 |

Without `--backup-conflicts`, a real file sitting where a stow link belongs
stops the run and is listed rather than replaced.

### Per-machine, not in this repository

- `stow/niri/.config/niri/conf.d/outputs.kdl` holds this laptop's displays (panel, home BenQ, Dell); a block only applies while its output is connected. On a new monitor or machine, run `install/display-scale.sh` from inside a niri session: it shows each connected display's resolution, physical size and PPI, prompts for a scale, updates existing blocks in place and appends new ones. `stow/kanshi/.config/kanshi/config` switches between the setups on hotplug.
- The wallpaper path in `stow/noctalia/.config/noctalia/theme.toml`.
- The lock-screen avatar, `stow/noctalia/.config/noctalia/avatar.png`. It is committed, so `install/avatar.sh` only needs running when the picture changes: it crops the account picture (or a path you pass) into a 256px circular PNG. Needs `python3-pillow`.
- Noctalia's runtime state in `~/.local/state/noctalia/`, which is gitignored and wins over the stowed config at runtime.

## Upstream pins

The icon theme and the two binaries are pinned by commit or release tag with
a checksum where upstream publishes one. Bump them deliberately.

GTK has no theme of its own: Noctalia's `gtk3` and `gtk4` templates (enabled in
`stow/noctalia/.config/noctalia/theme.toml`) write the palette into
`~/.config/gtk-{3,4}.0/noctalia.css` on every theme change. libadwaita apps
read it directly; GTK3 apps read it through adw-gtk3-dark, which the template
selects as `gtk-theme`. Flatpaks get both via `install/flatpak-theme.sh`.
