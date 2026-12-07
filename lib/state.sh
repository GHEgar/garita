#!/usr/bin/env bash

garita_state_dir() {
    local dir="${GARITA_STATE_DIR:-${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/garita}/$1"
    mkdir -p "$dir"
    printf '%s' "$dir"
}

garita_model_of() {
    jq -r '(.to_model // .model // "") | if type == "object" then (.id // .display_name // "") else . end'
}

garita_current_model() {
    local session="$1" transcript="$2" state model="" file
    state="$(garita_state_dir model)/$session"
    [[ -n "$session" && -f "$state" ]] && model=$(cat "$state")
    if [[ -z "$model" && -n "$transcript" && -f "$transcript" ]]; then
        model=$({ tac "$transcript" | grep -m1 -oE '"(modelId|model)":"claude-[A-Za-z0-9.-]+"' || true; } | sed -E 's/.*:"([^"]+)"/\1/')
    fi
    [[ -n "$model" ]] || model="${ANTHROPIC_MODEL:-}"
    if [[ -z "$model" ]]; then
        for file in "${CLAUDE_PROJECT_DIR:-$(pwd)}/.claude/settings.local.json" "${CLAUDE_PROJECT_DIR:-$(pwd)}/.claude/settings.json" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"; do
            [[ -f "$file" ]] || continue
            model=$(jq -r '.model // "" | if type == "string" then . else "" end' "$file" 2>/dev/null || true)
            [[ -n "$model" ]] && break
        done
    fi
    printf '%s' "$model"
}

garita_agent_model() {
    local name="$1" base="${1##*:}" plugin="" file dir model
    [[ "$name" == *:* ]] && plugin="${name%%:*}"
    local dirs=("${CLAUDE_PROJECT_DIR:-$(pwd)}/.claude/agents" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agents")
    if [[ -n "$plugin" ]]; then
        dirs=()
        for dir in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/cache/*/"$plugin"/*/agents; do
            [[ -d "$dir" ]] && dirs+=("$dir")
        done
    fi
    for dir in "${dirs[@]}"; do
        for file in "$dir"/*.md; do
            [[ -f "$file" ]] || continue
            sed -n '2,/^---$/p' "$file" | grep -qE "^name:[[:space:]]*['\"]?${base}['\"]?[[:space:]]*$" || continue
            model=$(sed -n '2,/^---$/p' "$file" | sed -nE "s/^model:[[:space:]]*['\"]?([^'\"[:space:]]*).*/\1/p" | head -1)
            printf '%s' "${model:-inherit}"
            return 0
        done
    done
    case "$name" in
        general-purpose | fork | claude) printf 'inherit' ;;
    esac
}

garita_slug() {
    sed -E 's#\.git$##; s#^.*[:/]([^/:]+/[^/]+)$#\1#'
}

garita_marker() {
    garita_state_dir checks >/dev/null
    printf '%s/%s' "$(garita_state_dir checks)" "$(printf '%s\n%s' "$1" "$2" | sha256sum | cut -c1-32)"
}

garita_expand() {
    local entry path
    for entry in "$@"; do
        entry="${entry/#\~/$HOME}"
        for path in $entry; do
            [[ -d "$path/.git" || -f "$path/.git" ]] && printf '%s\n' "$path"
        done
    done
}
