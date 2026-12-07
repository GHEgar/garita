load helpers

CONFIG='{"git": {"push": "ask"}, "protected": [{"branch": "production", "heads": "staging|hotfix/.*", "message": "Production only by PR."}]}'

setup() {
    setup_project
    export GARITA_STATE_DIR="$BATS_TEST_TMPDIR/state"
    write_config "$CONFIG"
    REPO="$BATS_TEST_TMPDIR/repo"
    git init -q -b develop "$REPO"
    git -C "$REPO" remote add origin git@github.com:acme/app.git
    git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    git -C "$REPO" branch production
    git -C "$REPO" branch staging
    BIN="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$BIN"
    export PATH="$BIN:$PATH"
    fake_pr '{"baseRefName": "staging", "headRefName": "develop"}'
}

fake_pr() {
    printf '#!/usr/bin/env bash\nprintf %%s %q\n' "$1" >"$BIN/gh"
    chmod +x "$BIN/gh"
}

run_in() {
    jq -n --arg c "$2" --arg d "$REPO" '{tool_input: {command: $c}, cwd: $d}' | "$ROOT/hooks/$1"
}

verdict() {
    run run_in "$2" "$3"
    [[ "$status" -eq 0 ]]
    local got
    got="$(decision)"
    if [[ "$got" != "$1" ]]; then
        echo "expected $1, got $got for: $3" >&2
        return 1
    fi
}

@test 'push to the protected branch is denied' {
    verdict deny guard-git.sh 'git push origin production'
    [[ "$(reason)" == 'Production only by PR. (direct push to production)' ]]
    verdict deny guard-git.sh 'git push origin HEAD:production'
    verdict deny guard-git.sh 'git push -u origin staging:refs/heads/production'
    verdict deny guard-git.sh "git -C $REPO push --all origin"
}

@test 'push from the protected checkout without refspec is denied' {
    git -C "$REPO" checkout -q production
    verdict deny guard-git.sh 'git push'
    verdict deny guard-git.sh 'git push origin HEAD'
    verdict ask guard-git.sh 'git push origin develop'
}

@test 'push to other branches still asks' {
    verdict ask guard-git.sh 'git push origin develop'
    verdict ask guard-git.sh 'git push origin develop:staging'
    verdict ask guard-git.sh 'git push'
}

@test 'commits on the protected checkout are denied' {
    git -C "$REPO" checkout -q production
    verdict deny guard-git.sh 'git commit -m "fix: x"'
    [[ "$(reason)" == *'new commits on production'* ]]
    verdict deny guard-git.sh 'git merge staging'
    verdict deny guard-git.sh 'git cherry-pick abc123'
    verdict deny guard-git.sh 'git rebase develop'
    verdict allow guard-git.sh 'git merge --ff-only origin/production'
    verdict allow guard-git.sh 'git pull'
}

@test 'git -C and cd point at the protected checkout' {
    git -C "$REPO" checkout -q production
    run bash -c "jq -n --arg c 'git -C $REPO commit -m x' '{tool_input: {command: \$c}, cwd: \"/\"}' | '$ROOT/hooks/guard-git.sh'"
    [[ "$(decision)" == deny ]]
    run bash -c "jq -n --arg c 'cd $REPO && git merge staging' '{tool_input: {command: \$c}, cwd: \"/\"}' | '$ROOT/hooks/guard-git.sh'"
    [[ "$(decision)" == deny ]]
}

@test 'commits elsewhere only ask' {
    verdict ask guard-git.sh 'git commit -m "fix: x"'
}

@test 'PR into the protected branch needs an allowed head' {
    verdict deny guard-pr.sh 'gh pr create --base production --title x'
    [[ "$(reason)" == 'Production only by PR. (develop may not target production)' ]]
    verdict allow guard-pr.sh 'gh pr create --base production --head staging'
    verdict allow guard-pr.sh 'gh pr create -B production -H hotfix/login'
    verdict allow guard-pr.sh 'gh pr create --base staging'
}

@test 'retargeting a PR checks its head' {
    verdict deny guard-pr.sh 'gh pr edit 12 --base production'
    fake_pr '{"baseRefName": "develop", "headRefName": "staging"}'
    verdict allow guard-pr.sh 'gh pr edit 12 --base production'
}

@test 'auto-merge into the protected branch is denied' {
    fake_pr '{"baseRefName": "production", "headRefName": "staging"}'
    verdict deny guard-pr.sh 'gh pr merge 12 --auto --merge'
    [[ "$(reason)" == *'auto-merge into production'* ]]
    verdict allow guard-pr.sh 'gh pr merge 12 --merge'
}

@test 'auto-merge elsewhere passes' {
    verdict allow guard-pr.sh 'gh pr merge --auto --merge'
}

@test 'unknown base asks' {
    fake_pr ''
    verdict ask guard-pr.sh 'gh pr merge 12 --auto'
}

@test 'without protected nothing changes' {
    write_config '{"git": {"push": "ask"}}'
    verdict ask guard-git.sh 'git push origin production'
    verdict allow guard-pr.sh 'gh pr merge 12 --auto'
}
