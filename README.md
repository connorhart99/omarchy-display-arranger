# Omarchy Display Arranger (`connor.monitor`)

A native Omarchy shell bar widget (cloned from `omarchy.monitor`) that adds Windows-style drag-and-drop multi-monitor arrangement right inside the top-bar Display panel.

## Features

- **Drag-and-drop arrangement canvas**: Drag display tiles to reposition them with magnetic edge/alignment snapping, live snap guide lines, and automatic overlap/gap resolution on drop.
- **Orientation (`0°`, `90°`, `180°`, `270°`)**: Rotate any display and preview its updated aspect ratio and neighbor snapping live on the canvas.
- **Main display (`★ Main`)**: Anchors the chosen display at `(0, 0)` and sets XWayland's primary output (`xrandr --output <name> --primary`) — including a startup hook — so X11/XWayland apps and games launch on it.
- **Per-display Mode & Scale**: Pick resolution + refresh rate (`availableModes`) and clean Hyprland scale presets for whichever display is selected.
- **Enable / Disable**: Toggle secondary displays on or off.
- **Live Apply + Persistence**: Applies changes atomically via `hyprctl eval` and writes clean rules to `~/.config/hypr/monitors.lua`.
- **Stock controls preserved**: Brightness slider (when supported) and Text Size slider continue to work identically.

## Install

```bash
omarchy plugin add https://github.com/connorhart99/omarchy-display-arranger.git --enable
```

## Development & Tests

```bash
omarchy plugin validate .
node tests/model.test.js
```

After editing QML/JS files, restart the shell if needed:

```bash
omarchy restart shell
```
