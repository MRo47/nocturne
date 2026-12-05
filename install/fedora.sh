#!/usr/bin/env bash
set -Eeuo pipefail

# Turn a Fedora 44 minimal install into this niri + Noctalia desktop, or bring
# an existing machine in line with this repository.
#
# In order:
#   repos     third-party DNF repositories (install/repos.sh)
#   packages  everything in packages/*.txt that is missing
#   stow      the dotfiles in stow/, plus a hook in ~/.bashrc
#   steps     fonts, prompt, icon theme, Flatpaks and their theming, the SSH
#             agent socket, Noctalia state cleanup and plugin data
#             (INSTALL_STEPS below)
#   greeter   greetd + Noctalia Greeter as the login screen (install/greeter.sh)
#
# System changes (repos, dnf, Flatpak remote and apps, greetd, PAM check,
# default target) go through sudo. Nothing is started or stopped: the greeter
# takes over on the next boot, and only if no other display manager is enabled
# or --replace-dm is given.
#
# Every step is idempotent, so a second run is safe. Each step is also its own
# script and can be run on its own; this one only sequences them and stows.
#
# Usage: install/fedora.sh [--dry-run] [--force] [--skip-packages]
#                          [--backup-conflicts] [--allow-other-release]
#                          [--replace-dm]

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Deployed in this order on purpose: the configs have to be in place before the
# steps that read them, so fonts.sh's closing fc-match resolves through the
# fontconfig alias rather than reporting whatever the machine defaulted to.
STOW_PACKAGES=(bash environment fontconfig foot kanshi niri noctalia)

# Run after stow, for the same reason.
INSTALL_STEPS=(fonts.sh starship.sh icon-theme.sh flatpaks.sh zen-theme.sh flatpak-theme.sh
               services.sh noctalia-state.sh noctalia-plugins.sh)

# Matched as a substring, so an existing hook written in either the `&&` or the
# `if` form counts as present and is not appended a second time.
BASHRC="${HOME}/.bashrc"
BASHRC_MARKER='.config/bash/terminal-setup.sh'

dry_run=0
force=0
skip_packages=0
backup_conflicts=0
allow_other_release=0
replace_dm=0
backup_dir="${HOME}/migration-backup/nocturne-$(date +%Y%m%d-%H%M%S)"

log()  { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run)             dry_run=1 ;;
            --force)               force=1 ;;
            --skip-packages)       skip_packages=1 ;;
            --backup-conflicts)    backup_conflicts=1 ;;
            --allow-other-release) allow_other_release=1 ;;
            --replace-dm)          replace_dm=1 ;;
            -h|--help)             sed -n '3,25p' "$0"; exit 0 ;;
            *)                     die "unknown argument: $1" ;;
        esac
        shift
    done
}

check_release() {
    [ "$allow_other_release" -eq 0 ] || return 0
    [ -r /etc/os-release ] || die "no /etc/os-release; pass --allow-other-release to skip this check"

    local id version_id
    id="$(. /etc/os-release && printf '%s' "${ID:-}")"
    version_id="$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")"

    [ "$id" = "fedora" ] && [ "$version_id" = "44" ] \
        || die "expected Fedora 44, found ${id:-unknown} ${version_id:-unknown}; pass --allow-other-release to proceed anyway"
}

# One package per line, blank lines and # comments dropped.
read_manifests() {
    local manifest
    for manifest in "${REPO_DIR}"/packages/*.txt; do
        [ -f "$manifest" ] || continue
        sed -e 's/#.*//' -e 's/[[:space:]]//g' "$manifest"
    done | grep -v '^$' | sort -u
}

# repos.sh has to run before dnf, or the packages from Microsoft's and Terra's
# repositories (code, noctalia-greeter) are not found. --skip-packages means
# "do not touch dnf at all", so it skips this too.
install_repos() {
    if [ "$skip_packages" -eq 1 ]; then
        log "skipping repositories (--skip-packages)"
        return 0
    fi
    local args=()
    [ "$dry_run" -eq 0 ] || args+=(--dry-run)
    [ "$force" -eq 0 ]   || args+=(--force)
    log "running install/repos.sh"
    "${REPO_DIR}/install/repos.sh" ${args[@]+"${args[@]}"}
}

install_packages() {
    if [ "$skip_packages" -eq 1 ]; then
        log "skipping packages (--skip-packages)"
        return 0
    fi

    local wanted=() missing=() pkg
    mapfile -t wanted < <(read_manifests)
    if [ "${#wanted[@]}" -eq 0 ]; then
        log "no packages declared in packages/*.txt"
        return 0
    fi

    for pkg in "${wanted[@]}"; do
        rpm -q --quiet "$pkg" || missing+=("$pkg")
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        log "all ${#wanted[@]} declared packages are already installed"
        return 0
    fi

    log "installing ${#missing[@]} missing package(s): ${missing[*]}"
    if [ "$dry_run" -eq 1 ]; then
        note "would run: sudo dnf install -y ${missing[*]}"
        return 0
    fi
    sudo dnf install -y "${missing[@]}"
}

# stow only unlinks a package while that package still exists, so deleting one
# from stow/ strands its links in the home directory, pointing at files that are
# no longer there. That is how ~/.config/systemd became a symlink into a stow
# package that had been removed, which in turn stopped systemd creating
# anything underneath it and left the SSH agent unable to be enabled.
#
# A broken link that resolves into this repository's stow/ directory is ours and
# nothing else can be using it. The walk is depth-bounded because stow links sit
# near the top of the home directory and an unbounded one would cross entire
# source trees; the repository itself is pruned for the same reason.
STALE_LINK_DEPTH=6

# Resolve a link's target without requiring it to exist, so .. segments in the
# relative paths stow writes are collapsed before the prefix test.
link_target_abs() {
    local link="$1" target
    target="$(readlink "$link")"
    case "$target" in
        /*) realpath -m "$target" ;;
        *)  realpath -m "$(dirname "$link")/${target}" ;;
    esac
}

# -lname filters on the link text before anything is resolved, which matters:
# a home directory can hold tens of thousands of broken links from unrelated
# source trees, and resolving each one costs two processes.
stale_stow_links() {
    local link
    while IFS= read -r link; do
        case "$(link_target_abs "$link")" in
            "${REPO_DIR}/stow/"*) printf '%s\n' "$link" ;;
        esac
    done < <(find "$HOME" -xdev -maxdepth "$STALE_LINK_DEPTH" \
                  -path "$REPO_DIR" -prune -o \
                  -xtype l -lname '*stow/*' -print 2>/dev/null)
}

prune_stale_links() {
    local stale=() link
    mapfile -t stale < <(stale_stow_links)
    if [ "${#stale[@]}" -eq 0 ]; then
        log "no stale links from removed stow packages"
        return 0
    fi

    log "removing ${#stale[@]} link(s) into stow packages that no longer exist"
    printf '    %s\n' "${stale[@]}"
    if [ "$dry_run" -eq 1 ]; then
        note "would remove the paths above"
        return 0
    fi
    for link in "${stale[@]}"; do rm "$link"; done
}

# Target paths that stow cannot claim because something real is already there.
# Computed from the tree rather than parsed out of stow's output, so the answer
# is the same whether a package is stowed per-file or as a folded directory.
stow_conflicts() {
    local pkg="$1" src target
    while IFS= read -r src; do
        target="${HOME}/${src#"${REPO_DIR}/stow/${pkg}/"}"
        [ -e "$target" ] || [ -L "$target" ] || continue
        # Already ours: a link that resolves back to this file in the repo.
        [ "$(readlink -f "$target" 2>/dev/null)" = "$(readlink -f "$src")" ] && continue
        printf '%s\n' "$target"
    done < <(find "${REPO_DIR}/stow/${pkg}" \( -type f -o -type l \))
}

move_aside() {
    local target="$1" rel dest
    rel="${target#"${HOME}/"}"
    dest="${backup_dir}/${rel}"
    mkdir -p "$(dirname "$dest")"
    mv "$target" "$dest"
    note "moved ${target} -> ${dest}"
}

deploy_stow() {
    local pkg path conflicts=() found=()

    for pkg in "${STOW_PACKAGES[@]}"; do
        [ -d "${REPO_DIR}/stow/${pkg}" ] || die "no such stow package: stow/${pkg}"
        mapfile -t found < <(stow_conflicts "$pkg")
        conflicts+=("${found[@]}")
    done

    if [ "${#conflicts[@]}" -gt 0 ]; then
        if [ "$backup_conflicts" -eq 0 ]; then
            printf 'error: these paths are not managed by this repository:\n' >&2
            printf '  %s\n' "${conflicts[@]}" >&2
            printf 'Move or delete them, or rerun with --backup-conflicts to have them\n' >&2
            printf 'moved under %s first.\n' "$backup_dir" >&2
            exit 1
        fi
        log "backing up ${#conflicts[@]} unmanaged path(s)"
        if [ "$dry_run" -eq 1 ]; then
            printf '    would move: %s\n' "${conflicts[@]}"
        else
            for path in "${conflicts[@]}"; do move_aside "$path"; done
        fi
    fi

    log "stowing: ${STOW_PACKAGES[*]}"
    if [ "$dry_run" -eq 1 ]; then
        if [ "${#conflicts[@]}" -gt 0 ]; then
            # Nothing was actually moved, so simulating now would only repeat
            # the conflicts above and fail.
            note "would stow once the paths above are out of the way"
            return 0
        fi
        # --no makes stow simulate; --verbose makes it report what it would link.
        (cd "$REPO_DIR" && stow --dir=stow --target="$HOME" --no --verbose "${STOW_PACKAGES[@]}")
        return 0
    fi
    (cd "$REPO_DIR" && stow --dir=stow --target="$HOME" "${STOW_PACKAGES[@]}")
}

# stow/bash puts terminal-setup.sh in place but cannot make bash read it, and
# ~/.bashrc is Fedora's file with local edits in it, so append rather than own.
ensure_bashrc_hook() {
    if [ -f "$BASHRC" ] && grep -qF "$BASHRC_MARKER" "$BASHRC"; then
        log "~/.bashrc already sources the prompt setup"
        return 0
    fi

    log "adding the prompt hook to ~/.bashrc"
    if [ "$dry_run" -eq 1 ]; then
        note "would append a guarded source of ~/${BASHRC_MARKER}"
        return 0
    fi

    cat >>"$BASHRC" <<'HOOK'

# nocturne: bash prompt and completion setup (stow/bash)
if [ -f "$HOME/.config/bash/terminal-setup.sh" ]; then
    . "$HOME/.config/bash/terminal-setup.sh"
fi
HOOK
}

run_steps() {
    # Every step script accepts exactly these two flags.
    local step args=()
    [ "$dry_run" -eq 0 ] || args+=(--dry-run)
    [ "$force" -eq 0 ]   || args+=(--force)

    for step in "${INSTALL_STEPS[@]}"; do
        log "running install/${step}"
        "${REPO_DIR}/install/${step}" ${args[@]+"${args[@]}"}
    done
}

# Last, so a failure anywhere above leaves the old login screen in place. Takes
# effect on the next boot; skips while another display manager is enabled
# unless --replace-dm was given.
setup_greeter() {
    local args=()
    [ "$dry_run" -eq 0 ]    || args+=(--dry-run)
    [ "$force" -eq 0 ]      || args+=(--force)
    [ "$replace_dm" -eq 0 ] || args+=(--replace-dm)
    log "running install/greeter.sh"
    "${REPO_DIR}/install/greeter.sh" ${args[@]+"${args[@]}"}
}

main() {
    parse_args "$@"
    check_release

    command -v stow >/dev/null 2>&1 || [ "$skip_packages" -eq 0 ] \
        || die "stow is not installed and --skip-packages was given"

    install_repos
    install_packages
    prune_stale_links
    deploy_stow
    ensure_bashrc_hook
    run_steps
    setup_greeter

    log "done"
    if [ "$dry_run" -eq 0 ]; then
        note "open a new shell for the prompt, restart GTK apps for the themes, and log out and in once for SSH_AUTH_SOCK"
        note "restart Noctalia if noctalia-state.sh stripped anything; it caches its settings"
    fi
}

main "$@"
