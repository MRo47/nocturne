#!/usr/bin/env bash
set -Eeuo pipefail

# Build and install Orchis GTK recoloured to one of our palettes.
#
# Orchis is not packaged for Fedora and has no release artifacts, so it is
# built from source against a pinned commit. Only the GTK parts are kept: the
# upstream installer also emits gnome-shell, cinnamon, xfwm4, metacity and
# plank themes, none of which niri or Noctalia read.
#
# Colours come from theme/orchis/_color-palette-<name>.scss. Upstream supports
# alternate palettes through a single file plus two lines in _tweaks.scss (see
# its own nord and dracula schemes), so no stylesheet is forked.
#
# The palette follows Noctalia: custom_palette = "IcelandGlass" in
# stow/noctalia/.config/noctalia/theme.toml selects the name "iceland".
# --palette overrides that for one run. For a name, a hand-written
# theme/orchis/_color-palette-<name>.scss is used when there is one; otherwise
# theme/orchis/generate-palette.py derives it from the Noctalia palette JSON
# (stow/noctalia/.config/noctalia/palettes/<Name>Glass.json), so any Noctalia
# palette gets a matching GTK theme.
#
# Usage: install/gtk-theme.sh [--palette NAME] [--dry-run] [--force]

ORCHIS_REPO="https://github.com/vinceliuice/Orchis-theme.git"
# Pinned commit. Bump deliberately: upstream renames SCSS variables freely and
# theme/orchis/_color-palette-*.scss have to keep matching the grey ramp and
# accent names that src/_sass/_colors.scss expects.
ORCHIS_COMMIT="29975e38624ec93d8e460f8ea17129bcb68c05ef"

# -t ACCENT   read from the palette's "// orchis-accent:" line, so the
#             accent slot it fills (e.g. $teal-light) is the palette's mPrimary
# -c dark     only the dark variant; gsettings is set to prefer-dark
# -s standard Orchis-Dark, matching the name already in gsettings
# -l          link gtk-4.0 into ~/.config so libadwaita apps pick it up
# -f          pin the libadwaita accent. Without it, and on GNOME >= 47,
#             upstream emits "@define-color theme_selected_bg_color
#             var(--accent-bg-color);". GTK4's @define-color does not accept
#             var(), so every GTK4 app logs a parse error at startup.
ORCHIS_FIXED_ARGS=(-c dark -s standard -l -f)

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NOCTALIA_DIR="${REPO_DIR}/stow/noctalia/.config/noctalia"
ORCHIS_DIR="${REPO_DIR}/theme/orchis"

# Scratch space for the clone and any generated palette; set up in main.
WORK_DIR=""

# Set by resolve_palette.
palette_name=""
palette_source=""   # what the palette came from, for the log
PALETTE=""
ACCENT=""
THEME_NAME=""
THEME_DIR=""
STAMP=""
STAMP_VALUE=""

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            --palette)
                [ "$#" -ge 2 ] || die "--palette needs a name (e.g. iceland)"
                palette_name="$2"; shift ;;
            -h|--help) sed -n '3,24p' "$0"; exit 0 ;;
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
}

# Print the Noctalia palette JSON whose name, lowercased with "Glass" dropped,
# is $1 (so "apple" finds palettes/AppleGlass.json). Prints nothing if none.
noctalia_json_for() {
    local f stem
    for f in "${NOCTALIA_DIR}"/palettes/*.json; do
        [ -f "$f" ] || continue
        stem="$(basename "$f" .json)"
        stem="$(printf '%s' "${stem%Glass}" | tr '[:upper:]' '[:lower:]')"
        if [ "$stem" = "$1" ]; then
            printf '%s\n' "$f"
            return 0
        fi
    done
}

# Pick the palette name (--palette, else Noctalia's custom_palette with "Glass"
# dropped and lowercased), find or generate its Orchis palette, and derive
# everything named after it.
resolve_palette() {
    if [ -z "$palette_name" ]; then
        local noctalia
        noctalia="$(sed -n 's/^custom_palette *= *"\([^"]*\)".*/\1/p' \
            "${NOCTALIA_DIR}/theme.toml" | head -n1)"
        [ -n "$noctalia" ] || die "no custom_palette in ${NOCTALIA_DIR}/theme.toml; pass --palette"
        palette_name="$(printf '%s' "${noctalia%Glass}" | tr '[:upper:]' '[:lower:]')"
    fi

    PALETTE="${ORCHIS_DIR}/_color-palette-${palette_name}.scss"
    if [ -f "$PALETTE" ]; then
        palette_source="$(basename "$PALETTE")"
    else
        local json
        json="$(noctalia_json_for "$palette_name")"
        [ -n "$json" ] || die "no ${PALETTE##*/} and no Noctalia palette named '${palette_name}' in ${NOCTALIA_DIR}/palettes"
        PALETTE="${WORK_DIR}/_color-palette-${palette_name}.scss"
        "${ORCHIS_DIR}/generate-palette.py" "$json" -o "$PALETTE"
        palette_source="generated from $(basename "$json")"
    fi

    ACCENT="$(sed -n 's|^// *orchis-accent: *\([a-z]*\).*|\1|p' "$PALETTE" | head -n1)"
    [ -n "$ACCENT" ] || die "${PALETTE} has no '// orchis-accent: NAME' line"

    # install.sh folds the -t accent into the directory name; its default
    # (blue) accent gets no name of its own.
    if [ "$ACCENT" = default ]; then
        THEME_NAME="Orchis-Dark"
    else
        THEME_NAME="Orchis-${ACCENT^}-Dark"
    fi
    THEME_DIR="${HOME}/.themes/${THEME_NAME}"
    STAMP="${THEME_DIR}/.nocturne-version"
    # Reinstall when the pin, the palette choice, its colours or the bitmap
    # recolouring change.
    STAMP_VALUE="${ORCHIS_COMMIT}-${palette_name}-$(cat "$PALETTE" "${ORCHIS_DIR}/recolor-assets.py" | sha256sum | cut -c1-12)"
}

# The theme may already be built but not selected, e.g. after switching back
# to a palette that was built before.
select_theme() {
    if [ "$dry_run" -eq 1 ]; then
        log "would set gtk-theme to ${THEME_NAME} and link its gtk-4.0 into ~/.config"
        return 0
    fi
    gsettings set org.gnome.desktop.interface gtk-theme "$THEME_NAME"
    gsettings set org.gnome.desktop.interface color-scheme prefer-dark
    # Mirror what install.sh -l does, so libadwaita apps follow too.
    mkdir -p "${HOME}/.config/gtk-4.0"
    local f
    for f in gtk.css gtk-dark.css assets; do
        ln -sfn "${THEME_DIR}/gtk-4.0/${f}" "${HOME}/.config/gtk-4.0/${f}"
    done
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

    WORK_DIR="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '${WORK_DIR}'" EXIT

    resolve_palette
    local orchis_args=(-t "$ACCENT" "${ORCHIS_FIXED_ARGS[@]}")

    if already_installed; then
        log "${THEME_NAME} already built from ${ORCHIS_COMMIT} with the ${palette_name} palette"
        select_theme
        return 0
    fi

    if [ "$dry_run" -eq 1 ]; then
        log "would clone ${ORCHIS_REPO} at ${ORCHIS_COMMIT}"
        log "would apply the ${palette_name} palette (${palette_source})"
        log "would run ./install.sh ${orchis_args[*]}"
        log "would recolour the bitmap assets to the ${palette_name} palette"
        log "would keep only gtk-2.0, gtk-3.0 and gtk-4.0 in ${THEME_DIR}"
        select_theme
        return 0
    fi

    local tmp="$WORK_DIR"

    log "cloning Orchis at ${ORCHIS_COMMIT}"
    git -C "$tmp" init -q orchis
    git -C "${tmp}/orchis" remote add origin "$ORCHIS_REPO"
    git -C "${tmp}/orchis" fetch -q --depth 1 origin "$ORCHIS_COMMIT"
    git -C "${tmp}/orchis" checkout -q FETCH_HEAD

    local src="${tmp}/orchis/src/_sass"
    log "applying ${palette_name} palette"
    cp -f "$PALETTE" "${src}/_color-palette-${palette_name}.scss"
    # install.sh copies _tweaks.scss to _tweaks-temp.scss before applying its
    # own tweaks, so the template is what has to be patched.
    sed -i "/@import/s/color-palette-default/color-palette-${palette_name}/" "${src}/_tweaks.scss"
    sed -i "/\$colorscheme:/s/'default'/'${palette_name}'/" "${src}/_tweaks.scss"
    grep -q "color-palette-${palette_name}" "${src}/_tweaks.scss" \
        || die "could not point _tweaks.scss at the ${palette_name} palette; upstream layout changed"

    log "building"
    (cd "${tmp}/orchis" && ./install.sh "${orchis_args[@]}")

    [ -f "${THEME_DIR}/gtk-4.0/gtk.css" ] || die "build produced no ${THEME_DIR}/gtk-4.0/gtk.css"

    # A few widgets are drawn from pre-rendered bitmaps rather than CSS, so they
    # carry Orchis's stock grey ramp and ignore our palette. Recolour them.
    log "recolouring bitmap assets"
    "${REPO_DIR}/theme/orchis/recolor-assets.py" --palette "$PALETTE" \
        "${THEME_DIR}/gtk-4.0/assets" "${THEME_DIR}/gtk-3.0/assets"

    # Drop the desktop-environment themes. niri draws its own decorations and
    # Noctalia styles its own panels, so only the GTK stylesheets are used.
    log "removing non-GTK theme parts"
    rm -rf "${THEME_DIR}/gnome-shell" "${THEME_DIR}/cinnamon" "${THEME_DIR}/xfwm4" \
           "${THEME_DIR}/metacity-1" "${THEME_DIR}/plank"
    rm -rf "${HOME}/.themes/${THEME_NAME}-hdpi" "${HOME}/.themes/${THEME_NAME}-xhdpi"

    printf '%s\n' "$STAMP_VALUE" >"$STAMP"

    log "setting gsettings"
    select_theme

    log "done: ${THEME_DIR} (restart GTK apps to pick it up)"
}

main "$@"
