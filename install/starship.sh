#!/usr/bin/env bash
set -Eeuo pipefail

# Install the starship prompt binary.
#
# This lives here rather than in packages/*.txt because Fedora 44 does not
# package starship at all. Without it, stow/bash deploys a terminal-setup.sh
# whose last line is `eval "$(starship init bash)"`, and every new shell opens
# with a `starship: command not found` error.
#
# The prompt itself is configured by stow/bash/.config/starship.toml and needs
# the Nerd Font from install/fonts.sh for its git branch glyph.
#
# Usage: install/starship.sh [--dry-run] [--force]

STARSHIP_VERSION="v1.26.0"
STARSHIP_ARCHIVE="starship-x86_64-unknown-linux-gnu.tar.gz"
# From the release's own .sha256 file. Update both together when bumping:
#   curl -sSL https://github.com/starship/starship/releases/download/<tag>/starship-x86_64-unknown-linux-gnu.tar.gz.sha256
STARSHIP_SHA256="321f0dd7af8340a5f2e6a8fec6538a04f617486f9ec70d878f91c09cd8deef22"

STARSHIP_URL="https://github.com/starship/starship/releases/download/${STARSHIP_VERSION}/${STARSHIP_ARCHIVE}"
BIN_DIR="${HOME}/.local/bin"
BIN="${BIN_DIR}/starship"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,15p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    local missing=()
    for tool in curl tar sha256sum; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
    # Only x86_64 checksums are pinned; another arch would silently install a
    # binary that cannot run.
    [ "$(uname -m)" = "x86_64" ] || die "unsupported architecture: $(uname -m)"
}

# Ask the binary rather than keeping a stamp file: it is a single executable,
# and the version it reports is the thing that has to be right.
version_matches() {
    [ -x "$BIN" ] || return 1
    [ "$("$BIN" --version 2>/dev/null | awk 'NR==1 {print $2}')" = "${STARSHIP_VERSION#v}" ]
}

already_installed() {
    [ "$force" -eq 0 ] || return 1
    version_matches
}

main() {
    parse_args "$@"
    require_tools

    if already_installed; then
        log "starship ${STARSHIP_VERSION} already installed at ${BIN}"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would download ${STARSHIP_URL}"
        log "would verify sha256 ${STARSHIP_SHA256}"
        log "would install the binary as ${BIN}"
        return 0
    fi

    local tmp
    tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${tmp}'" EXIT

    log "downloading starship ${STARSHIP_VERSION}"
    curl -fsSL --proto '=https' --tlsv1.2 -o "${tmp}/${STARSHIP_ARCHIVE}" "$STARSHIP_URL"

    log "verifying checksum"
    printf '%s  %s\n' "$STARSHIP_SHA256" "${tmp}/${STARSHIP_ARCHIVE}" | sha256sum -c - >/dev/null \
        || die "checksum mismatch for ${STARSHIP_ARCHIVE}; refusing to install"

    log "extracting"
    tar -xzf "${tmp}/${STARSHIP_ARCHIVE}" -C "$tmp" starship

    # Install to a temporary name and move it into place, so a shell that is
    # mid-prompt never sees a half-written binary.
    log "installing into ${BIN_DIR}"
    mkdir -p "$BIN_DIR"
    install -m755 "${tmp}/starship" "${BIN}.new"
    mv -f "${BIN}.new" "$BIN"

    # version_matches, not already_installed: --force sets that one to false.
    version_matches || die "installed, but ${BIN} does not report ${STARSHIP_VERSION#v}"

    log "done: $("$BIN" --version | head -1)"
}

main "$@"
