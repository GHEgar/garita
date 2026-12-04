load helpers

setup() {
    setup_project
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    REMOTE="$BATS_TEST_TMPDIR/remote.git"
    REPOS="$BATS_TEST_TMPDIR/repos"
    REPO="$REPOS/app"
    git init -q --bare "$REMOTE"
    git init -q -b develop "$REPO"
    git -C "$REPO" remote add origin "$REMOTE"
    commit init
    git -C "$REPO" push -q origin develop:staging develop
    git -C "$REPO" fetch -q origin
    mkdir -p "$PROJECT/runbook"
    write_config "$(jq -n --arg r "$REPOS/*" '{reminders: {repos: [$r], ahead: [{from: "develop", to: "staging", message: "Open the PR."}], queue: {files: ["runbook/deploy-*.md"], marker: "Sin fecha", paths: ["**/.env*.example"], message: "Queue it."}}}')"
}

commit() {
    git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$1"
}

commit_file() {
    mkdir -p "$(dirname "$REPO/$1")"
    echo x >>"$REPO/$1"
    git -C "$REPO" add "$1"
    git -C "$REPO" -c user.name=t -c user.email=t@t commit -q -m "touch $1"
}

stop() {
    jq -n --argjson a "${1:-false}" '{hook_event_name: "Stop", stop_hook_active: $a}' | "$ROOT/hooks/remind-sync.sh"
}

@test 'in sync says nothing' {
    run stop
    [[ -z "$output" ]]
}

@test 'develop ahead of staging blocks the stop' {
    commit feature
    run stop
    [[ "$(printf '%s' "$output" | jq -r .decision)" == block ]]
    [[ "$output" == *'Open the PR.'*'app +1'* ]]
}

@test 'reminds only once per commit' {
    commit feature
    run stop
    [[ -n "$output" ]]
    run stop
    [[ -z "$output" ]]
    commit another
    run stop
    [[ -n "$output" ]]
}

@test 'already continuing does not block again' {
    commit feature
    run stop true
    [[ -z "$output" ]]
}

@test 'merged upstream is detected after fetch' {
    commit feature
    git -C "$REPO" push -q origin develop:staging
    git -C "$REPO" update-ref refs/remotes/origin/staging HEAD~1
    run stop
    [[ -z "$output" ]]
}

@test 'sensitive commit without queue update reminds' {
    printf '**Sin fecha.**\n' >"$PROJECT/runbook/deploy-enero-2027.md"
    touch -d '-1 hour' "$PROJECT/runbook/deploy-enero-2027.md"
    git -C "$REPO" push -q origin develop:staging
    commit_file api/.env.example
    git -C "$REPO" push -q origin develop:staging
    git -C "$REPO" fetch -q origin
    run stop
    [[ "$output" == *'Queue it.'*'runbook/deploy-enero-2027.md'*'app 1'* ]]
}

@test 'queue updated after the commit is quiet' {
    printf '**Sin fecha.**\n' >"$PROJECT/runbook/deploy-enero-2027.md"
    commit_file api/.env.example
    git -C "$REPO" push -q origin develop:staging
    git -C "$REPO" fetch -q origin
    touch -d '+1 minute' "$PROJECT/runbook/deploy-enero-2027.md"
    run stop
    [[ -z "$output" ]]
}

@test 'no open queue is reported' {
    printf '2027-01-10\n' >"$PROJECT/runbook/deploy-enero-2027.md"
    commit_file .env.production.example
    git -C "$REPO" push -q origin develop:staging
    git -C "$REPO" fetch -q origin
    run stop
    [[ "$output" == *'none open'* ]]
}
