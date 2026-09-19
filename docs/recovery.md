# Recovery

How to restore this machine from the migration USB, and how the encrypted
secrets archive is made. For desktop failures (bad niri config, Noctalia not
starting, portals, graphical login), see §15 of
`plan/fedora-44-niri-noctalia-migration.md`.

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

Then deploy the configs:

```bash
cd ~/dev/nocturne
stow --dir=stow --target="${HOME}" niri foot
niri validate
```

Stow refuses to overwrite a real directory. Move any existing
`~/.config/niri` or `~/.config/foot` aside first.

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
- `~/.mozilla` — Firefox profile
- `~/.var/app` — Flatpak application data: the Zen browser profile, Signal,
  Obsidian and the rest

Excluded on purpose: Flatpak caches, and Zen's per-site storage
(`storage/default/https+++*`), which is several gigabytes of WhatsApp,
Spotify and YouTube data that the sites rebuild after login. Extension
storage and `storage/permanent` are kept, so extension settings survive.
The cost of that exclusion: web app sessions such as WhatsApp Web log out
and need their QR code scanned again.

### Create it

Quit Zen, Signal and any other Flatpak app first. Copying a database while
it is being written produces an archive that restores to a corrupt profile.

```bash
dest="/run/media/myron/myrons-usb/secrets/$(date +%F)"
mkdir -p "${dest}"

cd ~
tar --numeric-owner \
    --exclude='.var/app/*/cache' \
    --exclude='.var/app/*/.cache' \
    --exclude='.var/app/app.zen_browser.zen/.zen/*/storage/default/https+++*' \
    --exclude='.var/app/app.zen_browser.zen/.zen/*/storage/temporary' \
    --exclude='.var/app/app.zen_browser.zen/.zen/*/storage/to-be-removed' \
    -cf - .ssh .mozilla .local/share/keyrings .var/app \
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
