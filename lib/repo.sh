#!/usr/bin/env bash

garita_abs() {
    local path="${2/#\~/$HOME}"
    [[ "$path" == /* ]] || path="$1/$path"
    printf '%s' "$path"
}

garita_dir() {
    local input="$1" flat="$2" dir found
    dir=$(printf '%s' "$input" | jq -r '.cwd // ""')
    dir=${dir:-${CLAUDE_PROJECT_DIR:-$(pwd)}}
    found=$({ printf '%s' "$flat" | grep -oE '(^|[;&|(][[:space:]]*)cd[[:space:]]+[^[:space:];&|)]+' || true; } | tail -1 | sed -E 's#.*cd[[:space:]]+##')
    [[ -n "$found" ]] && dir=$(garita_abs "$dir" "$found")
    found=$({ printf '%s' "$flat" | grep -oE '(^|[^[:alnum:]_.-])git([[:space:]]+-c[[:space:]]+[^[:space:]]+)*[[:space:]]+-C[[:space:]]+[^[:space:];&|)]+' || true; } | tail -1 | sed -E 's#.*-C[[:space:]]+##')
    [[ -n "$found" ]] && dir=$(garita_abs "$dir" "$found")
    printf '%s' "$dir"
}

garita_protected() {
    local config="$1" branch="${2#refs/heads/}"
    [[ -n "$branch" ]] || return 1
    while IFS= read -r rule; do
        [[ -n "$rule" ]] || continue
        if [[ "$branch" =~ ^($(printf '%s' "$rule" | jq -r '.branch'))$ ]]; then
            printf '%s' "$rule" | jq -c --arg b "$branch" '. + {name: $b, message: (.message // "\($b) only takes changes through pull requests.")}'
            return 0
        fi
    done < <(printf '%s' "$config" | jq -c '.protected // [] | .[]')
    return 1
}
