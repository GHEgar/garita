#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/state.sh"

input=$(cat)
event=$(printf '%s' "$input" | jq -r '.hook_event_name // "PreToolUse"' 2>/dev/null || echo PreToolUse)

block() {
    if [[ "$event" == UserPromptSubmit ]]; then
        jq -n --arg r "$1" '{decision: "block", reason: $r}'
        exit 0
    fi
    deny "$1"
}

trap 'garita_fail_open guard-model' ERR

config=$(garita_config)
[[ -n "$config" ]] || exit 0
rules=$(printf '%s' "$config" | jq -c '.model // empty')
[[ -n "$rules" ]] || exit 0

rule() {
    printf '%s' "$rules" | jq -r "$1"
}

in_input() {
    printf '%s' "$input" | jq -r "$1"
}

any_match() {
    local text="$1" key="$2" pattern
    while IFS= read -r pattern; do
        [[ -n "$pattern" ]] || continue
        printf '%s' "$text" | grep -qiE -- "$pattern" && return 0
    done < <(rule ".${key} // [] | .[]")
    return 1
}

any_glob() {
    local path="$1" glob
    while IFS= read -r glob; do
        [[ -n "$glob" ]] || continue
        # shellcheck disable=SC2053
        [[ "$path" == $glob ]] && return 0
    done < <(rule '.files // [] | .[]')
    return 1
}

require=$(rule '.require // "opus"')
message=$(rule '.message // "This is critical work and needs the required model. Switch with /model and try again."')
agents=$(rule '.agents // [] | join(" ")')
tool=$(in_input '.tool_name // ""')
critical=false

case "$event:$tool" in
    UserPromptSubmit:*)
        any_match "$(in_input '.prompt // ""')" prompts && critical=true
        ;;
    *:Bash)
        any_match "$(in_input '.tool_input.command // ""')" commands && critical=true
        ;;
    *:Write | *:Edit | *:MultiEdit | *:NotebookEdit)
        project="${CLAUDE_PROJECT_DIR:-$(pwd)}"
        path=$(in_input '.tool_input.file_path // .tool_input.notebook_path // ""')
        any_glob "${path#"$project"/}" && critical=true
        ;;
    *:Agent | *:Task)
        target=$(in_input '.tool_input.subagent_type // ""')
        override=$(in_input '.tool_input.model // ""')
        if [[ -n "$override" && " $agents " == *" $target "* ]] && ! printf '%s' "$override" | grep -qiE -- "$require"; then
            deny "garita: $target is pinned to $require; do not override its model with $override."
        fi
        exit 0
        ;;
esac

[[ "$critical" == true ]] || exit 0
trap 'block "garita: guard-model failed on critical work; blocked until it is fixed."' ERR

agent=$(in_input '.agent_type // ""')
if [[ -n "$agent" ]]; then
    [[ " $agents " == *" $agent "* ]] && exit 0
    block "$message (subagent $agent is not one of: ${agents:-none})"
fi

session=$(in_input '.session_id // ""')
state="$(garita_state_dir model)/$session"
model=""
[[ -n "$session" && -f "$state" ]] && model=$(cat "$state")
[[ -n "$model" ]] || block "$message (current model unknown)"
printf '%s' "$model" | grep -qiE -- "$require" && exit 0
block "$message (current model: $model)"
