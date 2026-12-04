#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/config.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/decision.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/state.sh"

input=$(cat)
trap 'garita_fail_open model-state' ERR

config=$(garita_config)
[[ -n "$config" ]] || exit 0
[[ "$(printf '%s' "$config" | jq -r '.model != null')" == true ]] || exit 0

session=$(printf '%s' "$input" | jq -r '.session_id // ""')
model=$(printf '%s' "$input" | garita_model_of)
[[ -n "$session" && -n "$model" ]] || exit 0

printf '%s' "$model" >"$(garita_state_dir model)/$session"
