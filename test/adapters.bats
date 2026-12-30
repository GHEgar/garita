load helpers

ADAPTER="$ROOT/adapters/hook.sh"

setup() {
    setup_project
}

codex_bash() {
    jq -n --arg c "$1" --arg d "$PROJECT" '{cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' | "$ADAPTER" codex guard-git
}

codex_patch() {
    jq -n --arg c "$1" --arg d "$PROJECT" '{cwd: $d, tool_name: "apply_patch", tool_input: {command: $c}}' | "$ADAPTER" codex "$2"
}

gemini_tool() {
    jq -n --arg t "$1" --argjson i "$2" --arg d "$PROJECT" '{cwd: $d, tool_name: $t, tool_input: $i}' | "$ADAPTER" gemini "$3"
}

gemini_decision() {
    printf '%s' "$output" | jq -r '.decision'
}

@test 'codex: push is denied with the configured message' {
    write_config '{"git": {"pushMessage": "Push prohibido."}}'
    run codex_bash 'git push origin main'
    [[ "$status" -eq 0 ]]
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == 'Push prohibido.' ]]
}

@test 'codex: commit passes because codex cannot ask' {
    run codex_bash 'git commit -m "feat: x"'
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'codex: push in ask mode is denied because codex cannot ask' {
    write_config '{"git": {"push": "ask", "pushMessage": "Push a mano."}}'
    run codex_bash 'git push origin develop'
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == 'Push a mano.' ]]
}

@test 'codex: commit and push in ask mode is denied' {
    write_config '{"git": {"push": "ask"}}'
    run codex_bash 'git commit -m "feat: x" && git push'
    [[ "$(decision)" == deny ]]
}

@test 'codex: repeating a remote delete in ask mode stays denied' {
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    write_config '{"git": {"push": "ask"}}'
    run codex_bash 'git push origin --delete vieja'
    [[ "$(decision)" == deny ]]
    run codex_bash 'git push origin --delete vieja'
    [[ "$(decision)" == deny ]]
}

@test 'codex: commit passes with push in ask mode' {
    write_config '{"git": {"push": "ask"}}'
    run codex_bash 'git commit -m "feat: x"'
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'codex: commit with -F is denied' {
    run codex_bash 'git commit -F msg.txt'
    [[ "$(decision)" == deny ]]
}

@test 'codex: attribution in a commit is denied' {
    run codex_bash 'git commit -m "feat: x" -m "Co-Authored-By: Bot <bot@example.com>"'
    [[ "$(decision)" == deny ]]
}

@test 'codex: harmless command passes' {
    run codex_bash 'ls -la'
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'codex: apply_patch adding a file is checked by content rules' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run codex_patch $'*** Begin Patch\n*** Add File: conf/app.yml\n+clave: secreto\n*** End Patch' guard-content
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == 'Sin secretos.' ]]
}

@test 'codex: apply_patch only checks added lines' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run codex_patch $'*** Begin Patch\n*** Update File: app.yml\n@@\n-clave: secreto\n+clave: valor\n*** End Patch' guard-content
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'codex: apply_patch checks every file in the patch' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run codex_patch $'*** Begin Patch\n*** Add File: a.md\n+secreto\n*** Update File: b.yml\n@@\n+secreto\n*** End Patch' guard-content
    [[ "$(decision)" == deny ]]
}

@test 'codex: apply_patch uses the destination of a move' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run codex_patch $'*** Begin Patch\n*** Update File: a.md\n*** Move to: a.yml\n@@\n+secreto\n*** End Patch' guard-content
    [[ "$(decision)" == deny ]]
}

@test 'codex: relative patch paths resolve against cwd for globs with a slash' {
    write_config '{"content": [{"files": ["docs/*.md"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run codex_patch $'*** Begin Patch\n*** Add File: docs/a.md\n+secreto\n*** End Patch' guard-content
    [[ "$(decision)" == deny ]]
}

@test 'codex: apply_patch on CLAUDE.md mirrors it' {
    printf 'hola\n' >"$PROJECT/CLAUDE.md"
    run codex_patch $'*** Begin Patch\n*** Update File: CLAUDE.md\n@@\n+hola\n*** End Patch' mirror
    [[ "$status" -eq 0 ]]
    cmp "$PROJECT/CLAUDE.md" "$PROJECT/AGENTS.md"
}

@test 'codex: project dir comes from cwd' {
    unset CLAUDE_PROJECT_DIR
    run codex_bash 'git push'
    [[ "$(decision)" == deny ]]
}

@test 'codex: without config nothing is decided' {
    rm "$PROJECT/.claude/garita.json"
    run codex_bash 'git push'
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'gemini: push is denied' {
    run gemini_tool run_shell_command '{"command": "git push"}' guard-git
    [[ "$status" -eq 0 ]]
    [[ "$(gemini_decision)" == deny ]]
    [[ "$(printf '%s' "$output" | jq -r '.reason')" == *blocked* ]]
}

@test 'gemini: harmless command is allowed explicitly' {
    run gemini_tool run_shell_command '{"command": "ls"}' guard-git
    [[ "$(gemini_decision)" == allow ]]
}

@test 'gemini: commit is allowed because gemini cannot ask' {
    run gemini_tool run_shell_command '{"command": "git commit -m \"feat: x\""}' guard-git
    [[ "$(gemini_decision)" == allow ]]
}

@test 'gemini: push in ask mode is denied because gemini cannot ask' {
    write_config '{"git": {"push": "ask"}}'
    run gemini_tool run_shell_command '{"command": "git push origin develop"}' guard-git
    [[ "$(gemini_decision)" == deny ]]
}

@test 'gemini: commit is allowed with push in ask mode' {
    write_config '{"git": {"push": "ask"}}'
    run gemini_tool run_shell_command '{"command": "git commit -m \"feat: x\""}' guard-git
    [[ "$(gemini_decision)" == allow ]]
}

@test 'gemini: write_file is checked by content rules' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run gemini_tool write_file "$(jq -n --arg p "$PROJECT/a.yml" '{file_path: $p, content: "secreto"}')" guard-content
    [[ "$(gemini_decision)" == deny ]]
    [[ "$(printf '%s' "$output" | jq -r '.reason')" == 'Sin secretos.' ]]
}

@test 'gemini: replace checks new_string' {
    write_config '{"content": [{"files": ["*.yml"], "pattern": "secreto", "message": "Sin secretos."}]}'
    run gemini_tool replace "$(jq -n --arg p "$PROJECT/a.yml" '{file_path: $p, old_string: "x", new_string: "secreto"}')" guard-content
    [[ "$(gemini_decision)" == deny ]]
}

@test 'gemini: write_file on CLAUDE.md mirrors it' {
    printf 'hola\n' >"$PROJECT/CLAUDE.md"
    run gemini_tool write_file "$(jq -n --arg p "$PROJECT/CLAUDE.md" '{file_path: $p, content: "hola"}')" mirror
    [[ "$status" -eq 0 ]]
    [[ -z "$output" || "$output" == *synced* ]]
    cmp "$PROJECT/CLAUDE.md" "$PROJECT/AGENTS.md"
}

@test 'gemini: project dir comes from GEMINI_PROJECT_DIR' {
    unset CLAUDE_PROJECT_DIR
    run env GEMINI_PROJECT_DIR="$PROJECT" "$ADAPTER" gemini guard-git <<<'{"tool_name": "run_shell_command", "tool_input": {"command": "git push"}}'
    [[ "$(gemini_decision)" == deny ]]
}

@test 'broken input that mentions push is blocked' {
    run "$ADAPTER" codex guard-git <<<'{ git push'
    [[ "$status" -eq 2 ]]
}

@test 'broken input without push lets the call through' {
    run "$ADAPTER" gemini guard-content <<<'{ nada'
    [[ "$status" -eq 0 ]]
}

@test 'unknown harness does nothing' {
    run "$ADAPTER" otro guard-git <<<'{"tool_input": {"command": "ls"}}'
    [[ "$status" -eq 0 ]]
    [[ "$output" == usage:* ]]
}
