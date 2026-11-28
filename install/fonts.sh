#!/usr/bin/env bash
set -Eeuo pipefail

# Install the Nerd Font that stow/fontconfig aliases "monospace" to.
#
# This lives here rather than in packages/*.txt because Fedora packages
# jetbrains-mono-fonts but not the Nerd-patched build, so DNF cannot supply it.
# Without this step a fresh machine stows the fontconfig alias and silently
# falls through to Noto Sans Mono.
#
# Usage: install/fonts.sh [--dry-run] [--force]

FONT_VERSION="v3.5.1"
FONT_ARCHIVE="JetBrainsMono.zip"
# From the release's SHA-256.txt. Update both together when bumping the version:
#   curl -sSL https://github.com/ryanoasis/nerd-fonts/releases/download/<tag>/SHA-256.txt | grep JetBrainsMono.zip
FONT_SHA256="fab782a66f7d3019da64f6572db9fc5d3a4bcb19f9fa13e2d8a62e3693d6396e"
# The family stow/fontconfig/.config/fontconfig/conf.d/10-monospace-jetbrainsmono.conf expects.
FONT_FAMILY="JetBrainsMono Nerd Font Mono"

FONT_URL="https://github.com/ryanoasis/nerd-fonts/releases/download/${FONT_VERSION}/${FONT_ARCHIVE}"
FONT_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/fonts/JetBrainsMono-Nerd-Font"
STAMP="${FONT_DIR}/.nerd-fonts-version"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,12p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    local missing=()
    for tool in curl unzip sha256sum fc-cache fc-list; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
}

# Idempotency: the family must be visible to fontconfig AND the stamp must
# match, so that bumping FONT_VERSION reinstalls instead of being skipped.
already_installed() {
    [ "$force" -eq 0 ] || return 1
    [ -f "$STAMP" ] || return 1
    [ "$(cat "$STAMP")" = "$FONT_VERSION" ] || return 1
    # No grep -q here: it exits on first match, SIGPIPEs tr, and pipefail then
    # fails the pipeline despite the match succeeding.
    fc-list : family | tr ',' '\n' | grep -xF "$FONT_FAMILY" >/dev/null
}

main() {
    parse_args "$@"
    require_tools

    if already_installed; then
        log "${FONT_FAMILY} ${FONT_VERSION} already installed in ${FONT_DIR}"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would download ${FONT_URL}"
        log "would verify sha256 ${FONT_SHA256}"
        log "would install *.ttf into ${FONT_DIR}"
        log "would refresh the font cache"
        return 0
    fi

    local tmp
    tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${tmp}'" EXIT

    log "downloading ${FONT_ARCHIVE} ${FONT_VERSION}"
    curl -fsSL --proto '=https' --tlsv1.2 -o "${tmp}/${FONT_ARCHIVE}" "$FONT_URL"

    log "verifying checksum"
    printf '%s  %s\n' "$FONT_SHA256" "${tmp}/${FONT_ARCHIVE}" | sha256sum -c - >/dev/null \
        || die "checksum mismatch for ${FONT_ARCHIVE}; refusing to install"

    log "extracting"
    unzip -q "${tmp}/${FONT_ARCHIVE}" -d "${tmp}/extract"

    # Copy only the font files, overwriting same-named ones. Anything else
    # already in FONT_DIR is left alone rather than wiped.
    log "installing into ${FONT_DIR}"
    mkdir -p "$FONT_DIR"
    find "${tmp}/extract" -type f -name '*.ttf' -exec cp -f {} "$FONT_DIR/" \;

    printf '%s\n' "$FONT_VERSION" >"$STAMP"

    log "refreshing font cache"
    fc-cache -f "$FONT_DIR" >/dev/null

    fc-list : family | tr ',' '\n' | grep -xF "$FONT_FAMILY" >/dev/null \
        || die "installed, but fontconfig still does not report '${FONT_FAMILY}'"

    log "done: $(fc-match monospace)"
}

main "$@"
