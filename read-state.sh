#!/bin/bash
set -euo pipefail

monitors_json=$(hyprctl monitors all -j 2>/dev/null || echo '[]')
focused_monitor=$(printf '%s\n' "$monitors_json" | jq -r '[.[] | select(.focused == true)][0].name // ""')

brightness=$(omarchy-brightness-display --monitor "$focused_monitor" 2>/dev/null | awk 'NR==1 { gsub(/\r/, ""); print }' || true)
xrandr_primary=$(xrandr --query 2>/dev/null | awk '/ connected primary/{print $1; exit}' || true)

printf '%s\n' "$monitors_json" | jq -c \
  --arg brightness "$brightness" \
  --arg focused "$focused_monitor" \
  --arg primary "$xrandr_primary" '
  {
    brightness: $brightness,
    focusedMonitor: $focused,
    xrandrPrimary: $primary,
    displays: [
      .[] | {
        name: .name,
        model: (.model // ""),
        make: (.make // ""),
        description: (.description // ""),
        width: (.width // 1920),
        height: (.height // 1080),
        refreshRate: (.refreshRate // 60),
        x: (.x // 0),
        y: (.y // 0),
        scale: (.scale // 1),
        transform: (.transform // 0),
        focused: (.focused == true),
        enabled: (.disabled != true),
        availableModes: (.availableModes // [])
      }
    ]
  }
'
