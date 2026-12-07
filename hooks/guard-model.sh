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

session_model() {
    garita_current_model "$(in_input '.session_id // ""')" "$(in_input '.transcript_path // ""')"
}

agent_model() {
    local sub="${2:-$(garita_agent_model "$1")}"
    [[ "$sub" == inherit && -n "${CLAUDE_CODE_SUBAGENT_MODEL:-}" ]] && sub=$CLAUDE_CODE_SUBAGENT_MODEL
    [[ "$sub" == inherit ]] && sub=$(session_model)
    printf '%s' "$sub"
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
        [[ -f "$(garita_state_dir critical)/$(in_input '.session_id // ""')" ]] || exit 0
        trap 'deny "garita: guard-model failed on a critical session; blocked until it is fixed."' ERR
        [[ "$target" == fork ]] && override=""
        sub=$(agent_model "${target:-general-purpose}" "$override")
        [[ -n "$sub" ]] || deny "garita: this session is on critical work and the model of ${target} is unknown; pass model: ${require%%|*} or pick an agent pinned to $require."
        printf '%s' "$sub" | grep -qiE -- "$require" && exit 0
        deny "garita: this session is on critical work; ${target} runs $sub, not $require. Do it yourself or pass model: ${require%%|*}."
        ;;
esac

[[ "$critical" == true ]] || exit 0
trap 'block "garita: guard-model failed on critical work; blocked until it is fixed."' ERR

agent=$(in_input '.agent_type // ""')
if [[ -n "$agent" ]]; then
    [[ " $agents " == *" $agent "* ]] && exit 0
    sub=$(agent_model "$agent")
    [[ -n "$sub" ]] && printf '%s' "$sub" | grep -qiE -- "$require" && exit 0
    block "$message (subagent $agent runs ${sub:-an unknown model} and is not one of: ${agents:-none})"
fi

model=$(session_model)
[[ -n "$model" ]] || block "$message (current model unknown)"
if printf '%s' "$model" | grep -qiE -- "$require"; then
    session=$(in_input '.session_id // ""')
    [[ -n "$session" ]] && : >"$(garita_state_dir critical)/$session"
    exit 0
fi
block "$message (current model: $model)"
