load helpers

RULES='{"model": {"require": "opus", "message": "Needs Opus.", "prompts": ["deploy to prod"], "commands": ["ssh[[:space:]]+prod"], "files": ["runbook/deploy-*.md"], "agents": ["ops"]}}'

setup() {
    setup_project
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    write_config "$RULES"
}

remember() {
    jq -n --arg s "$1" --arg m "$2" '{session_id: $s, hook_event_name: "SessionStart", model: $m}' | "$ROOT/hooks/model-state.sh"
}

switch() {
    jq -n --arg s "$1" --arg m "$2" '{session_id: $s, hook_event_name: "PostModelSwitch", to_model: $m}' | "$ROOT/hooks/model-state.sh"
}

bash_call() {
    jq -n --arg s "$1" --arg c "$2" --arg a "${3:-}" '{session_id: $s, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}} + (if $a == "" then {} else {agent_type: $a} end)' | "$ROOT/hooks/guard-model.sh"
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
