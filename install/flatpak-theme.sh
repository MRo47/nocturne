#!/usr/bin/env bash
set -Eeuo pipefail

# Give Flatpak apps the same GTK look as the host.
#
# On the host, GTK is adw-gtk3-dark (packages/desktop.txt) coloured by the CSS
# Noctalia's gtk3/gtk4 templates write to ~/.config/gtk-{3,4}.0/noctalia.css.
# A Flatpak sees neither:
#
#   1. Host themes are invisible in the sandbox. Flatpak instead loads the
#      org.gtk.Gtk3theme.<name> extension matching the host's gtk-theme
#      setting, so adw-gtk3-dark needs its Flathub extension. Without it,
#      GTK3 apps (and Flutter ones such as LocalSend, which read the theme
#      name to pick light or dark) fall back to light Adwaita.
#   2. ~/.config/gtk-{3,4}.0 is outside the sandbox, so the palette CSS needs a
#      read-only --filesystem override, applied to every app.
#   3. GDK_DEBUG=gl-no-fractional for every app. On a fractionally scaled output
#      (the BenQ at 1.2) GTK 4 leaves 1px stale lines at the edges of partial
#      redraws -- seen in Clapper on the GNOME 47 runtime, where niri's focus
#      ring shows through them. GTK then renders at the next whole scale and
#      niri scales it down. GDK_DEBUG is ignored by non-GTK apps. Host apps
#      (GTK 4.22, e.g. Nautilus) never showed the lines, so this stays
#      Flatpak-only; drop it once Flatpak runtimes ship a fixed GTK.
#
# Also removes Gtk3theme extensions left over from the old Orchis build, which
# nothing selects any more.
#
# Run once. Noctalia re-renders the CSS on every palette change, and the
# override exposes the directory, so new palettes reach Flatpaks on restart.
#
# Usage: install/flatpak-theme.sh [--dry-run] [--force]

THEME_EXT="org.gtk.Gtk3theme.adw-gtk3-dark"
REMOTE="flathub"
# Stale extensions from the Orchis era. Matched by prefix.
STALE_PREFIX="org.gtk.Gtk3theme.Orchis"
OVERRIDES=(xdg-config/gtk-3.0:ro xdg-config/gtk-4.0:ro)
ENV_OVERRIDE="GDK_DEBUG=gl-no-fractional"

dry_run=0
force=0

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
# Flatpak is optional on a fresh machine; install/fedora.sh runs under set -e.
skip() { printf '==> skipping: %s\n' "$*"; exit 0; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1 ;;
            --force)   force=1 ;;
            -h|--help) sed -n '3,29p' "$0"; exit 0 ;;
            *)         die "unknown argument: $1" ;;
        esac
        shift
    done
}

run() {
    if [ "$dry_run" -eq 1 ]; then
        log "would run: $*"
    else
        "$@"
    fi
}

has_theme_ext() {
    flatpak info "$THEME_EXT" >/dev/null 2>&1
}

stale_exts() {
    flatpak list --runtime --columns=application 2>/dev/null |
        grep "^${STALE_PREFIX}" | sort -u || true
}

missing_overrides() {
    local current o
    current="$(flatpak override --user --show 2>/dev/null)"
    for o in "${OVERRIDES[@]}"; do
        grep -qF "$o" <<<"$current" || printf '%s\n' "$o"
    done
}

main() {
    parse_args "$@"
    command -v flatpak >/dev/null 2>&1 || skip "flatpak is not installed"
    flatpak remotes --columns=name | grep -qx "$REMOTE" ||
        skip "no ${REMOTE} remote; add it, then re-run"

    local stale missing changed=0
    stale="$(stale_exts)"
    missing="$(missing_overrides)"

    if [ "$force" -eq 1 ] || ! has_theme_ext; then
        log "installing ${THEME_EXT}"
        run flatpak install -y --noninteractive "$REMOTE" "$THEME_EXT"
        changed=1
    fi

    if [ -n "$stale" ]; then
        log "removing stale theme extension(s): $(tr '\n' ' ' <<<"$stale")"
        # shellcheck disable=SC2086
        run flatpak uninstall -y --noninteractive $stale
        changed=1
    fi

    if [ -n "$missing" ]; then
        local args=() o
        while IFS= read -r o; do args+=("--filesystem=${o}"); done <<<"$missing"
        log "granting all Flatpaks read access to: $(tr '\n' ' ' <<<"$missing")"
        run flatpak override --user "${args[@]}"
        changed=1
    fi

    if ! flatpak override --user --show 2>/dev/null | grep -qxF "$ENV_OVERRIDE"; then
        log "setting ${ENV_OVERRIDE} for all Flatpaks"
        run flatpak override --user --env="$ENV_OVERRIDE"
        changed=1
    fi

    if [ "$changed" -eq 0 ]; then
        log "Flatpaks already use ${THEME_EXT}, read the Noctalia GTK CSS and set ${ENV_OVERRIDE}"
        return 0
    fi
    [ "$dry_run" -eq 1 ] || log "done -- restart Flatpak apps to pick it up"
}

main "$@"
