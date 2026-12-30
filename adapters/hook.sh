#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"

harness="${1:-}"
hook="${2:-}"
hooks_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../hooks" && pwd)"

input=$(cat)
trap 'if [[ "$hook" == guard-git && "$input" == *push* ]]; then garita_fail_closed "$harness $hook"; else garita_fail_open "$harness $hook"; fi' ERR

case "$harness" in
    codex | gemini) ;;
    *) echo "usage: hook.sh <codex|gemini> <guard-git|guard-content|mirror>" >&2; exit 0 ;;
esac
case "$hook" in
    guard-git | guard-content | mirror) ;;
    *) echo "usage: hook.sh <codex|gemini> <guard-git|guard-content|mirror>" >&2; exit 0 ;;
esac

cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')
export CLAUDE_PROJECT_DIR="${GEMINI_PROJECT_DIR:-${CLAUDE_PROJECT_DIR:-${cwd:-$(pwd)}}}"

payloads() {
    if [[ "$(printf '%s' "$input" | jq -r '.tool_name // ""')" == apply_patch ]]; then
        printf '%s' "$input" | jq -c -f "$(dirname "${BASH_SOURCE[0]}")/apply_patch.jq"
    else
        printf '%s' "$input" | jq -c '{tool_input: .tool_input}'
    fi
}

deny_for() {
    if [[ "$harness" == gemini ]]; then
        jq -n --arg r "$1" '{decision: "deny", reason: $r}'
    else
        jq -n --arg r "$1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
    fi
    exit 0
}

list=$(payloads)

while IFS= read -r payload; do
    [[ -n "$payload" ]] || continue
    status=0
    output=$(printf '%s' "$payload" | GARITA_NO_ASK=1 "$hooks_dir/$hook.sh") || status=$?
    if [[ "$status" -eq 2 ]]; then
        exit 2
    fi
    [[ "$hook" != mirror && -n "$output" ]] || continue
    if [[ "$(printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecision')" == deny ]]; then
        deny_for "$(printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
    fi
done <<<"$list"

if [[ "$harness" == gemini && "$hook" != mirror ]]; then
    jq -n '{decision: "allow"}'
fi

exit 0
