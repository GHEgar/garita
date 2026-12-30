# <picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/icon-dark.svg"><img src=".github/assets/icon-light.svg" width="36" height="36" alt=""></picture> garita

[![license](https://img.shields.io/github/license/GHEgar/garita)](LICENSE)

Guards for agent context repos: blocks git push, rejects agent attributions, confirms commits, enforces content rules

A Claude Code plugin, with adapters for opencode, Codex and Gemini CLI, that guards agent context
repositories:

- **Blocks `git push`** and its usual evasions: command prefixes (`command`, `env`, `sudo`,
  `timeout`…), absolute paths to `git`, global options (`git -C dir push`), subshells, `bash -c`,
  multi-line commands, quote and backslash tricks (`gi""t push`, `\git push`), `eval`, `xargs`,
  `find -exec`, `watch`, aliases that run push and `gh api` writes to `/git/refs`.
- **Rejects agent attributions** (`Co-Authored-By`, `Generated with`, 🤖…) in commit, merge, tag,
  rebase and friends.
- **Asks for confirmation** before every `git commit`, and denies `-F/--file` so the message can be
  reviewed.
- **Content rules**: deny writes whose content matches a regex in files that match a glob.
- **Mirrors files** after an edit, by default `CLAUDE.md` → `AGENTS.md` at the project root.
- **Links context fichas**: `bin/link-context.sh` symlinks `repos/<name>/CLAUDE.md` from a context repo
  into each code repo as `CLAUDE.md` and `AGENTS.md`, excluded via `.git/info/exclude`. A `.nolink`
  file next to a ficha skips it.

Every message and pattern is configurable per project. Without a config, garita does nothing, so it is
safe to enable for every session.

## Install

Needs `bash` and `jq`.

The repository is its own marketplace. In the consuming project's `.claude/settings.json`:

```json
{
    "extraKnownMarketplaces": {
        "garita": { "source": { "source": "directory", "path": "/path/to/garita" } }
    },
    "enabledPlugins": { "garita@garita": true }
}
```

Keep a `permissions.deny` entry for `Bash(git push:*)` as well: a plugin cannot set permissions.

To cover every session, including code repositories without their own settings, enable it at user
scope as well:

```bash
claude plugin marketplace add /path/to/garita
claude plugin install garita@garita --scope user
```

To try it without installing: `claude --plugin-dir /path/to/garita`.

| Entry | What it is | Needs |
|---|---|---|
| `.claude-plugin/`, `hooks/` | Claude Code plugin: `guard-git` and `guard-content` before a tool call, `mirror` after a write | `bash`, `jq` |
| `opencode/garita.js` | opencode plugin that runs the same hooks | opencode, `bash`, `jq` |
| `.codex-plugin/`, `codex/` | Codex plugin that runs the same hooks through `adapters/hook.sh` | Codex, `bash`, `jq` |
| `gemini/` | Gemini CLI extension that runs the same hooks through `adapters/hook.sh` | Gemini CLI, `bash`, `jq` |
| `bin/link-context.sh` | Links the fichas of a context repo into the code repos | `bash`, `git` |

## Quick start

Install the plugin at user scope and give the project a `.claude/garita.json`:

```bash
claude plugin marketplace add /path/to/garita
claude plugin install garita@garita --scope user
```

```json
{ "$schema": "https://raw.githubusercontent.com/GHEgar/garita/develop/schema/garita.schema.json" }
```

That config turns on [`defaults.json`](defaults.json): `git push` and remote ref writes are blocked,
messages with agent attributions are rejected, every `git commit` asks for confirmation, `-F/--file`
is denied, and editing `CLAUDE.md` copies it to `AGENTS.md`.

## Configuration

garita looks for its config in this order and stops at the first one found:

1. `.claude/garita.json` in the project.
2. The context repo the project's `CLAUDE.md` links to: when `CLAUDE.md` (in the project or its git
   top level) is a symlink to `<context>/repos/<name>/CLAUDE.md`, garita uses
   `<context>/.claude/garita.json`, with `mirror` turned off.
3. Nothing: every hook exits without a decision.

The config is described by [`schema/garita.schema.json`](schema/garita.schema.json); point `$schema`
at it for editor validation, as in the Quick start. Its keys are stable from 1.0: removing or renaming
one is a major version.

The config is merged over [`defaults.json`](defaults.json). Objects merge recursively; lists replace
the defaults. An empty `{}` turns on the defaults.

```json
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
    "content": [
        {
            "files": ["docker-compose*.y*ml", "compose*.y*ml"],
            "pattern": "\\$\\{[A-Za-z_][A-Za-z0-9_]*:?-",
            "message": "No inline ${VAR:-default} in compose files."
        }
    ],
    "mirror": [{ "from": "CLAUDE.md", "to": "AGENTS.md" }]
}
```

Patterns are extended regular expressions (`grep -E`); attribution patterns are case-insensitive.
Globs without a `/` match the file name; globs with a `/` match the path relative to the project.

## Failure behavior

If a hook fails (missing `jq`, broken input), it warns on stderr and lets the tool call through, except
`guard-git` on a command that mentions `push`, which blocks it.

## opencode

[`opencode/garita.js`](opencode/garita.js) is an opencode plugin that runs the same hooks with the same
config resolution: it blocks what `guard-git` and `guard-content` deny and mirrors files after a write.
An opencode plugin cannot ask, so commit confirmation comes from opencode's own permissions.

```bash
ln -s /path/to/garita/opencode/garita.js ~/.config/opencode/plugins/garita.js
```

```json
{
    "permission": {
        "bash": { "git commit *": "ask" }
    }
}
```

## Codex

[`codex/hooks.json`](codex/hooks.json) runs the hooks through [`adapters/hook.sh`](adapters/hook.sh),
which translates the Codex payload and answer. `git push`, remote ref writes, attributions and
`-F/--file` are denied; content rules and mirrors also apply to `apply_patch`, file by file and on the
added lines only. Codex hooks cannot ask, so commit confirmation comes from Codex's own approvals.

As a plugin, [`.codex-plugin/plugin.json`](.codex-plugin/plugin.json) points Codex at those hooks. Without
the plugin, copy the entries of `codex/hooks.json` into `~/.codex/hooks.json` and replace
`${PLUGIN_ROOT}` with the path to garita. Either way, review and trust the hooks with `/hooks`.

## Gemini CLI

[`gemini/`](gemini/) is a Gemini CLI extension with the same three hooks on `run_shell_command`,
`write_file` and `replace`. Its commands reach `adapters/` through the parent directory, so link the
extension instead of installing a copy:

```bash
gemini extensions link /path/to/garita/gemini
```

Gemini CLI hooks cannot ask either: a commit is allowed and confirmation comes from Gemini CLI's own
approvals.

## Other harnesses

The hooks read the Claude Code payload on stdin (`tool_input.command`, `tool_input.file_path`,
`tool_input.content`, `tool_input.new_string`, `tool_input.edits[].new_string`), take the project from
`CLAUDE_PROJECT_DIR` and answer with `hookSpecificOutput.permissionDecision`. A harness with command
hooks can run them directly or through a translation like `adapters/hook.sh`.

## Linking fichas

```bash
bin/link-context.sh <context-dir> <projects-dir>
```

Idempotent. Existing real files are never overwritten.

## Migrating from standalone hooks

If a repo carries its own copies of these guards in `.claude/hooks/`:

1. Move every message into `.claude/garita.json` (`pushMessage`, `attributionMessage`…), project-only
   blocks into `git.extraDeny` and file rules into `content`.
2. Drop the `hooks` block from `.claude/settings.json`, keep the `permissions.deny` for push, and
   install the plugin (see Install).
3. Delete `.claude/hooks/` and restart the open sessions: they still point at the deleted scripts.
4. Replace a copied `bootstrap.sh` with a call to `bin/link-context.sh <context-dir> <projects-dir>`.

## Known limitations

- Quoted text only counts as a command when the command line contains something that can execute a
  string (`bash`, `eval`, `ssh`, `xargs`, `find`, `sed`, `python`, a `$VAR` as command…). Then any
  quoted `git push` is blocked, even inside a harmless argument. Without such a word, `grep "git push"`
  or a commit message that mentions it passes.
- A separator inside quotes (`echo "a;git push"`) is treated as a real one.
- Enabled only at project scope, the hooks do not reach sessions opened directly in a code repository.
  Enable it at user scope for that.

## Development

```bash
bats test/
bun test test/opencode.test.js
shellcheck hooks/*.sh bin/*.sh lib/*.sh adapters/*.sh
claude plugin validate .
```

## Contributing

Issues are welcome. Open one before sending a pull request.

## License

AGPL-3.0-only © GHEgar
