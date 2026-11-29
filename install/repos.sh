#!/usr/bin/env bash
set -Eeuo pipefail

# Install the third-party DNF repositories this setup needs, and their keys.
#
#   repos/*.repo      -> /etc/yum.repos.d/
#   repos/keys/*      -> /etc/pki/rpm-gpg/   (keys a .repo refers to by file://)
#
# Currently: VS Code (Microsoft), Docker CE, Tailscale, Proton VPN, and Terra
# filtered down to noctalia-greeter (see the comments in repos/terra.repo).
#
# A file is only written when its content differs. A differing file already in
# /etc/yum.repos.d/ -- one a vendor package or a previous install put there -- is
# copied aside as <name>.nocturne-bak-<timestamp> first; dnf ignores anything
# not ending in .repo, so the backup stays inert.
#
# Also reports when Fedora's own repositories start shipping noctalia-greeter,
# which is the signal to drop repos/terra.repo.
#
# Needs sudo. install/fedora.sh runs this before installing packages.
#
# Usage: install/repos.sh [--dry-run] [--force]

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_REPOS="${REPO_DIR}/repos"
SRC_KEYS="${REPO_DIR}/repos/keys"
DST_REPOS="/etc/yum.repos.d"
DST_KEYS="/etc/pki/rpm-gpg"
STAMP="$(date +%Y%m%d-%H%M%S)"

dry_run=0
force=0

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '4,22p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

run() {
    if [ "$dry_run" -eq 1 ]; then
        note "would run: $*"
    else
        "$@"
    fi
}

# Copy one file into a root-owned directory when it is missing or different.
# Returns 0 when it wrote (or would write), 1 when the target already matched.
place() {
    local src="$1" dst="$2"
    if [ "$force" -eq 0 ] && [ -f "$dst" ] && cmp -s "$src" "$dst"; then
        return 1
    fi
    if [ -f "$dst" ] && ! cmp -s "$src" "$dst"; then
        log "replacing ${dst} (old copy kept as $(basename "$dst").nocturne-bak-${STAMP})"
        run sudo cp -p "$dst" "${dst}.nocturne-bak-${STAMP}"
    else
        log "installing ${dst}"
    fi
    run sudo install -m 0644 -o root -g root "$src" "$dst"
}

# terra-release owns its own /etc/yum.repos.d/terra.repo, without the
# includepkgs filter. With both present, the next dnf upgrade of terra-release
# would silently drop the filter, so refuse rather than fight it.
check_terra_release() {
    rpm -q --quiet terra-release || return 0
    die "terra-release is installed and owns ${DST_REPOS}/terra.repo without the
       includepkgs=noctalia-greeter filter. Remove it first:
         sudo dnf remove terra-release"
}

install_keys() {
    local key changed=0
    [ -d "$SRC_KEYS" ] || return 0
    for key in "$SRC_KEYS"/*; do
        [ -f "$key" ] || continue
        place "$key" "${DST_KEYS}/$(basename "$key")" && changed=1
    done
    [ "$changed" -eq 1 ] || log "repository keys already in ${DST_KEYS}"
}

install_repos() {
    local repo changed=0
    for repo in "$SRC_REPOS"/*.repo; do
        [ -f "$repo" ] || continue
        place "$repo" "${DST_REPOS}/$(basename "$repo")" && changed=1
    done
    [ "$changed" -eq 1 ] || log "repository files already in ${DST_REPOS}"
}

# The TODO in repos/terra.repo, checked rather than remembered. Metadata may
# need fetching, so a failed query is just "unknown", never an error.
check_fedora_greeter() {
    local found
    found="$(dnf -q repoquery --repo=fedora --repo=updates \
                 --qf '%{name}-%{version}\n' noctalia-greeter 2>/dev/null || true)"
    [ -n "$found" ] || return 0
    log "Fedora now ships ${found%%$'\n'*}"
    note "repos/terra.repo and repos/keys/RPM-GPG-KEY-terra* can be deleted;"
    note "then: sudo rm ${DST_REPOS}/terra.repo"
}

main() {
    parse_args "$@"
    command -v dnf >/dev/null 2>&1 || die "dnf not found; this is for Fedora"

    check_terra_release
    install_keys
    install_repos
    check_fedora_greeter
}

main "$@"
