load helpers

GATES='{"gates": [{"base": "staging", "message": "Checks first."}, {"base": "production", "head": "hotfix/.*", "message": "Hotfix checks first."}]}'

setup() {
    setup_project
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    write_config "$GATES"
    REPO="$BATS_TEST_TMPDIR/repo"
    git init -q -b develop "$REPO"
    git -C "$REPO" remote add origin git@github.com:acme/app.git
    git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
}

pr() {
    jq -n --arg c "$1" --arg d "$REPO" '{tool_input: {command: $c}, cwd: $d}' | "$ROOT/hooks/guard-pr.sh"
}

checked() {
    (cd "$REPO" && "$ROOT/bin/garita-checked" "$@")
}

@test 'other commands pass' {
    run pr 'gh pr list --base staging'
    [[ "$(decision)" == allow ]]
}

@test 'ungated base passes' {
    run pr 'gh pr create --base develop --title x'
    [[ "$(decision)" == allow ]]
}

@test 'gated base without checks is denied' {
    run pr 'gh pr create --base staging --title x'
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *'Checks first.'*'acme/app develop'* ]]
}

@test 'recorded checks let the PR through' {
    checked --note 'mwg ok' -- true
    run pr 'gh pr create -B staging --title x'
    [[ "$(decision)" == allow ]]
}

@test 'failed command records nothing' {
    run checked -- false
    [[ "$status" -ne 0 ]]
    run pr 'gh pr create --base=staging --title x'
    [[ "$(decision)" == deny ]]
}

@test 'new commit invalidates the checks' {
    checked -- true
    git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m more
    run pr 'gh pr create --base staging'
    [[ "$(decision)" == deny ]]
    [[ "$(reason)" == *changed* ]]
}

@test 'head pattern scopes the gate' {
    run pr 'gh pr create --base production --head staging'
    [[ "$(decision)" == allow ]]
    run pr 'gh pr create --base production --head hotfix/x'
    [[ "$(decision)" == deny ]]
}

@test 'hotfix branch with checks passes' {
    git -C "$REPO" checkout -q -b hotfix/x
    checked -- true
    run pr "cd $REPO && gh pr create --base production --title 'fix: x'"
    [[ "$(decision)" == allow ]]
}

@test 'repo flag is used for the lookup' {
    checked -- true
    run bash -c "jq -n --arg c 'gh pr create -R acme/other --base staging --head develop' '{tool_input: {command: \$c}, cwd: \"/\"}' | '$ROOT/hooks/guard-pr.sh'"
    [[ "$(decision)" == deny ]]
}
