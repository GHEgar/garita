load helpers

SCHEMA="$BATS_TEST_DIRNAME/../schema/garita.schema.json"

validate() {
    jq -rn --slurpfile s "$SCHEMA" --slurpfile v "$1" '[$s[0], $v[0]]' | jq -r -f "$BATS_TEST_DIRNAME/schema.jq"
}

@test 'defaults match the schema' {
    run validate "$ROOT/defaults.json"
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'a full config matches the schema' {
    cat >"$BATS_TEST_TMPDIR/full.json" <<'JSON'
{
    "git": {
        "pushMessage": "Push is done by the user.",
        "refsMessage": "Writing remote refs is a push.",
        "extraDeny": [{ "pattern": "deploy-prod", "message": "The user deploys." }],
        "attributionPatterns": ["co-authored-by:", "generated with"],
        "attributionMessage": "No agent attributions.",
        "confirmCommit": true,
        "confirmMessage": "Check repository, branch and message.",
        "denyCommitFile": true,
        "commitFileMessage": "Use git commit -m."
    },
    "content": [{ "files": ["compose*.y*ml"], "pattern": "\\$\\{[A-Za-z_]+:?-", "message": "No inline defaults." }],
    "mirror": [{ "from": "CLAUDE.md", "to": "AGENTS.md" }]
}
JSON
    run validate "$BATS_TEST_TMPDIR/full.json"
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test 'unknown keys are reported' {
    printf '%s' '{"git": {"pushMesage": "x"}, "mirorr": []}' >"$BATS_TEST_TMPDIR/bad.json"
    run validate "$BATS_TEST_TMPDIR/bad.json"
    [[ "$output" == *'unknown key pushMesage'* ]]
    [[ "$output" == *'unknown key mirorr'* ]]
}

@test 'wrong types and missing fields are reported' {
    printf '%s' '{"git": {"confirmCommit": "no", "extraDeny": [{"pattern": "x"}]}, "content": [{"files": [], "pattern": "a", "message": "b"}]}' >"$BATS_TEST_TMPDIR/bad.json"
    run validate "$BATS_TEST_TMPDIR/bad.json"
    [[ "$output" == *'confirmCommit: expected boolean'* ]]
    [[ "$output" == *'extraDeny[0]: missing message'* ]]
    [[ "$output" == *'files: too few items'* ]]
}
