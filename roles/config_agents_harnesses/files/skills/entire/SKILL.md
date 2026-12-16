---
name: entire
description: "Use when enabling or using Entire checkpoints in a Git repository, saving AI agent prompts and transcripts with commits, inspecting commit context, or working with Entire Trails. Trigger keywords: entire, entire enable, entire checkpoint, Entire-Checkpoint, trail, agent session, session resume, entire why, entire blame, save prompts with code."
---

# Entire

Entire attaches AI-agent sessions (prompts, transcripts, tool calls, changed files) to Git commits as **checkpoints**. Git stores what changed; Entire stores how and why. Local capture needs no account; hosted Trails need login and a remote.

## Bare minimum (local, no account)

In the repo root:

```bash
entire enable --yes --agent opencode
```

New empty directory (bootstraps git + initial commit):

```bash
entire enable --yes --agent opencode --init-repo --initial-commit-message "chore: initialize repository"
```

- In an existing repo, commit the generated setup files (`.entire/settings.json`, agent hook e.g. `.opencode/plugin/entire.ts`, `.githooks/*`).
- Restart the agent session after enabling; running processes do not load new hooks.
- Commit normally (`git add ... && git commit ...`); Git hooks link the active session via the `Entire-Checkpoint` trailer.
- Verify: `entire status --detailed`, `entire checkpoint list`, `entire checkpoint explain --commit HEAD`.
- Do not enable `--global` unless asked; it turns Entire on for every repo.

## What lives where

- Commit: `.entire/settings.json`, `.entire/.gitignore`, agent hook file, `.githooks/*` (with global `core.hooksPath=.githooks`).
- Never commit: `.entire/settings.local.json`.
- Checkpoints live in Git refs by default (`git-refs`), not in the working tree.
- Existing Git hooks are preserved as `<hook>.pre-entire`.

## Inspect locally

All read-only except noted:

```bash
entire checkpoint list                                  # checkpoints on current branch
entire checkpoint explain <sha|checkpoint-id>           # prompts, files, tokens, intent
entire checkpoint explain --commit HEAD --short         # compact summary
entire checkpoint explain --commit HEAD --full          # full parsed transcript
entire checkpoint explain --commit HEAD --transcript    # raw JSONL
entire why path/to/file:42                              # commit, prompt, session behind a line
entire blame path/to/file                               # git blame + checkpoint metadata
entire checkpoint tokens <id>                           # token usage
entire session list
entire session resume <branch>                          # prints e.g. `opencode -s SESSION_ID`
entire import                                           # import existing local transcripts as read-only checkpoints (not OpenCode)
entire checkpoint delete <id> --dry-run                 # always dry-run first
```

- `explain --generate` writes a summary and calls the configured model provider.
- `entire agent-help` is the source of truth for flags of the installed CLI.

## Workflow model

- Checkpoints are workflow-agnostic: solo trunk-based work committing directly to `main` is fine.
- Trails are Entire's hosted PR-like workflow and expect a feature branch when attaching changes.
- Mirrored GitHub repos keep GitHub PRs for CI/merge; Entire reviews are separate.
- Solo local use can skip login and Trails entirely.
- Transcripts may contain secrets; redaction is best effort. Avoid pushing session checkpoints from public or unknown remotes.

## Optional features

- **Multiple agents**: `entire agent add <agent>`, `entire agent remove <agent>` (e.g. `opencode`, `claude-code`, `codex`, `cursor`, `pi`).
- **Keep checkpoints local**: `entire configure --local --skip-push-sessions`.
- **Manual uploads**: `entire configure --checkpoint-push-policy manual`.
- **Separate checkpoint repo**: `entire configure --local --checkpoint-remote github:<owner>/<repo>`.
- **Disable without removing hooks**: `entire disable`.
- **Hosted Trails** (needs `entire login` and repo hosted or mirrored on Entire): `entire trail create --title "..."`; `--no-branch` creates intent only.
- **Cloud-only**: hosted Trails, review agents/gates, cross-repo semantic search, MCP server, hosted repos/mirrors, session streaming/upload.
- **Optional plugins**: entire-graph, Brain.

## Troubleshooting

- Commit has no checkpoint: restart the agent session, then check `entire status --detailed` and `entire doctor`.
- Hook not firing: confirm `git config --get core.hooksPath` points at `.githooks` and the hook files exist.
- Session exists but commit is unlinked: inspect with `entire checkpoint explain --commit HEAD`; attach/resume via `entire session --help`.
