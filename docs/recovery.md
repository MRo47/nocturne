# Recovery

How to restore this machine from the migration USB, and how the encrypted
secrets archive is made. For desktop failures (bad niri config, Noctalia not
starting, portals, the greeter), see [Desktop failures](#desktop-failures)
at the end. A full reinstall follows the [README](../README.md#fresh-install).

## What is on the USB

```
<usb>/
├── migration-backup/fedora-44-pre-niri/   not encrypted
│   ├── README.txt                         inventory of this folder
│   ├── SHA256SUMS
│   ├── *.txt, dconf.ini                   package, unit, hardware inventories
│   ├── config.tar.zst                     ~/.config as of the snapshot
│   ├── local-share.tar.zst                ~/.local/share as of the snapshot
│   ├── niri-default-config.kdl            packaged niri default
│   ├── niri-before-stow/                  ~/.config/niri before stow
│   ├── nocturne-repo.bundle               this repo, full git history
│   └── nocturne-worktree.tar.zst          this repo as a plain archive
└── secrets/<date>/                        encrypted, passphrase required
    ├── secrets.tar.zst.gpg
    └── CONTENTS.txt
```

The passphrase is in the password manager. It is never written to the USB.

## Verify before trusting a backup

```bash
cd <usb>/migration-backup/fedora-44-pre-niri
sha256sum -c SHA256SUMS
```

## Restore the dotfiles repository

```bash
git clone <usb>/migration-backup/fedora-44-pre-niri/nocturne-repo.bundle ~/dev/nocturne
```

If git is unavailable, use the plain archive instead:

```bash
tar -C ~/dev -xf <usb>/migration-backup/fedora-44-pre-niri/nocturne-worktree.tar.zst
```

Then deploy everything:

```bash
cd ~/dev/nocturne
./install/fedora.sh --dry-run
./install/fedora.sh --backup-conflicts
niri validate
noctalia config validate
```

Stow refuses to overwrite a real file or directory. `--backup-conflicts` moves
those under `~/migration-backup/` first; without it the run stops and lists them.

## Restore an unencrypted snapshot archive

These extract into `$HOME` and overwrite matching paths, so extract to a
scratch directory first and copy out only what is needed:

```bash
mkdir -p /tmp/restore
tar -C /tmp/restore -xf <usb>/migration-backup/fedora-44-pre-niri/config.tar.zst
```

## The encrypted secrets archive

### What goes in it

- `~/.ssh` — private keys and host config
- `~/.local/share/keyrings` — GNOME keyring, the login keyring

Nothing else. Under a megabyte, because everything else on this machine is
restored from somewhere that already holds it:

| Data | Restored from |
|---|---|
| Zen browser: bookmarks, history, passwords, extensions | Mozilla Sync |
| Obsidian notes | `github.com/MRo47/notes` |
| Source code | GitHub, once every repo is pushed |
| Flatpak apps: TickTick, Planify, Spotube, FeedFlow | Their own accounts |
| App preferences (GIMP, Inkscape, kdenlive, …) | Reinstall and set again |

Known and accepted losses on a rebuild: site logins and cookies, browser
extension settings, Zen's workspace layout, and Signal Desktop's local
message history and attachments, since a re-linked desktop only pulls
limited history from the phone.

Because the browser is not in here, the Mozilla account credentials and its
recovery key are what restore it. Keep them in the password manager.

Not covered by this archive or by any remote: `~/Videos` (95 GB),
`~/Pictures` (2.7 GB), and any repo in `~/dev` with unpushed commits.
The media goes to a separate larger disk, handled outside this runbook.
The repos are fixed by pushing them, not by backing them up.

### Create it

```bash
dest="/run/media/myron/myrons-usb/secrets/$(date +%F)"
mkdir -p "${dest}"

cd ~
tar --numeric-owner -cf - .ssh .local/share/keyrings \
  | zstd -3 -T0 \
  | gpg --symmetric --cipher-algo AES256 \
        --s2k-mode 3 --s2k-digest-algo SHA512 --s2k-count 65011712 \
        -o "${dest}/secrets.tar.zst.gpg"
```

GPG asks for the passphrase twice. The `--s2k-*` options make guessing that
passphrase expensive, which is what protects a stick that gets lost.

Then record what it holds and checksum it:

```bash
cd "${dest}"
sha256sum secrets.tar.zst.gpg > SHA256SUMS
```

### Verify it immediately

An unverified backup is not a backup. This decrypts and lists the contents
without writing anything to disk:

```bash
gpg -d "${dest}/secrets.tar.zst.gpg" | zstd -dc | tar -tvf - | less
```

### Decrypt and restore

List first, then restore only what is needed. Extract to a scratch
directory rather than straight into `$HOME`:

```bash
mkdir -p /tmp/restore
gpg -d secrets.tar.zst.gpg | zstd -dc | tar -C /tmp/restore -xf -
```

Restore a single subtree directly:

```bash
gpg -d secrets.tar.zst.gpg | zstd -dc | tar -C ~ -xf - .ssh
```

Extract one file:

```bash
gpg -d secrets.tar.zst.gpg | zstd -dc | tar -C /tmp/restore -xf - .ssh/config
```

### After restoring

SSH refuses to use keys that others can read:

```bash
chmod 700 ~/.ssh
chmod 600 ~/.ssh/* 
chmod 644 ~/.ssh/*.pub ~/.ssh/config
```

Flatpak apps must be closed while their data under `~/.var/app` is replaced.

The GNOME keyring only unlocks with the login password that was in use when
it was written. If that password has changed, the restored keyring stays
locked and the secrets in it are unrecoverable; set them up again instead.

## Refresh the backup after config changes

The repo is the source of truth for configuration, so re-bundle it after
committing:

```bash
b=/run/media/myron/myrons-usb/migration-backup/fedora-44-pre-niri
git -C ~/dev/nocturne bundle create "$b/nocturne-repo.bundle" --all
git -C ~/dev/nocturne bundle verify "$b/nocturne-repo.bundle"
(cd "$b" && sha256sum *.txt *.ini *.zst *.bundle *.kdl > SHA256SUMS)
```

## Desktop failures

### Invalid niri config

From a TTY:

```bash
niri validate
git -C ~/dev/nocturne diff
git -C ~/dev/nocturne restore stow/niri
```

### Noctalia fails

niri stays usable without the shell: Mod+Return opens foot directly.

```bash
tail -n 200 ~/.cache/noctalia/noctalia.log
noctalia msg status
noctalia            # run in the foreground to see the error
```

### Portal failure

```bash
systemctl --user status xdg-desktop-portal.service xdg-desktop-portal-gnome.service
journalctl --user -b -u xdg-desktop-portal.service -u xdg-desktop-portal-gnome.service
```

Log out and back into `niri-session` after changing portal packages or
configuration.

### Greeter failure

greetd runs Noctalia Greeter on tty1 (`system/greetd/config.toml`,
installed by `install/greeter.sh`). A black screen or a greeter that keeps
restarting:

1. Switch to a TTY with `Ctrl+Alt+F3` and log in.
2. Read the logs. The greeter and its compositor log to the journal (syslog):

   ```bash
   systemctl status greetd.service
   journalctl -b -u greetd.service
   journalctl -b | grep -i noctalia-greeter
   sudo ls -l /var/lib/noctalia-greeter    # greetd:greetd, mode 0750
   ```

3. Start niri without the greeter: `niri-session`.
4. Fall back to greetd's own text greeter, which needs nothing from Noctalia:

   ```bash
   sudo sed -i 's|^command = .*|command = "agreety --cmd niri-session"|' /etc/greetd/config.toml
   sudo systemctl restart greetd.service
   ```

   Rerun `./install/greeter.sh --force` to restore the Noctalia one.

A wrong wallpaper or palette on the greeter is a sync problem, not a login
one: Noctalia settings → Security → Noctalia Greeter → Sync Now.

### Keyring locked after login

Signal, VS Code or Chrome asking for the keyring password means PAM did not
unlock it. `install/greeter.sh` reports whether `/etc/pam.d/greetd` calls
`pam_gnome_keyring.so` for both `auth` and `session`, and `gnome-keyring-pam` has
to be installed for those lines to do anything. A keyring restored from backup
only unlocks if its password matches the current login password.

### Graphical login failure

1. Switch to a TTY with `Ctrl+Alt+F3` and log in.
2. Check `systemctl status greetd.service`, and that
   `readlink /etc/systemd/system/display-manager.service` points at it.
3. Run `niri validate`.
4. Try `niri-session` by hand.

### Last known good desktop

Tag a commit once the desktop has been checked end to end, then return to it
when a change breaks the session:

```bash
git -C ~/dev/nocturne tag desktop-known-good
git -C ~/dev/nocturne switch --detach desktop-known-good
```

## Before a major niri or Noctalia update

1. Commit or stash dotfile changes.
2. Read the Fedora update notes and upstream release notes.
3. `sudo dnf upgrade --refresh`, then `niri validate`.
4. Log out and back in.
5. Test the launcher, lock screen, polkit and portals, then a short
   screen-share and a suspend/resume.
