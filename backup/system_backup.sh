#!/usr/bin/env bash
set -Eeuo pipefail

# Back up credentials and system config into one passphrase-encrypted archive.
#
# Usage:
#   backup/system_backup.sh encrypt OUTPUT_DIR
#   backup/system_backup.sh decrypt ARCHIVE OUTPUT_DIR
#
# encrypt writes OUTPUT_DIR/secrets-<date>.tar.zst.gpg, holding the paths listed
# below plus inventory/: vscode-extensions.txt, dnf-packages.txt and
# flatpaks.txt.
# decrypt extracts ARCHIVE into OUTPUT_DIR, which must be empty or not exist.
# Nothing is restored in place: copy what you need out of OUTPUT_DIR.

# Relative to $HOME.
HOME_PATHS=(
    .ssh
    .local/share/keyrings
    .cloudflared
    .config/gh
    .docker/config.json
    .gitconfig
    .bashrc
    .bash_history
    .claude
    .claude.json
    .config/Code/User/settings.json
)

# Relative to /. Read with sudo.
ROOT_PATHS=(
    etc/NetworkManager/system-connections
    etc/wireguard
    etc/fstab
)

partial=""
staging=""

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '4,14p' "$0" | sed 's/^# \{0,1\}//'; }

cleanup() {
    [ -z "$partial" ] || rm -f -- "$partial"
    [ -z "$staging" ] || rm -rf -- "$staging"
}
trap cleanup EXIT

require_tools() {
    local tool missing=()
    for tool in "$@"; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
}

# inventory FILE COMMAND...: save the output; warn instead of failing.
inventory() {
    local file="$1"
    shift
    if ! command -v "$1" >/dev/null 2>&1; then
        warn "$1 not found, skipping ${file##*/}"
    elif "$@" >"${file}.partial"; then
        mv -- "${file}.partial" "$file"
        log "collected ${file##*/}"
    else
        rm -f -- "${file}.partial"
        warn "$1 failed, skipping ${file##*/}"
    fi
}

encrypt() {
    local out="$1" path archive
    local -a home_found=() root_found=() status
    require_tools sudo tar zstd gpg

    mkdir -p -- "$out"
    out="$(cd -- "$out" && pwd)"
    archive="${out}/secrets-$(date +%F).tar.zst.gpg"
    [ ! -e "$archive" ] || die "already exists: ${archive}"

    # Ask for the sudo password now, so it does not collide with gpg's prompt.
    sudo -v

    for path in "${HOME_PATHS[@]}"; do
        if [ -e "${HOME}/${path}" ]; then home_found+=("$path")
        else warn "not found, skipping: ~/${path}"; fi
    done
    for path in "${ROOT_PATHS[@]}"; do
        if sudo test -e "/${path}"; then root_found+=("$path")
        else warn "not found, skipping: /${path}"; fi
    done

    staging="$(mktemp -d)"
    mkdir -- "${staging}/inventory"
    inventory "${staging}/inventory/vscode-extensions.txt" code --list-extensions
    inventory "${staging}/inventory/dnf-packages.txt" dnf repoquery --userinstalled --qf '%{name}\n'
    inventory "${staging}/inventory/flatpaks.txt" flatpak list --app --columns=application

    log "encrypting to ${archive}"
    partial="${archive}.partial"
    set +e
    sudo tar --numeric-owner -cf - \
        -C "$staging" inventory -C "$HOME" "${home_found[@]}" -C / "${root_found[@]}" \
        | zstd -q -T0 \
        | gpg --symmetric --cipher-algo AES256 \
            --s2k-mode 3 --s2k-digest-algo SHA512 --s2k-count 65011712 \
            -o "$partial"
    status=("${PIPESTATUS[@]}")
    set -e

    # tar exits 1 when a file changed while being read, which a running Claude
    # Code session causes. Anything higher is a real failure.
    [ "${status[0]}" -le 1 ] || die "tar failed (exit ${status[0]})"
    [ "${status[1]}" -eq 0 ] || die "zstd failed (exit ${status[1]})"
    [ "${status[2]}" -eq 0 ] || die "gpg failed (exit ${status[2]})"
    [ "${status[0]}" -eq 0 ] || warn "some files changed while being read"

    log "verifying (gpg may ask for the passphrase again)"
    gpg --quiet --decrypt "$partial" | zstd -dc | tar -tf - >/dev/null \
        || die "verification failed, archive discarded"
    mv -- "$partial" "$archive"
    partial=""

    log "done: ${archive}"
}

decrypt() {
    local archive="$1" out="$2"
    require_tools tar zstd gpg

    [ -f "$archive" ] || die "no such archive: ${archive}"
    [ ! -e "$out" ] || [ -d "$out" ] || die "not a directory: ${out}"
    if [ -d "$out" ] && [ -n "$(ls -A -- "$out")" ]; then
        die "output directory is not empty: ${out}"
    fi

    # The extracted files include private keys.
    (umask 077 && mkdir -p -- "$out")
    chmod 700 -- "$out"

    log "decrypting to ${out}"
    gpg --quiet --decrypt "$archive" | zstd -dc | tar -C "$out" -xpf - --no-same-owner \
        || die "decryption failed, ${out} may be incomplete"
    log "most files are hidden, list them with: ls -A ${out}"
    log "done: private keys are now unencrypted in ${out}, delete it when finished"
}

if tty_name="$(tty)"; then export GPG_TTY="$tty_name"; fi

case "${1:-}" in
    encrypt) [ "$#" -eq 2 ] || { usage >&2; exit 2; }; encrypt "$2" ;;
    decrypt) [ "$#" -eq 3 ] || { usage >&2; exit 2; }; decrypt "$2" "$3" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 2 ;;
esac
