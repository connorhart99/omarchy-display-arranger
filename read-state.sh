#!/bin/bash
set -euo pipefail

monitors_json=$(hyprctl monitors all -j 2>/dev/null || echo '[]')
focused_monitor=$(printf '%s\n' "$monitors_json" | jq -r '[.[] | select(.focused == true)][0].name // ""')
xrandr_primary=$(xrandr --query 2>/dev/null | awk '/ connected primary/{print $1; exit}' || true)

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/connor.monitor"
brightness_state_file="$state_dir/brightness.json"
brightness_state_json='{}'
if [[ -r $brightness_state_file ]]; then
  parsed_state=$(jq -c 'if type == "object" then . else {} end' "$brightness_state_file" 2>/dev/null || echo '{}')
  brightness_state_json="$parsed_state"
fi

# Query brightness for all enabled monitors in parallel so multi-monitor setups
# do not pay sequential DDC latency.
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

mapfile -t enabled_monitors < <(
  printf '%s\n' "$monitors_json" | jq -r '.[] | select(.disabled != true) | .name'
)

for mon in "${enabled_monitors[@]}"; do
  [[ $mon =~ ^[A-Za-z0-9._-]+$ ]] || continue
  (
    val=$(omarchy-brightness-display --monitor "$mon" 2>/dev/null | awk 'NR==1 { gsub(/\r/, ""); print }' || true)
    if [[ $val =~ ^[0-9]+$ ]]; then
      printf '%s\n' "$val" >"$tmp_dir/$mon"
    fi
  ) &
done
wait

brightness_map='{}'
for mon in "${enabled_monitors[@]}"; do
  [[ $mon =~ ^[A-Za-z0-9._-]+$ ]] || continue
  if [[ -r "$tmp_dir/$mon" ]]; then
    val=$(<"$tmp_dir/$mon")
    if [[ $val =~ ^[0-9]+$ ]]; then
      brightness_map=$(printf '%s\n' "$brightness_map" | jq -c --arg m "$mon" --argjson v "$val" '.[$m] = $v')
    fi
  fi
done

focused_brightness=$(printf '%s\n' "$brightness_map" | jq -r --arg m "$focused_monitor" 'if has($m) then (.[$m] | tostring) else "" end')

printf '%s\n' "$monitors_json" | jq -c \
  --arg brightness "$focused_brightness" \
  --arg focused "$focused_monitor" \
  --arg primary "$xrandr_primary" \
  --argjson brightnessMap "$brightness_map" \
  --argjson brightnessState "$brightness_state_json" '
  {
    brightness: $brightness,
    focusedMonitor: $focused,
    xrandrPrimary: $primary,
    brightnessState: $brightnessState,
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
        availableModes: (.availableModes // []),
        brightnessAvailable: (.name as $n | $brightnessMap | has($n)),
        brightness: (.name as $n | $brightnessMap[$n] // null)
      }
    ]
  }
'
