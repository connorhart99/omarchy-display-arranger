#!/bin/bash
set -euo pipefail

payload="${1:-}"
if [[ -z $payload ]]; then
  payload=$(cat)
fi

if ! printf '%s\n' "$payload" | jq -e 'type == "array" and length > 0' >/dev/null 2>&1; then
  echo "apply-layout: invalid layout payload" >&2
  exit 1
fi

enabled_count=$(printf '%s\n' "$payload" | jq '[.[] | select(.enabled == true)] | length')
if (( enabled_count < 1 )); then
  echo "apply-layout: refusing to disable all displays" >&2
  exit 1
fi

clean_scale() {
  awk -v scale="$1" -v width="$2" -v height="$3" '
    function gcd(a, b, t) { while (b) { t = a % b; a = b; b = t } return a }
    BEGIN {
      g = gcd(int(width * 120 + 0.5), int(height * 120 + 0.5))
      k = int(scale * 120 + 0.5)
      if (k < 60) k = 60
      if (k > g) k = g
      while (g % k != 0) k++
      printf "%g\n", k / 120
    }'
}

primary_name=$(printf '%s\n' "$payload" | jq -r '([.[] | select(.enabled == true and .primary == true)][0].name) // ([.[] | select(.enabled == true)][0].name) // ""')

lua_rules=()
eval_cmds=()
min_scale="999"

while IFS=$'\t' read -r name enabled x y width height refresh mode scale transform primary; do
  if [[ ! $name =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "apply-layout: unsafe monitor name: $name" >&2
    exit 1
  fi
  if [[ ! $x =~ ^-?[0-9]+$ || ! $y =~ ^-?[0-9]+$ ]]; then
    echo "apply-layout: invalid position for $name: ${x}x${y}" >&2
    exit 1
  fi
  if [[ ! $transform =~ ^[0-7]$ ]]; then
    transform=0
  fi

  if [[ $enabled == "true" ]]; then
    eff_scale=$(clean_scale "$scale" "$width" "$height")
    min_scale=$(awk -v a="$min_scale" -v b="$eff_scale" 'BEGIN { print (b < a ? b : a) }')

    if [[ $mode == "preferred" || ! $mode =~ ^[0-9]+x[0-9]+@[0-9]+([.][0-9]+)?$ ]]; then
      mode_str="preferred"
    else
      mode_str="$mode"
    fi

    transform_part=""
    if [[ $transform != "0" ]]; then
      transform_part=", transform = $transform"
    fi

    rule="hl.monitor({ output = \"$name\", mode = \"$mode_str\", position = \"${x}x${y}\", scale = $eff_scale${transform_part} })"
    eval_rule="hl.monitor({ output = \"$name\", mode = \"$mode_str\", position = \"${x}x${y}\", scale = $eff_scale, transform = $transform, disabled = false })"
    lua_rules+=("$rule")
    eval_cmds+=("$eval_rule")
  else
    rule="hl.monitor({ output = \"$name\", disabled = true })"
    lua_rules+=("$rule")
    eval_cmds+=("$rule")
  fi
done < <(
  printf '%s\n' "$payload" | jq -r '
    sort_by([(.enabled != true), (.primary != true), .name])[] |
    [
      .name,
      (.enabled == true | tostring),
      ((.x // 0) | round | tostring),
      ((.y // 0) | round | tostring),
      ((.width // 1920) | round | tostring),
      ((.height // 1080) | round | tostring),
      ((.refreshRate // 60) | tostring),
      (.mode // "preferred"),
      ((.scale // 1) | tostring),
      ((.transform // 0) | round | tostring),
      (.primary == true | tostring)
    ] | @tsv
  '
)

# Apply live in Hyprland
for cmd in "${eval_cmds[@]}"; do
  hyprctl eval "$cmd" >/dev/null
done

# Set XWayland primary display for X11 apps and games
if [[ -n $primary_name && $primary_name =~ ^[A-Za-z0-9._-]+$ ]]; then
  xrandr --output "$primary_name" --primary >/dev/null 2>&1 || true
fi

# Compute session GDK_SCALE (nearest integer of lowest enabled monitor scale, min 1)
gdk_scale=$(awk -v s="$min_scale" 'BEGIN { v = int(s + 0.5); if (v < 1) v = 1; print v }')

# Persist cleanly to ~/.config/hypr/monitors.lua
monitor_lua="$HOME/.config/hypr/monitors.lua"
target=$(readlink -f "$monitor_lua" 2>/dev/null || echo "$monitor_lua")
mkdir -p "$(dirname "$target")"
tmp=$(mktemp "$(dirname "$target")/.monitors.lua.XXXXXX")
trap 'rm -f "$tmp"' EXIT

{
  cat <<'HEADER'
-- See https://wiki.hypr.land/Configuring/Basics/Monitors/
-- List current monitors and supported resolutions with: hyprctl monitors all
-- Managed by the Omarchy Display bar widget (connor.monitor).

local omarchy_monitor_scale = "auto"

-- Catch-all for any newly attached or virtual output (e.g. Sunshine HEADLESS-1).
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = omarchy_monitor_scale })

HEADER

  for rule in "${lua_rules[@]}"; do
    printf '%s\n' "$rule"
  done

  printf '\n'
  if [[ -n $primary_name && $primary_name =~ ^[A-Za-z0-9._-]+$ ]]; then
    cat <<PRIMARY_HOOK
-- Keep XWayland primary aligned with the main display for X11 apps and games.
hl.on("hyprland.start", function()
  hl.exec_cmd("xrandr --output ${primary_name} --primary >/dev/null 2>&1 || true")
end)

PRIMARY_HOOK
  fi

  cat <<GDK_FOOTER
local omarchy_gdk_scale = ${gdk_scale}
hl.env("GDK_SCALE", tostring(omarchy_gdk_scale))
GDK_FOOTER
} >"$tmp"

if [[ -f $target ]]; then
  chmod --reference="$target" "$tmp"
fi
mv "$tmp" "$target"
trap - EXIT
