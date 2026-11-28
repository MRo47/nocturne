#!/usr/bin/env bash
set -Eeuo pipefail

# Point Zen Browser at the palette CSS Noctalia renders.
#
# Noctalia's zen-browser community template already writes the themed CSS to
# ~/.cache/noctalia/zen-browser/ on every palette change, and ships an apply.sh
# that wires it into each profile. That apply.sh only looks in ~/.config/zen
# and ~/.zen, then exits 0 -- so on a Flatpak install it silently does nothing.
# This script covers the Flatpak case instead:
#
#   1. a --filesystem override, because the rendered CSS sits outside the
#      sandbox and the profile @imports it by absolute path
#   2. the @import lines and the two prefs Firefox needs before it reads
#      userChrome.css at all
#
# Run once. The CSS itself is re-rendered by Noctalia, so a palette change
# reaches Zen on its next restart without running anything here again.
#
# Usage: install/zen-theme.sh [--dry-run] [--force]

FLATPAK_ID="app.zen_browser.zen"

# Where the template writes. template.toml uses $XDG_CACHE_HOME, so honour it.
CSS_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/noctalia/zen-browser"
CSS_CHROME="${CSS_DIR}/zen-userChrome.css"
CSS_CONTENT="${CSS_DIR}/zen-userContent.css"

# Flatpak keeps the profile tree under the app's own data directory rather than
# at ~/.zen, which is the whole reason upstream's apply.sh misses it.
PROFILE_ROOT="${HOME}/.var/app/${FLATPAK_ID}/.zen"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# This repo does not install Zen, and install/fedora.sh runs every step under
# set -e. So "Zen is not here yet" is a clean skip, not a failure -- otherwise
# a fresh machine without the Flatpak would abort the whole install.
skip() { printf '==> skipping: %s\n' "$*"; exit 0; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,20p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    command -v flatpak >/dev/null 2>&1 || skip "flatpak is not installed"
}

# The template runs on a palette change, not on demand, so a profile wired up
# before the first render would @import a file that does not exist yet.
require_rendered_css() {
    [ -f "$CSS_CHROME" ] && [ -f "$CSS_CONTENT" ] && return 0
    skip "no rendered CSS in ${CSS_DIR}
     Noctalia writes it when the palette changes. Check that theme.toml lists
     zen-browser in theme.templates.community_ids, then re-apply the palette:
       noctalia msg color-scheme-set custom \"\$(noctalia msg color-scheme-get | cut -d' ' -f2)\""
}

profiles() {
    [ -d "$PROFILE_ROOT" ] || return 0
    find "$PROFILE_ROOT" -mindepth 2 -maxdepth 2 -type f -name prefs.js -print0
}

has_override() {
    flatpak override --user --show "$FLATPAK_ID" 2>/dev/null |
        grep -qF "${CSS_DIR}:ro"
}

# The @import has to be the first rule in the file, so it is prepended and any
# previous copy of the line dropped -- same shape as upstream's apply.sh.
wire_import() {
    local target="$1" line="$2" marker="$3" tmp
    tmp="$(mktemp "${target}.tmp.XXXXXX")"
    printf '%s\n' "$line" >"$tmp"
    [ -f "$target" ] && grep -vF "$marker" "$target" >>"$tmp"
    if cmp -s "$target" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    cat "$tmp" >"$target"
    rm -f "$tmp"
}

# userChrome.css is ignored outright unless legacyUserProfileCustomizations is
# on; user.js is the only place a pref survives a Zen restart rewriting prefs.js.
wire_prefs() {
    local user_js="$1" tmp
    tmp="$(mktemp "${user_js}.tmp.XXXXXX")"
    [ -f "$user_js" ] && sed \
        -e '/toolkit\.legacyUserProfileCustomizations\.stylesheets/d' \
        -e '/devtools\.chrome\.enabled/d' \
        "$user_js" >"$tmp"
    [ -s "$tmp" ] && [ -n "$(tail -c1 "$tmp")" ] && echo >>"$tmp"
    printf '%s\n' \
        'user_pref("devtools.chrome.enabled", true);' \
        'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);' >>"$tmp"
    if cmp -s "$user_js" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    cat "$tmp" >"$user_js"
    rm -f "$tmp"
}

wire_profile() {
    local profile="$1" changed=0
    local chrome_dir="${profile}/chrome"

    mkdir -p "$chrome_dir"
    wire_import "${chrome_dir}/userChrome.css"  "@import \"${CSS_CHROME}\";" \
                'zen-browser/zen-userChrome.css'  && changed=1
    wire_import "${chrome_dir}/userContent.css" "@import \"${CSS_CONTENT}\";" \
                'zen-browser/zen-userContent.css' && changed=1
    wire_prefs  "${profile}/user.js" && changed=1

    [ "$changed" -eq 1 ]
}

already_wired() {
    [ "$force" -eq 0 ] || return 1
    has_override || return 1

    local profile found=0
    while IFS= read -r -d '' prefs; do
        profile="$(dirname "$prefs")"
        found=1
        grep -qF 'zen-browser/zen-userChrome.css' "${profile}/chrome/userChrome.css" 2>/dev/null || return 1
        grep -qF 'legacyUserProfileCustomizations' "${profile}/user.js" 2>/dev/null || return 1
    done < <(profiles)

    [ "$found" -eq 1 ]
}

main() {
    parse_args "$@"
    require_tools

    flatpak info "$FLATPAK_ID" >/dev/null 2>&1 ||
        skip "${FLATPAK_ID} is not installed (a native Zen is handled by Noctalia's own apply.sh)"

    require_rendered_css

    if already_wired; then
        log "Zen already reads ${CSS_DIR}"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        has_override ||
            log "would grant ${FLATPAK_ID} read access to ${CSS_DIR}"
        while IFS= read -r -d '' prefs; do
            log "would wire $(basename "$(dirname "$prefs")")"
        done < <(profiles)
        return 0
    fi

    if ! has_override; then
        log "granting ${FLATPAK_ID} read access to ${CSS_DIR}"
        flatpak override --user --filesystem="${CSS_DIR}:ro" "$FLATPAK_ID"
    fi

    local wired=0
    while IFS= read -r -d '' prefs; do
        wire_profile "$(dirname "$prefs")" &&
            log "wired $(basename "$(dirname "$prefs")")"
        wired=$((wired + 1))
    done < <(profiles)

    if [ "$wired" -eq 0 ]; then
        skip "no Zen profile yet under ${PROFILE_ROOT} -- launch Zen once, then re-run"
    fi

    log "done -- restart Zen to pick up the palette"
}

main "$@"
