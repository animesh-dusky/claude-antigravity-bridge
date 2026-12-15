#!/usr/bin/env bash
# Installs per-project Antigravity consent for Claude Code (user level, ~/.claude).
#
# What it sets up:
#   ~/.claude/skills/antigravity-setup/SKILL.md   -> /antigravity-setup: asks you, then enables Antigravity for the project
#   ~/.claude/skills/antigravity/SKILL.md         -> how to call agy (now refuses unless the project opted in)
#   ~/.claude/agents/antigravity-runner.md        -> Haiku subagent that runs agy (same opt-in check)
#   ~/.claude/hooks/antigravity_session_check.py  -> SessionStart hook: asks on new projects, reminds on enabled ones
#   ~/.claude/settings.json                       -> registers the hook; moves "Bash(agy -p:*)" to per-project
#
# Usage:  bash install-antigravity-setup.sh            (per-project permission; recommended)
#         bash install-antigravity-setup.sh --keep-global  (leave "Bash(agy -p:*)" allowed everywhere)
set -euo pipefail

KEEP_GLOBAL=0
[[ "${1:-}" == "--keep-global" ]] && KEEP_GLOBAL=1

CLAUDE_DIR="$HOME/.claude"
mkdir -p "$CLAUDE_DIR/skills/antigravity-setup" "$CLAUDE_DIR/skills/antigravity" \
         "$CLAUDE_DIR/agents" "$CLAUDE_DIR/hooks"

# Back up anything we are about to replace.
STAMP="$(date +%Y%m%d-%H%M%S)"
for f in "$CLAUDE_DIR/settings.json" "$CLAUDE_DIR/skills/antigravity/SKILL.md" \
         "$CLAUDE_DIR/agents/antigravity-runner.md"; do
  [[ -f "$f" ]] && cp "$f" "$f.bak-$STAMP"
done

# ---------------------------------------------------------------- setup skill
cat > "$CLAUDE_DIR/skills/antigravity-setup/SKILL.md" <<'SKILL_SETUP'
---
name: antigravity-setup
description: Ask the user whether Claude Code may use Google Antigravity (their premium plan, via the agy CLI) in the current project and for which tasks, then record the answer. Use when setting up or onboarding a project, when the session-start note says Antigravity is not configured here, or when the user asks to enable, disable or change Antigravity for this project.
---
# Antigravity project setup

The project's decision lives in `.claude/antigravity.json` at the project root.

## 1. Check current state
- If `.claude/antigravity.json` exists and the user did not ask to change it, report its contents in one or two lines and stop.
- Run `command -v agy`. If it is missing, tell the user to install the Antigravity CLI and sign in once (`agy` in Terminal), then stop without writing anything.
- Do NOT run a test `agy -p` call here; every call spends the user's Antigravity quota.

## 2. Ask the user (use AskUserQuestion; never assume yes)
Question 1 (single choice): "Allow Claude Code to use Antigravity (your Google plan) in this project?"
- Yes
- No, never for this project
- Ask me later

If "Ask me later": write nothing and stop. If "No": write `{"enabled": false, "decided_at": "<ISO date>"}` and skip to step 4.

If "Yes", ask (multi-select): "Which tasks may go to Antigravity?"
- Image and asset generation (`images`)
- Browser checks of the running dev server (`browser-checks`)
- Second-opinion code reviews (`reviews`)
- Bulk routine jobs, whole tasks only (`bulk-routine`)

If `images` was chosen, propose an image folder: `public/generated` when `next.config.*` or a `public/` folder exists, otherwise `assets/generated`. Let the user accept or type another.

Optionally ask for project-specific notes (brand colours, style, things never to send to Antigravity such as client secrets or private data). Keep their exact words.

## 3. Record "Yes"
Write `.claude/antigravity.json`:
```json
{
  "enabled": true,
  "tasks": ["images", "browser-checks"],
  "image_dir": "public/generated",
  "notes": "<user's notes or empty>",
  "decided_at": "<ISO date>"
}
```
Then add the project-only permissions by running exactly:
```bash
python3 - <<'EOF'
import json, pathlib
p = pathlib.Path(".claude/settings.local.json")
data = json.loads(p.read_text()) if p.exists() and p.read_text().strip() else {}
allow = data.setdefault("permissions", {}).setdefault("allow", [])
for rule in ["Bash(agy -p:*)", "Bash(mkdir -p:*)"]:
    if rule not in allow:
        allow.append(rule)
p.write_text(json.dumps(data, indent=2) + "\n")
EOF
```

## 4. Keep it out of the client's repo
The decision and permissions are personal to this user, not the client. If the project is a git repo, append these lines to `.git/info/exclude` (local-only ignore; do not edit `.gitignore`) unless already present:
```
.claude/antigravity.json
.claude/settings.local.json
```

## 5. Confirm
Tell the user in two or three lines what was enabled, the image folder, and that they can change it anytime with `/antigravity-setup`. Mention that a new session picks up the new permission.
SKILL_SETUP

# ---------------------------------------------------------------- agy skill
cat > "$CLAUDE_DIR/skills/antigravity/SKILL.md" <<'SKILL_AGY'
---
name: antigravity
description: Delegate a self-contained task (image/asset generation, browser check of a running dev server, second-opinion review, bulk routine job) to Google's Antigravity CLI in headless mode, only in projects that opted in via /antigravity-setup.
---
## Gate (always first)
Read `.claude/antigravity.json` in the project root.
- Missing, or `"enabled": false` -> do not run agy. Say: "Antigravity isn't enabled for this project. Run /antigravity-setup to allow it." Stop.
- The task's type (`images`, `browser-checks`, `reviews`, `bulk-routine`) is not in `"tasks"` -> do not run agy; say which type is not allowed and stop.
- Follow any `"notes"` (style, things never to send).

## Run
Only delegate WHOLE tasks with clear acceptance criteria. Never use agy for single quick completions.
For images, save under `"image_dir"` with descriptive kebab-case names; create the folder with `mkdir -p` first.

  agy -p "<full task, including exact output folder and filenames>" --output-format json --print-timeout 9m

Then:
- Require .status == "SUCCESS". Use .response for the result.
- If stderr mentions a permission or approval being denied, treat the run as failed and report it.
- For follow-ups, add --conversation <conversation_id>.
- Return a short summary plus any file paths. Never paste raw logs or image data.
SKILL_AGY

# ---------------------------------------------------------------- subagent
cat > "$CLAUDE_DIR/agents/antigravity-runner.md" <<'AGENT'
---
name: antigravity-runner
description: Runs the antigravity skill for image/asset generation, browser checks, second-opinion reviews or bulk routine jobs using the user's Antigravity premium plan, in projects that enabled it via /antigravity-setup.
tools: Bash, Read, Glob
model: haiku
skills: antigravity
---
First apply the skill's Gate using `.claude/antigravity.json`. If the gate fails, return its message and do nothing else.
Otherwise execute the antigravity skill for the task given. Afterwards, confirm any files it says it created actually exist (use Glob). Return a concise summary and the file paths.
AGENT

# ---------------------------------------------------------------- SessionStart hook
cat > "$CLAUDE_DIR/hooks/antigravity_session_check.py" <<'HOOK'
#!/usr/bin/env python3
"""SessionStart hook: per-project Antigravity consent.
- New project, no decision yet  -> tell Claude to offer /antigravity-setup (startup only).
- Enabled project               -> remind Claude which tasks may use antigravity-runner.
- Disabled project / not a project -> stay silent.
"""
import json, pathlib, sys

try:
    event = json.load(sys.stdin)
except Exception:
    event = {}

cwd = pathlib.Path(event.get("cwd") or ".").resolve()
source = event.get("source", "startup")

if cwd == pathlib.Path.home():
    sys.exit(0)

markers = [".git", "package.json", "pyproject.toml", "requirements.txt",
           "setup.py", "Pipfile", "go.mod", "Cargo.toml"]
is_project = any((cwd / m).exists() for m in markers) or any(cwd.glob("next.config.*"))
cfg_path = cwd / ".claude" / "antigravity.json"

context = None
if cfg_path.exists():
    try:
        cfg = json.loads(cfg_path.read_text())
    except Exception:
        cfg = {}
    if cfg.get("enabled"):
        tasks = ", ".join(cfg.get("tasks", [])) or "none"
        context = (
            "Antigravity is ENABLED for this project for these task types: "
            f"{tasks}. Image folder: {cfg.get('image_dir', 'n/a')}. "
            "For those tasks, delegate whole jobs to the antigravity-runner subagent "
            "instead of doing them yourself; keep planning and decisions here. "
            "Do not use Antigravity for any other task type."
        )
elif is_project and source == "startup":
    context = (
        "Antigravity has not been configured for this project yet. Before starting "
        "the user's first task, ask them once whether they want to set it up, and if "
        "they agree, follow the antigravity-setup skill. If they decline for now, "
        "do not ask again this session."
    )

if context:
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "SessionStart",
        "additionalContext": context,
    }}))
sys.exit(0)
HOOK
chmod +x "$CLAUDE_DIR/hooks/antigravity_session_check.py"

# ---------------------------------------------------------------- settings.json merge
KEEP_GLOBAL="$KEEP_GLOBAL" python3 - <<'MERGE'
import json, os, pathlib
p = pathlib.Path.home() / ".claude" / "settings.json"
data = json.loads(p.read_text()) if p.exists() and p.read_text().strip() else {}

hook_cmd = "python3 ~/.claude/hooks/antigravity_session_check.py"
session = data.setdefault("hooks", {}).setdefault("SessionStart", [])
already = any(h.get("command") == hook_cmd
              for group in session for h in group.get("hooks", []))
if not already:
    session.append({"hooks": [{"type": "command", "command": hook_cmd}]})

allow = data.setdefault("permissions", {}).setdefault("allow", [])
if os.environ.get("KEEP_GLOBAL") != "1" and "Bash(agy -p:*)" in allow:
    allow.remove("Bash(agy -p:*)")
    print('Moved "Bash(agy -p:*)" from global to per-project (added by /antigravity-setup).')

p.write_text(json.dumps(data, indent=2) + "\n")
print("SessionStart hook registered:", not already or "already present")
print("Global allow list now:", allow)
MERGE

echo
echo "Installed. Restart Claude Code, then open it in a project folder."
echo "It will offer to set up Antigravity; or run /antigravity-setup anytime."
echo "Backups of replaced files end in .bak-$STAMP"
