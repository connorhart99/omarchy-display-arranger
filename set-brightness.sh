#!/bin/bash
set -euo pipefail

# Persist brightness master/override state and apply brightness targets
# sequentially (omarchy-brightness-display uses flock -n internally).
#
# Input JSON (arg 1 or stdin):
# {
#   "state": { "master": 80, "overrides": { "HDMI-A-1": true } },
#   "targets": [ { "monitor": "DP-1", "percent": 80 } ]
# }

payload="${1:-}"
if [[ -z $payload ]]; then
  payload=$(cat)
fi

if ! printf '%s\n' "$payload" | jq -e 'type == "object"' >/dev/null 2>&1; then
  echo "set-brightness: invalid payload" >&2
  exit 1
fi

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/connor.monitor"
state_file="$state_dir/brightness.json"

if printf '%s\n' "$payload" | jq -e '.state | type == "object"' >/dev/null 2>&1; then
  mkdir -p "$state_dir"
  tmp=$(mktemp "$state_dir/.brightness.json.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$payload" | jq -c '
    .state | {
      master: ((.master // 100) | tonumber | round | if . < 1 then 1 elif . > 100 then 100 else . end),
      overrides: ((.overrides // {}) | with_entries(select(.value == true)))
    }
  ' >"$tmp"
  mv "$tmp" "$state_file"
  trap - EXIT
fi

while IFS=$'\t' read -r monitor percent; do
  [[ -n $monitor ]] || continue
  if [[ ! $monitor =~ ^[A-Za-z0-9._-]+$ ]]; then
    continue
  fi
  if [[ ! $percent =~ ^[0-9]+$ ]]; then
    continue
  fi
  (( percent < 1 )) && percent=1
  (( percent > 100 )) && percent=100
  omarchy-brightness-display --no-osd --monitor "$monitor" "${percent}%" >/dev/null 2>&1 || true
done < <(
  printf '%s\n' "$payload" | jq -r '
    (.targets // [])[] |
    select((.monitor | type) == "string" and (.percent | type) == "number") |
    [.monitor, ((.percent | round) | tostring)] | @tsv
  '
)
