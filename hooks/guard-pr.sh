#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/state.sh"

input=$(cat)
trap 'garita_fail_open guard-pr' ERR
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // ""')
flat=$(printf '%s' "$cmd" | tr '\n' ' ' | tr -d "\"'")
printf '%s' "$flat" | grep -qE '(^|[^[:alnum:]_-])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' || exit 0

config=$(garita_config)
[[ -n "$config" ]] || exit 0
gates=$(printf '%s' "$config" | jq -c '.gates // [] | .[]')
[[ -n "$gates" ]] || exit 0

flag() {
    { printf '%s' "$flat" | grep -oE "(^|[[:space:]])($1)(=|[[:space:]]+)[^[:space:];&|]+" || true; } | tail -1 | sed -E "s#^[[:space:]]*($1)(=|[[:space:]]+)##"
}

base=$(flag '--base|-B')
[[ -n "$base" ]] || exit 0
dir=$(printf '%s' "$input" | jq -r '.cwd // ""')
dir=${dir:-${CLAUDE_PROJECT_DIR:-$(pwd)}}
cd_dir=$({ printf '%s' "$flat" | grep -oE '(^|[;&|][[:space:]]*)cd[[:space:]]+[^[:space:];&|]+' || true; } | tail -1 | sed -E 's#.*cd[[:space:]]+##')
[[ -n "$cd_dir" ]] && dir="${cd_dir/#\~/$HOME}"
head=$(flag '--head|-H')
[[ -n "$head" ]] || head=$(git -C "$dir" branch --show-current 2>/dev/null || true)
head=${head#*:}
slug=$(flag '--repo|-R')
[[ -n "$slug" ]] || slug=$(git -C "$dir" remote get-url origin 2>/dev/null | garita_slug || true)

while IFS= read -r gate; do
    gate_base=$(printf '%s' "$gate" | jq -r '.base')
    gate_head=$(printf '%s' "$gate" | jq -r '.head // ".*"')
    [[ "$base" =~ ^($gate_base)$ ]] || continue
    [[ "$head" =~ ^($gate_head)$ ]] || continue
    message=$(printf '%s' "$gate" | jq -r '.message // "Run the local checks first, then record them with garita-checked."')
    marker=$(garita_marker "$slug" "$head")
    if [[ -f "$marker" ]]; then
        path=$(jq -r '.path' "$marker")
        sha=$(jq -r '.sha' "$marker")
        now=$(git -C "$path" rev-parse --verify -q "refs/heads/$head" 2>/dev/null || true)
        [[ -n "$now" && "$now" == "$sha" ]] && exit 0
        deny "$message ($slug $head changed since the last recorded checks)"
    fi
    deny "$message (no recorded checks for $slug $head)"
done <<<"$gates"
