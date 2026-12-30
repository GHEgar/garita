#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/state.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/repo.sh"

input=$(cat)
trap 'garita_fail_open guard-pr' ERR
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // ""')
flat=$(printf '%s' "$cmd" | tr '\n' ' ' | tr -d "\"'")
sub=$({ printf '%s' "$flat" | grep -oE '(^|[^[:alnum:]_-])gh[[:space:]]+pr[[:space:]]+(create|edit|merge)([[:space:]]|$)' || true; } | tail -1 | awk '{print $3}')
[[ -n "$sub" ]] || exit 0

config=$(garita_config)
[[ -n "$config" ]] || exit 0

flag() {
    { printf '%s' "$flat" | grep -oE "(^|[[:space:]])($1)(=|[[:space:]]+)[^[:space:];&|]+" || true; } | tail -1 | sed -E "s#^[[:space:]]*($1)(=|[[:space:]]+)##"
}

dir=$(garita_dir "$input" "$flat")
current=$(git -C "$dir" branch --show-current 2>/dev/null || true)
repo=$(flag '--repo|-R')
slug=$repo
[[ -n "$slug" ]] || slug=$(git -C "$dir" remote get-url origin 2>/dev/null | garita_slug || true)
base=$(flag '--base|-B')

view() {
    local target
    target=$({ printf '%s' "$flat" | grep -oE "gh[[:space:]]+pr[[:space:]]+${sub}[[:space:]]+[^-[:space:];&|][^[:space:];&|]*" || true; } | tail -1 | awk '{print $4}')
    (cd "$dir" 2>/dev/null && timeout 10 gh pr view ${target:+"$target"} ${repo:+-R "$repo"} --json baseRefName,headRefName 2>/dev/null) || true
}

allowed() {
    [[ "$2" =~ ^($(printf '%s' "$1" | jq -r '.heads // ".*"'))$ ]]
}

say() {
    printf '%s' "$1" | jq -r --arg d "$2" '"\(.message) (\($d))"'
}

case "$sub" in
merge)
    printf '%s' "$flat" | grep -qE '[[:space:]]--auto([[:space:]]|$)' || exit 0
    [[ "$(printf '%s' "$config" | jq '.protected // [] | length')" != 0 ]] || exit 0
    base=$(view | jq -r '.baseRefName // ""' 2>/dev/null || true)
    [[ -n "$base" ]] || ask "garita could not read the base branch of this PR; confirm it is not a protected branch before enabling auto-merge."
    if rule=$(garita_protected "$config" "$base"); then
        deny "$(say "$rule" "auto-merge into $base; merge it by hand")"
    fi
    exit 0
    ;;
edit)
    [[ -n "$base" ]] || exit 0
    rule=$(garita_protected "$config" "$base") || exit 0
    head=$(view | jq -r '.headRefName // ""' 2>/dev/null || true)
    [[ -n "$head" ]] || ask "garita could not read the head branch of this PR; confirm it may target $base."
    allowed "$rule" "$head" || deny "$(say "$rule" "$head may not target $base")"
    exit 0
    ;;
esac

[[ -n "$base" ]] || exit 0
head=$(flag '--head|-H')
[[ -n "$head" ]] || head=$current
head=${head#*:}

if rule=$(garita_protected "$config" "$base"); then
    allowed "$rule" "$head" || deny "$(say "$rule" "$head may not target $base")"
fi

while IFS= read -r gate; do
    [[ -n "$gate" ]] || continue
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
done < <(printf '%s' "$config" | jq -c '.gates // [] | .[]')
