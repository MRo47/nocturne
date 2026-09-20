#!/usr/bin/env bash
set -Eeuo pipefail

# Build and install Orchis GTK with the GulfGlass palette.
#
# Orchis is not packaged for Fedora and has no release artifacts, so it is
# built from source against a pinned commit. Only the GTK parts are kept: the
# upstream installer also emits gnome-shell, cinnamon, xfwm4, metacity and
# plank themes, none of which niri or Noctalia read.
#
# Colours come from theme/orchis/_color-palette-gulf.scss. Upstream supports
# alternate palettes through a single file plus two lines in _tweaks.scss (see
# its own nord and dracula schemes), so no stylesheet is forked.
#
# Usage: install/gtk-theme.sh [--dry-run] [--force]

ORCHIS_REPO="https://github.com/vinceliuice/Orchis-theme.git"
# Pinned commit. Bump deliberately: upstream renames SCSS variables freely and
# theme/orchis/_color-palette-gulf.scss has to keep matching the grey ramp and
# accent names that src/_sass/_colors.scss expects.
ORCHIS_COMMIT="29975e38624ec93d8e460f8ea17129bcb68c05ef"

# -t orange   accent = $orange-light = GulfGlass mPrimary (#e95d2c)
# -c dark     only the dark variant; gsettings is set to prefer-dark
# -s standard Orchis-Dark, matching the name already in gsettings
# -l          link gtk-4.0 into ~/.config so libadwaita apps pick it up
# -f          pin the libadwaita accent. Without it, and on GNOME >= 47,
#             upstream emits "@define-color theme_selected_bg_color
#             var(--accent-bg-color);". GTK4's @define-color does not accept
#             var(), so every GTK4 app logs a parse error at startup.
ORCHIS_ARGS=(-t orange -c dark -s standard -l -f)

# install.sh folds the -t accent into the directory name.
THEME_NAME="Orchis-Orange-Dark"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PALETTE="${REPO_DIR}/theme/orchis/_color-palette-gulf.scss"
THEME_DIR="${HOME}/.themes/${THEME_NAME}"
STAMP="${THEME_DIR}/.nocturne-version"
# Reinstall when either the pin or our palette changes.
STAMP_VALUE="${ORCHIS_COMMIT}-$(sha256sum "$PALETTE" 2>/dev/null | cut -c1-12)"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,16p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

require_tools() {
    local missing=()
    for tool in git sassc sed python3; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    [ "${#missing[@]}" -eq 0 ] || die "missing required tools: ${missing[*]}"
    [ -f "$PALETTE" ] || die "palette not found: ${PALETTE}"
}

already_installed() {
    [ "$force" -eq 0 ] || return 1
    [ -f "$STAMP" ] || return 1
    [ "$(cat "$STAMP")" = "$STAMP_VALUE" ] || return 1
    [ -f "${THEME_DIR}/gtk-4.0/gtk.css" ]
}

main() {
    parse_args "$@"
    require_tools

    if already_installed; then
        log "${THEME_NAME} already built from ${ORCHIS_COMMIT} with this palette"
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would clone ${ORCHIS_REPO} at ${ORCHIS_COMMIT}"
        log "would apply $(basename "$PALETTE")"
        log "would run ./install.sh ${ORCHIS_ARGS[*]}"
        log "would recolour the bitmap assets to the GulfGlass palette"
        log "would keep only gtk-2.0, gtk-3.0 and gtk-4.0 in ${THEME_DIR}"
        return 0
    fi

    local tmp
    tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${tmp}'" EXIT

    log "cloning Orchis at ${ORCHIS_COMMIT}"
    git -C "$tmp" init -q orchis
    git -C "${tmp}/orchis" remote add origin "$ORCHIS_REPO"
    git -C "${tmp}/orchis" fetch -q --depth 1 origin "$ORCHIS_COMMIT"
    git -C "${tmp}/orchis" checkout -q FETCH_HEAD

    local src="${tmp}/orchis/src/_sass"
    log "applying GulfGlass palette"
    cp -f "$PALETTE" "${src}/_color-palette-gulf.scss"
    # install.sh copies _tweaks.scss to _tweaks-temp.scss before applying its
    # own tweaks, so the template is what has to be patched.
    sed -i "/@import/s/color-palette-default/color-palette-gulf/" "${src}/_tweaks.scss"
    sed -i "/\$colorscheme:/s/'default'/'gulf'/" "${src}/_tweaks.scss"
    grep -q "color-palette-gulf" "${src}/_tweaks.scss" \
        || die "could not point _tweaks.scss at the gulf palette; upstream layout changed"

    log "building"
    (cd "${tmp}/orchis" && ./install.sh "${ORCHIS_ARGS[@]}")

    [ -f "${THEME_DIR}/gtk-4.0/gtk.css" ] || die "build produced no ${THEME_DIR}/gtk-4.0/gtk.css"

    # A few widgets are drawn from pre-rendered bitmaps rather than CSS, so they
    # carry Orchis's stock grey ramp and ignore our palette. Recolour them.
    log "recolouring bitmap assets"
    "${REPO_DIR}/theme/orchis/recolor-assets.py" \
        "${THEME_DIR}/gtk-4.0/assets" "${THEME_DIR}/gtk-3.0/assets"

    # Drop the desktop-environment themes. niri draws its own decorations and
    # Noctalia styles its own panels, so only the GTK stylesheets are used.
    log "removing non-GTK theme parts"
    rm -rf "${THEME_DIR}/gnome-shell" "${THEME_DIR}/cinnamon" "${THEME_DIR}/xfwm4" \
           "${THEME_DIR}/metacity-1" "${THEME_DIR}/plank"
    rm -rf "${HOME}/.themes/${THEME_NAME}-hdpi" "${HOME}/.themes/${THEME_NAME}-xhdpi"

    printf '%s\n' "$STAMP_VALUE" >"$STAMP"

    log "setting gsettings"
    gsettings set org.gnome.desktop.interface gtk-theme "$THEME_NAME"
    gsettings set org.gnome.desktop.interface color-scheme prefer-dark

    log "done: ${THEME_DIR} (restart GTK apps to pick it up)"
}

main "$@"
