#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/state.sh"

input=$(cat)
trap 'garita_fail_open remind-sync' ERR
[[ "$(printf '%s' "$input" | jq -r '.stop_hook_active // false')" == true ]] && exit 0

config=$(garita_config)
[[ -n "$config" ]] || exit 0
rules=$(printf '%s' "$config" | jq -c '.reminders // empty')
[[ -n "$rules" ]] || exit 0

rule() {
    printf '%s' "$rules" | jq -r "$1"
}

project="${CLAUDE_PROJECT_DIR:-$(pwd)}"
window=$(rule '.windowHours // 12')
cutoff=$(($(date +%s) - window * 3600))
mapfile -t patterns < <(rule '.repos // [] | .[]')
mapfile -t repos < <(garita_expand "${patterns[@]}")
lines=()
seen="$(garita_state_dir reminders)/$(printf '%s' "$project" | sha256sum | cut -c1-32)"
touch "$seen"
fresh=()

new_key() {
    grep -qxF -- "$1" "$seen" && return 1
    fresh+=("$1")
}

ahead() {
    git -C "$1" rev-list --count --since="@$cutoff" "origin/$3..refs/heads/$2" 2>/dev/null || echo 0
}

pr_open() {
    local slug count
    command -v gh >/dev/null || return 1
    slug=$(git -C "$1" remote get-url origin 2>/dev/null | garita_slug)
    [[ -n "$slug" ]] || return 1
    count=$(timeout 15 gh pr list -R "$slug" --state open --head "$2" --base "$3" --json number -q length 2>/dev/null || true)
    [[ "${count:-0}" -gt 0 ]]
}

while IFS= read -r pair; do
    [[ -n "$pair" ]] || continue
    from=$(printf '%s' "$pair" | jq -r '.from')
    to=$(printf '%s' "$pair" | jq -r '.to')
    found=()
    for repo in "${repos[@]}"; do
        git -C "$repo" rev-parse --verify -q "refs/heads/$from" >/dev/null || continue
        [[ "$(ahead "$repo" "$from" "$to")" -gt 0 ]] || continue
        timeout 15 git -C "$repo" fetch -q origin "$to" 2>/dev/null || true
        count=$(ahead "$repo" "$from" "$to")
        [[ "$count" -gt 0 ]] || continue
        pr_open "$repo" "$from" "$to" && continue
        new_key "ahead:$repo:$from:$to:$(git -C "$repo" rev-parse "refs/heads/$from")" || continue
        found+=("$(basename "$repo") +$count")
    done
    if ((${#found[@]})); then
        lines+=("$(printf '%s' "$pair" | jq -r '.message // "Branch is ahead of its target; open the PR."') [$from → $to: ${found[*]}]")
    fi
done < <(rule '.ahead // [] | .[] | @json')

queue=$(rule '.queue // empty')
if [[ -n "$queue" ]]; then
    branch=$(rule '.queue.branch // "develop"')
    marker=$(rule '.queue.marker')
    file=""
    while IFS= read -r glob; do
        for candidate in "$project"/$glob; do
            [[ -f "$candidate" ]] && grep -qF -- "$marker" "$candidate" && file="$candidate"
        done
    done < <(rule '.queue.files // [] | .[]')
    since=$cutoff
    if [[ -n "$file" ]]; then
        touched=$(stat -c %Y "$file")
        ((touched > since)) && since=$touched
    fi
    mapfile -t specs < <(rule '.queue.paths // [] | .[] | ":(glob)" + .')
    found=()
    for repo in "${repos[@]}"; do
        git -C "$repo" rev-parse --verify -q "refs/heads/$branch" >/dev/null || continue
        mapfile -t hits < <(git -C "$repo" log --format=%H --since="@$since" "refs/heads/$branch" -- "${specs[@]}" 2>/dev/null || true)
        ((${#hits[@]})) || continue
        new_key "queue:$repo:${hits[0]}" || continue
        found+=("$(basename "$repo") ${#hits[@]}")
    done
    if ((${#found[@]})); then
        where=${file#"$project"/}
        lines+=("$(rule '.queue.message // "Commits touched deploy-sensitive files; add their manual steps to the queue."') [queue: ${where:-none open}; commits: ${found[*]}]")
    fi
fi

((${#lines[@]})) || exit 0
printf '%s\n' "${fresh[@]}" >>"$seen"
reason=$(printf '%s\n' "${lines[@]}")
jq -n --arg r "$reason" '{decision: "block", reason: $r}'
