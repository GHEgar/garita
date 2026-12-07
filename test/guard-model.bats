load helpers

RULES='{"model": {"require": "opus", "message": "Needs Opus.", "prompts": ["deploy to prod"], "commands": ["ssh[[:space:]]+prod"], "files": ["runbook/deploy-*.md"], "agents": ["ops"]}}'

setup() {
    setup_project
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/home"
    unset ANTHROPIC_MODEL
    write_config "$RULES"
}

remember() {
    jq -n --arg s "$1" --arg m "$2" '{session_id: $s, hook_event_name: "SessionStart", model: $m}' | "$ROOT/hooks/model-state.sh"
}

switch() {
    jq -n --arg s "$1" --arg m "$2" '{session_id: $s, hook_event_name: "PostModelSwitch", to_model: $m}' | "$ROOT/hooks/model-state.sh"
}

bash_call() {
    jq -n --arg s "$1" --arg c "$2" --arg a "${3:-}" --arg t "${TRANSCRIPT:-}" '{session_id: $s, transcript_path: $t, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}} + (if $a == "" then {} else {agent_type: $a} end)' | "$ROOT/hooks/guard-model.sh"
}

prompt() {
    jq -n --arg s "$1" --arg p "$2" '{session_id: $s, hook_event_name: "UserPromptSubmit", prompt: $p}' | "$ROOT/hooks/guard-model.sh"
}

@test 'no model section does nothing' {
    write_config '{}'
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
}

@test 'critical command with opus passes' {
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
}

@test 'critical command with sonnet is denied' {
    remember s1 claude-sonnet-5-5
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *'Needs Opus.'*'claude-sonnet-5-5'* ]]
}

@test 'unknown model fails closed on critical work' {
    run bash_call s9 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *unknown* ]]
}

@test 'model is read from the transcript when there is no state' {
    TRANSCRIPT="$BATS_TEST_TMPDIR/t.jsonl"
    printf '%s\n' '{"type":"attachment","attachment":{"type":"model","identity":{"modelId":"claude-sonnet-5-5"}}}' '{"type":"assistant","message":{"model":"claude-opus-5-5"}}' >"$TRANSCRIPT"
    run bash_call s9 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
    printf '%s\n' '{"type":"attachment","attachment":{"type":"model","identity":{"modelId":"claude-sonnet-5-5"}}}' >>"$TRANSCRIPT"
    run bash_call s9 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
}

@test 'model falls back to the settings default' {
    mkdir -p "$CLAUDE_CONFIG_DIR"
    printf '{"model": "opus"}' >"$CLAUDE_CONFIG_DIR/settings.json"
    run bash_call s9 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
    printf '{"model": "sonnet"}' >"$PROJECT/.claude/settings.json"
    run bash_call s9 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
}

@test 'recorded state wins over transcript and settings' {
    mkdir -p "$CLAUDE_CONFIG_DIR"
    printf '{"model": "opus"}' >"$CLAUDE_CONFIG_DIR/settings.json"
    TRANSCRIPT="$BATS_TEST_TMPDIR/t.jsonl"
    printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-5-5"}}' >"$TRANSCRIPT"
    switch s1 claude-sonnet-5-5
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
}

@test 'non critical command passes with any model' {
    remember s1 claude-haiku-5-5
    run bash_call s1 'git status'
    [[ "$(decision)" == allow ]]
}

@test 'model switch is tracked' {
    remember s1 claude-opus-5-5
    switch s1 claude-sonnet-5-5
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == deny ]]
    switch s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
}

@test 'model given as object is read' {
    jq -n '{session_id: "s1", model: {id: "claude-opus-5-5", display_name: "Opus"}}' | "$ROOT/hooks/model-state.sh"
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
}

@test 'critical prompt with sonnet is blocked' {
    remember s1 claude-sonnet-5-5
    run prompt s1 'ok, Deploy to PROD now'
    [[ "$(printf '%s' "$output" | jq -r .decision)" == block ]]
}

@test 'plain prompt with sonnet passes' {
    remember s1 claude-sonnet-5-5
    run prompt s1 'fix the button'
    [[ -z "$output" ]]
}

@test 'critical file edit with sonnet is denied' {
    remember s1 claude-sonnet-5-5
    run bash -c "jq -n --arg p '$PROJECT/runbook/deploy-enero-2027.md' '{session_id: \"s1\", tool_name: \"Edit\", tool_input: {file_path: \$p}}' | '$ROOT/hooks/guard-model.sh'"
    [[ "$(decision)" == deny ]]
}

@test 'other file edit passes' {
    remember s1 claude-sonnet-5-5
    run bash -c "jq -n --arg p '$PROJECT/runbook/README.md' '{session_id: \"s1\", tool_name: \"Edit\", tool_input: {file_path: \$p}}' | '$ROOT/hooks/guard-model.sh'"
    [[ "$(decision)" == allow ]]
}

@test 'pinned subagent may do critical work' {
    remember s1 claude-sonnet-5-5
    run bash_call s1 'ssh prod uptime' ops
    [[ "$(decision)" == allow ]]
}

@test 'other subagent may not do critical work even under opus' {
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime' Explore
    [[ "$(decision)" == deny ]]
}

@test 'overriding the model of a pinned agent is denied' {
    run bash -c "jq -n '{session_id: \"s1\", tool_name: \"Agent\", tool_input: {subagent_type: \"ops\", model: \"sonnet\"}}' | '$ROOT/hooks/guard-model.sh'"
    [[ "$(decision)" == deny ]]
}

@test 'calling a pinned agent without override passes' {
    run bash -c "jq -n '{session_id: \"s1\", tool_name: \"Agent\", tool_input: {subagent_type: \"ops\"}}' | '$ROOT/hooks/guard-model.sh'"
    [[ "$(decision)" == allow ]]
}

agent_call() {
    jq -n --arg s "$1" --arg t "$2" --arg m "${3:-}" '{session_id: $s, hook_event_name: "PreToolUse", tool_name: "Agent", tool_input: ({subagent_type: $t} + (if $m == "" then {} else {model: $m} end))}' | "$ROOT/hooks/guard-model.sh"
}

pin_agent() {
    mkdir -p "$PROJECT/.claude/agents"
    printf -- '---\nname: %s\n%s---\nbody\n' "$1" "${2:+model: $2
}" >"$PROJECT/.claude/agents/$1.md"
}

@test 'require accepts alternatives' {
    write_config '{"model": {"require": "opus|fable", "commands": ["ssh[[:space:]]+prod"]}}'
    remember s1 claude-fable-5-2
    run bash_call s1 'ssh prod uptime'
    [[ "$(decision)" == allow ]]
}

@test 'any agent passes before the session touches critical work' {
    pin_agent editor sonnet
    remember s1 claude-opus-5-5
    run agent_call s1 editor
    [[ "$(decision)" == allow ]]
}

@test 'a critical session denies agents on another model' {
    pin_agent editor sonnet
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime'
    run agent_call s1 editor
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *sonnet* ]]
}

@test 'a critical session allows agents on the required model' {
    pin_agent editor sonnet
    pin_agent planner opus
    pin_agent helper
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime'
    run agent_call s1 planner
    [[ "$(decision)" == allow ]]
    run agent_call s1 helper
    [[ "$(decision)" == allow ]]
    run agent_call s1 general-purpose
    [[ "$(decision)" == allow ]]
    run agent_call s1 editor opus
    [[ "$(decision)" == allow ]]
}

@test 'a critical session denies agents of unknown model' {
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime'
    run agent_call s1 Explore
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *unknown* ]]
}

@test 'a subagent on the required model may do critical work' {
    pin_agent planner opus
    pin_agent editor sonnet
    remember s1 claude-opus-5-5
    run bash_call s1 'ssh prod uptime' planner
    [[ "$(decision)" == allow ]]
    run bash_call s1 'ssh prod uptime' editor
    [[ "$(decision)" == deny ]]
}
