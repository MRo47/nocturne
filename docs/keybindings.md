# Keybindings

Source of truth: `stow/niri/.config/niri/conf.d/binds.kdl`. `Mod` is Super.
Press `Mod+Shift+/` in a session for niri's own generated overlay.

Most binds are niri's packaged defaults. Lines marked **owned** are changed
from that default and are the ones to re-check after a niri or Noctalia update.

## Programs

| Key | Action |
|---|---|
| `Mod+T` | Terminal (foot) — **owned**, default was alacritty |
| `Mod+Return` | Terminal (foot) — **owned** |
| `Mod+D` | Launcher (fuzzel) — fallback that does not need Noctalia |
| `Mod+Q` | Close window |

## Noctalia surfaces

All **owned**. Each one runs `noctalia msg ...`, so all of them fail if the
shell is not running. See the fallbacks below.

| Key | Action |
|---|---|
| `Mod+Space` | Launcher |
| `Mod+Comma` | Control center |
| `Mod+V` | Clipboard history |
| `Mod+Shift+E` | Session menu (logout, reboot, shutdown) |
| `Super+Alt+L` | Lock screen |
| `Print` | Region screenshot |

## If Noctalia is not running

These work without the shell, and exist so a broken Noctalia cannot trap you
in the session:

| Key | Action |
|---|---|
| `Mod+T`, `Mod+Return` | Terminal |
| `Mod+D` | Launcher |
| `Ctrl+Alt+Delete` | Quit niri, with a confirmation dialog |
| `Ctrl+Print`, `Alt+Print` | Screenshot screen / window, niri's own |
| Volume, mic, media and brightness keys | wpctl, playerctl, brightnessctl |

## Focus

| Key | Action |
|---|---|
| `Mod+←/→`, `Mod+H/L` | Focus column left / right |
| `Mod+K/J` | Focus window up / down within a column |
| `Mod+Home` / `Mod+End` | First / last column |
| `Mod+O` | Overview |
| `Mod+Escape` | Toggle the keyboard shortcut inhibitor |

## Moving windows

Column moves are on `Mod+Ctrl`, not `Mod+Shift`: `Mod+Shift` switches monitors.

| Key | Action |
|---|---|
| `Mod+Ctrl+←/→` | Move column left / right |
| `Mod+Ctrl+↑/↓` | Move window up / down in its column |
| `Mod+Ctrl+Home/End` | Move column to first / last |
| `Mod+[` / `Mod+]` | Consume or expel a window to the left / right |
| `Mod+Period` | Expel the bottom window from the column |
| `Mod+W` | Toggle tabbed column display |

`Mod+Comma` is the control center here, so niri's default
"consume window into column" is gone; use `Mod+[` and `Mod+]`.

## Window size

The three large-window modes from the migration plan:

| Key | Action | Use for |
|---|---|---|
| `Mod+F` | Maximize column | Large window; keeps gaps, bar and scrolling |
| `Mod+M` | Maximize to edges | Conventional maximized app; keeps the bar |
| `Mod+Shift+F` | Fullscreen | Video, presentations, distraction-free work |

| Key | Action |
|---|---|
| `Mod+R` / `Mod+Shift+R` | Cycle preset widths (66%, 80%, 100%), forward / back |
| `Mod+Ctrl+Shift+R` | Cycle preset heights (50%, 75%, 100%) |
| `Mod+Ctrl+R` | Reset window height |
| `Mod+Ctrl+F` | Expand column to available width |
| `Mod+-` / `Mod+=` | Width by ±10% |
| `Mod+Shift+-` / `Mod+Shift+=` | Height by ±10% |
| `Mod+C` / `Mod+Ctrl+C` | Center column / all visible columns |

## Floating

| Key | Action |
|---|---|
| `Mod+Ctrl+V` | Toggle floating — **owned**, moved off `Mod+V` |
| `Mod+Shift+V` | Switch focus between floating and tiling |

## Workspaces

| Key | Action |
|---|---|
| `Mod+1`…`Mod+9` | Focus workspace by index |
| `Mod+Ctrl+1`…`9` | Move column to workspace by index |
| `Mod+↑/↓` | Focus workspace up / down — **owned**, taken from window focus |
| `Mod+Page_Up/Down`, `Mod+U/I` | Focus workspace down / up |
| `Mod+Ctrl+Page_Up/Down`, `Mod+Ctrl+U/I` | Move column to workspace |
| `Mod+Shift+Page_Up/Down`, `Mod+Shift+U/I` | Move the workspace itself |
| `Mod+wheel` | Scroll through workspaces (150 ms cooldown) |
| `Mod+Shift+wheel` | Scroll through columns |

Each output has its own workspaces.

## Monitors

| Key | Action |
|---|---|
| `Mod+Shift+←/→/↑/↓`, `Mod+Shift+H/J/K/L` | Focus monitor |
| `Mod+Shift+Ctrl+←/→/↑/↓` | Move column to monitor |
| `Mod+Shift+P` | Power off monitors; any input wakes them |
