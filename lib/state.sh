#!/usr/bin/env bash

garita_state_dir() {
    local dir="${GARITA_STATE_DIR:-${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/garita}/$1"
    mkdir -p "$dir"
    printf '%s' "$dir"
}

garita_model_of() {
    jq -r '(.to_model // .model // "") | if type == "object" then (.id // .display_name // "") else . end'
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
