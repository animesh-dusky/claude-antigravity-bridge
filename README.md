# claude-antigravity-bridge

Ask before Claude Code uses Antigravity, project by project.

The full write-up, with test numbers and the terms to check, is on the blog: [Claude Code can't make images. I connected it to Antigravity.](https://animeshmishra.dev/blog/claude-code-antigravity-image-generation)

An installer that lets [Claude Code](https://claude.com/claude-code) hand whole jobs to Google's Antigravity CLI (`agy`), only in projects where you have said yes.

Full write-up, with the skill, the subagent, test results and the terms to check first: [Claude Code + Antigravity image generation](https://animeshmishra.dev/blog/claude-code-antigravity-image-generation).

## What happens

1. You open Claude Code in a project with no decision recorded. A session-start hook tells Claude to ask whether you want to set up Antigravity.
2. `/antigravity-setup` asks whether to allow it here, which task types (images, browser checks, reviews, bulk routine jobs), where images go, and any notes.
3. Your answer is saved in `.claude/antigravity.json`. A yes also adds the `agy` permission rule to that project's `.claude/settings.local.json`.
4. In a git repo, both files are added to `.git/info/exclude`, so they aren't committed.

A project is a folder containing `.git`, `package.json`, `pyproject.toml`, `requirements.txt`, `setup.py`, `Pipfile`, `go.mod`, `Cargo.toml` or `next.config.*`. In other folders the hook stays quiet; run `/antigravity-setup` yourself.

## Requirements

- macOS or Linux with `bash` and `python3` (I have only used it on macOS)
- Claude Code
- The Antigravity CLI, installed and signed in (`agy`)

## Install

Read the script first, since it edits your Claude Code settings. Then run:

```bash
git clone https://github.com/animesh-dusky/claude-antigravity-bridge.git
cd claude-antigravity-bridge
bash install-antigravity-setup.sh
```

Restart Claude Code and open a project.

## What it changes in `~/.claude`

| Path | Change |
| --- | --- |
| `skills/antigravity-setup/SKILL.md` | Created, or overwritten without a backup |
| `skills/antigravity/SKILL.md` | Created, or replaced after a backup |
| `agents/antigravity-runner.md` | Created, or replaced after a backup |
| `hooks/antigravity_session_check.py` | Created, or overwritten without a backup |
| `settings.json` | Backed up; adds the hook and **removes** a global `Bash(agy -p:*)` allow rule |

Backups end in `.bak-<date>-<time>`. To keep a global `agy` rule, run with `--keep-global`; every project can then run `agy` without asking.

## What it is not

The task-type check is an instruction to a model, not a security boundary. What Claude Code enforces is the permission rule: in default mode, without it, an `agy` command stops for your approval. Broader permission modes or your own allow rules change that.

The setup step also allows `Bash(mkdir -p:*)` in an enabled project.

## Terms of use

Google's [Antigravity FAQ](https://antigravity.google/docs/faq/) permits running the unmodified CLI as a tool from another harness, and forbids reusing sign-in tokens in other software, proxying the harness as a model, and pooling accounts (checked 15 December 2026). Read it yourself; terms change.

This project is not affiliated with Google or Anthropic.

## Uninstall

1. Delete the four files and folders under `skills/`, `agents/` and `hooks/` listed above.
2. In `~/.claude/settings.json`, remove the `SessionStart` entry that runs `antigravity_session_check.py`.
3. In each enabled project, delete `.claude/antigravity.json` and remove the `agy` and `mkdir` rules from `.claude/settings.local.json`.

## Testing

Run in a temporary home folder: installing, installing twice, and the hook's output for new, enabled, declined and non-project folders. The question flow inside a live Claude Code session has not been verified yet.

## License

[MIT](LICENSE)
