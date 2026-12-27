# Omarchy Floating Controls

<img src="logo.svg" alt="Floating Controls logo" width="96" height="96">

Mouse-driven window controls, edge snapping, layout picker, and Snap Assist for
Omarchy’s **floating workspace mode**. Adds workspace arrows, half-screen buttons,
a clickable layout picker, drag-to-edge snapping, magnetic edges, and optional
Snap Assist — all controlled from a single bar panel with individual toggles.
No keyboard shortcuts are installed or changed.

![Floating Controls alongside the native Tile button in Omarchy 4.6 RC3](previews/desktop.png)

## Features (each configurable in the panel)

<img src="previews/panel.png" alt="Floating Controls bar panel" width="360">

- **Titlebar buttons:** Add filled ◀ / ▶ workspace arrows and/or ◨ / ◧ left/right
  half-screen buttons alongside Omarchy’s native controls (or keep default buttons only).
- **Tile button behavior:** Keep Omarchy’s native **Tile** action,
  repurpose the tile button into a clickable **Layout picker** (halves, ⅔+⅓,
  ⅓+⅔, thirds, quarters, maximize — pure QML/Lua, no C++ required), or
  **Hide** it.
- **Drag-to-edge snapping:** Drag any floating window by its titlebar to a screen
  edge or corner for a live theme-colored preview outline and snap on release.
  Uses a tiny local Hyprland add-on (`hypr-plugin/floating-controls-drag.cpp`)
  that **automatically rebuilds and reloads** whenever Hyprland updates.
- **Top-edge layout picker:** Drag a floating titlebar to the top edge to pick
  from 6 layouts (halves, ⅔+⅓, ⅓+⅔, thirds, quarters, maximize).
- **Snap Assist (optional):** After snapping a floating window (via drag, layout
  picker, or half-screen button), offers clickable live previews of your other
  floating windows on that workspace to fill the remaining zone(s).
- **Magnetic edges:** Enables Hyprland’s built-in `general.snap` while dragging
  floating windows freely.
- **Extra titlebar in Chrome & Chromium:** Shows the Hyprland titlebar above
  Chrome and Chromium tabs on floating workspaces.
- **Default to floating layout:** Sets Omarchy’s default workspace layout to
  floating (`Super + L` still switches individual workspaces).

<img src="previews/picker.png" alt="Floating Controls layout picker" width="518">

All actions are restricted to windows tagged by Omarchy’s floating workspace mode
(`omarchy-floating-workspace`) and respect top bars, titlebars, borders, monitor
rotation, and mixed scaling.

## Requirements and limits

This release targets Omarchy 4.6+ with Hyprland Lua configuration and native
`omarchy-hyprland-titlebars`. Python 3, `hyprctl`, `socat`, and `setpriv` are
required (all included in stock Omarchy).

- **Drag-to-edge snapping** builds `hypr-plugin/floating-controls-drag.cpp`
  locally using `g++` and `pkg-config` (Hyprland headers). Whenever Hyprland
  or the helper source updates, the background service detects the new version,
  rebuilds `drag-<commit>-<mtime>.so` automatically, updates `drag-active.path`
  atomically, reloads the active binary, and prunes unused old binaries without
  removing any `.so` still mapped in a running Hyprland session — no manual
  reinstall needed. If `g++` or headers are unavailable, all other features
  (including the clickable Layout Picker) continue to work normally.
- Workspace navigation supports Omarchy’s standard ten-slot monitor banks; it
  reads the current monitor mapping, including `XDG_STATE_HOME`.
- The integration wraps native titlebar registration and therefore depends on
  Omarchy’s titlebar API and loading order.

### Minimum width in floating mode

Some Wayland apps enforce a minimum width in floating mode wider than half a
screen. Floating Controls does not override those constraints; instead, it
re-anchors right-aligned windows against the outer screen edge so they stay
inside the monitor.

## Install from Omarchy

```sh
omarchy plugin add https://github.com/Rockl0bster/omarchy-floating-controls.git --enable
```

Open **Floating Controls** in the bar, choose the buttons and toggles you want,
and click **Install controls** / **Apply selection**. Installing the shell plugin
alone does not modify Hyprland configuration. First-time install copies runtime
files to `~/.local/share/omarchy-floating-controls`, links
`~/.config/hypr/floating-controls.lua`, syncs the drag helper, backs up and adds
one `require` to `~/.config/hypr/hyprland.lua`, reloads Hyprland, and checks
`hyprctl configerrors`. Subsequent setting changes only update
`~/.local/share/omarchy-floating-controls/settings.json`, sync the drag helper,
and reload Hyprland without rewriting `hyprland.lua` or creating redundant
backups.

To update from an earlier version, update the plugin in Omarchy, open the
**Floating Controls** panel, and click **Apply selection**.

To remove the integration, open the panel and choose **Uninstall integration**
first, then run `omarchy plugin remove io.github.rockl0bster.floating-controls`.

## Manual install / CLI options

```sh
git clone https://github.com/Rockl0bster/omarchy-floating-controls.git
cd omarchy-floating-controls
python3 manage.py install
```

Optional flags (omitted settings are preserved across updates):
- `--mode both|workspace|halves|none`
- `--tile-button tile|picker|hide`
- `--drag-snap` / `--no-drag-snap`
- `--top-picker` / `--no-top-picker`
- `--snap-assist` / `--no-snap-assist`
- `--magnetic-snap` / `--no-magnetic-snap`
- `--chrome-titlebar` / `--no-chrome-titlebar`
- `--default-floating` / `--no-default-floating`

```sh
# Update:
git pull --ff-only
python3 manage.py install
# Uninstall integration:
python3 manage.py uninstall
```

## Development

```sh
python3 -m unittest discover -s tests -v
```

## Credits & License

MIT license. Uses Omarchy’s installed titlebar plugin; does not bundle its native code.

Drag-to-edge snapping, layout picker geometry, Snap Assist flow, bounded `hyprctl`
queuing, and the minimal Hyprland drag event add-on are adapted from
[BassSnap](https://github.com/iamMrBass/BassSnap) by `iamMrBass` (MIT license),
tailored for Omarchy’s floating workspace mode, rotated multi-monitor layouts,
clickable titlebar picker, and automatic rebuilds after Hyprland updates.
