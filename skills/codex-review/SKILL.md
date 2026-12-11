---
name: codex-review
description: >-
  Review the current branch's commits, the uncommitted working tree, or any git commit range with an external OpenAI Codex agent (gpt-6-astra at high reasoning effort by default) against the workspace's CLAUDE.md standards, then apply fixes if needed. Usage: /codex-review [model] [--range <rev-range> | --uncommitted].
---

# Codex Review

Run an external OpenAI Codex agent against the work in progress (the branch's commits,
or the uncommitted working tree, or any commit range): review it for compliance with
the project's documented standards, then execute remediation if needed. Works in any
workspace that has a `CLAUDE.md`.

## Usage

`/codex-review [model] [--range <rev-range> | --uncommitted]`

`[model]` is optional. With no argument, defaults to `gpt-6-astra` at high reasoning
effort. Accepts semantic names — spacing and case are normalized before resolution:

| You type | Resolves to |
|---|---|
| *(omitted)* | `gpt-6-astra` @ high effort |
| `astra` or `gpt-6` | `gpt-6-astra` @ high |
| `astra high` / `gpt-6 high` | `gpt-6-astra` @ high |
| `astra low` / `medium` / `high` / `xhigh` / `max` / `ultra` | `gpt-6-astra` @ that tier |
| `gpt-5.6` or `sol` | `gpt-5.6-sol` @ medium |
| `sol low` / `medium` / `high` / `xhigh` / `max` / `ultra` | `gpt-5.6-sol` @ that tier |
| `terra` | `gpt-5.6-terra` @ medium |
| `terra low` / `medium` / `high` / `xhigh` / `max` / `ultra` | `gpt-5.6-terra` @ that tier |
| `luna` | `gpt-5.6-luna` @ medium |
| `luna low` / `medium` / `high` / `xhigh` / `max` | `gpt-5.6-luna` @ that tier |
| `gpt-5.5` | `gpt-5.5` @ medium (legacy) |
| `gpt-5.5 low` / `medium` / `high` / `xhigh` | `gpt-5.5` @ that tier |

Any full model ID or `MODEL:EFFORT` spec is also accepted verbatim (the resolver prints
a `WARNING` to stderr when it passes a value through unrecognized, so typos surface).

Reasoning effort is passed to the Codex CLI as `-c model_reasoning_effort=<tier>`. The
tiers a model accepts come from the catalog the CLI reports (`codex debug models`):
`gpt-6-astra`, `gpt-5.6-sol` and `gpt-5.6-terra` take `low`/`medium`/`high`/`xhigh`/`max`/
`ultra` (ultra adds automatic task delegation); `gpt-5.6-luna` stops at `max`; `gpt-5.5`
stops at `xhigh`. The default model (Astra) resolves to `high` when no tier is given;
other bare family names resolve to `medium` even where the CLI's own default differs, so
every alias in the table behaves predictably regardless of catalog defaults.

The resolved tier governs the review phase. The execute phase runs at least at `high`:
a `low` or `medium` spec is raised to `high` when fixes are applied, while `xhigh`,
`max` and `ultra` are kept as requested. Reviewing is cheap to get slightly wrong and
easy to re-run; applying edits is not.

What gets reviewed (the **target**) is chosen by `resolve-target.sh`:

- `--range <rev-range>` reviews exactly that git revision range, for example
  `--range HEAD~1..HEAD` for the last commit.
- `--uncommitted` reviews the working tree: staged, unstaged and untracked changes.
- With neither, the default is the first of these that has something in it:
  1. `main..HEAD` (`master..HEAD` when there is no `main`): the commits on the current
     branch that the base branch does not have.
  2. The uncommitted working tree, when the branch has nothing ahead of the base, as
     when working directly on `main`.
  3. `HEAD~1..HEAD`, the last commit, when the tree is clean too.

The two options cannot be combined. When the default picks `main..HEAD` and the tree is
also dirty, the uncommitted changes are **not** part of the review; the script says so,
and `--uncommitted` reviews them.

A review of uncommitted work changes the execute phase: Codex applies its fixes as
uncommitted edits and does not commit, because a commit would take the user's
unfinished work in with it.

## How it works

These scripts live under this skill's `scripts/` directory. Reference them by this
skill's base directory (shown in the invocation header as
`Base directory for this skill: <SKILL_DIR>`), not by a project-relative path. Let
`SKILL_DIR` be that base directory.

- **`resolve-model.sh [semantic-name]`** — normalizes the model argument to a canonical
  model spec (`MODEL_ID` or `MODEL_ID:EFFORT`). Called once; the resolved spec is
  passed to both harnesses.
- **`resolve-target.sh [workspace] [rev-range] [uncommitted: 0|1]`** — prints the target:
  a git range, or the literal `UNCOMMITTED` for the working tree. It honours an explicit
  option, otherwise applies the default order above, and prints a `NOTE:` on stderr
  saying what it chose. It validates an explicit range with `validate-range.sh`, so a
  typo fails fast in-session. Exits 1 on a bad range, on `--uncommitted` with a clean
  tree, or when both options are given.
- **`validate-range.sh [workspace] [rev-range]`** — checks that a range is a valid git
  range. Called by `resolve-target.sh`.
- **`codex-plan.sh [workspace] [model-spec] [target]`** — runs `codex exec -s read-only`
  with a prompt that instructs the agent to read `CLAUDE.md`, inspect the target itself
  (`git diff <range>`, or `git status` and `git diff HEAD` plus the untracked files for
  `UNCOMMITTED`), and emit `PLAN_NEEDED: yes` or `PLAN_NEEDED: no` as the first line. The
  verdict + plan are captured to a temp file via `--output-last-message`. Output starts
  with `REVIEW_FILE: <path>` and `REVIEW_TARGET: <target>` (emitted by the script),
  followed by the captured review.
- **`codex-execute.sh <review-file> [workspace] [model-spec] [target]`** — runs
  `codex exec -s workspace-write` with the review output embedded in the prompt, so the
  agent has full context to apply fixes. It commits them, except when the target is
  `UNCOMMITTED`, where it leaves them as uncommitted edits. Floors the reasoning effort
  at `high` (see above).

Unlike Cursor Composer, Codex exec is one-shot (no `--resume` sessions). The two
phases communicate through the temp file written by the plan harness. Each invocation
gets its own `mktemp` review file, so multiple tasks can run concurrently without
collision. The target is driven through the prompt (the agent runs `git diff` itself).
composer-review works the same way for ranges, but has no `--uncommitted` mode and
still defaults to the last commit.

## Instructions

When this skill is invoked:

**1. Ensure scripts are executable** (idempotent)
```bash
chmod +x "$SKILL_DIR"/scripts/resolve-model.sh "$SKILL_DIR"/scripts/resolve-target.sh "$SKILL_DIR"/scripts/codex-plan.sh "$SKILL_DIR"/scripts/codex-execute.sh "$SKILL_DIR"/scripts/validate-range.sh
```

**2. Split off `--range` and `--uncommitted`, then resolve the model**
```bash
ARGS="$ARGUMENTS"; RANGE=""; UNCOMMITTED=0
if [[ "$ARGS" == *"--uncommitted"* ]]; then
  UNCOMMITTED=1
  ARGS="${ARGS//--uncommitted/}"
fi
if [[ "$ARGS" == *"--range"* ]]; then
  RANGE=$(echo "$ARGS" | sed -E 's/.*--range[= ]+([^ ]+).*/\1/')
  ARGS=$(echo "$ARGS" | sed -E 's/--range[= ]+[^ ]+//')
fi
MODEL=$("$SKILL_DIR"/scripts/resolve-model.sh "$ARGS")
```
If `resolve-model.sh` exits 1, stop and show its error message to the user — do not
proceed.

**3. Resolve the target** (fail fast before the slow agent run)
```bash
TARGET=$("$SKILL_DIR"/scripts/resolve-target.sh "$PWD" "$RANGE" "$UNCOMMITTED")
```
If `resolve-target.sh` exits 1, stop and show its error message to the user — do not
launch the background plan task. Otherwise tell the user what is being reviewed
(`$TARGET`, and any `NOTE:` the script printed) before the slow run starts, so a
surprising default is caught now and not 20 minutes later.

**4. Run the plan harness as a background task**

Pick a deterministic output path and launch `codex-plan.sh` into it via the Bash tool
with `run_in_background: true`:
```bash
OUTPUT_FILE=$(mktemp /tmp/codex-plan.out.XXXXXX)
"$SKILL_DIR"/scripts/codex-plan.sh "$PWD" "$MODEL" "$TARGET" > "$OUTPUT_FILE" 2>&1
```
Inference typically takes 5–20 minutes; running in background lets you continue
responding to the user. Tell the user the task is running and you will report back when
it finishes. The background task re-invokes you automatically when it exits — do not
poll. (If you ever need to block on a condition, the `Monitor` tool is the right
primitive; there is no `Await` tool.)

When you are re-invoked on completion, read the output:
```bash
cat "$OUTPUT_FILE"
```

If the task exited non-zero, stop and show the output to the user — do not proceed.

**5. Parse the review file path and verdict**

Parse the verdict from the review file, not from `$OUTPUT_FILE` — `codex exec` echoes
the prompt into its transcript, and the prompt itself contains `PLAN_NEEDED:` lines.
The review file holds only the agent's final message.
```bash
REVIEW_FILE=$(grep "^REVIEW_FILE:" "$OUTPUT_FILE" | head -1 | awk '{print $2}')
VERDICT=$(grep "^PLAN_NEEDED:" "$REVIEW_FILE" | head -1 | awk '{print $2}')
```

If either value is empty, or `VERDICT` is neither `yes` nor `no`, stop and show the
output to the user — do not run the execute harness.

**6. Branch on verdict**

If `VERDICT` is `yes`:
```bash
"$SKILL_DIR"/scripts/codex-execute.sh "$REVIEW_FILE" "$PWD" "$MODEL" "$TARGET"
```
Pass `$TARGET` every time: it is what stops the execute phase committing when the
review covered uncommitted work. If the user asked for a review only, report the
verdict and the plan and do not run the execute harness.

If `VERDICT` is `no`, report that the reviewed target is clean and surface the joke
from the agent's output. Do not run the execute harness.

## Notes

- The model, `--range` and `--uncommitted` are the only knobs. There is no env-var
  override — use the arguments. With no target option the default is the branch's
  commits, then the uncommitted tree, then the last commit (see Usage).
- The target is resolved with git up front (`resolve-target.sh`), so a typo'd range
  fails fast in-session instead of after a 5–20 minute agent run.
- In an uncommitted review the agent reads untracked files as well, so anything
  untracked and not git-ignored is sent to the model. Check `git status` for files
  that should not leave the machine (credentials, captured data) before running it.
- The skill reviews against the **workspace's** `CLAUDE.md`, so it stays calibrated by
  whatever standards that project documents. Keep `CLAUDE.md` current.
- A workspace may split its standards into a small `CLAUDE.md` and path-scoped rule
  files (`.claude/rules/*.md`, each with a `paths:` list). The reviewer is told which
  of them bind the range: `scripts/instruction-files.sh` asks the workspace's own
  `scripts/check-instruction-budget.py --files-for` when it has one, and otherwise the
  prompt tells the reviewer to match each rule's globs against the changed files.
- The default model (bare `astra`/`gpt-6` or no argument) reviews at `high` effort,
  matching `/composer-review`'s Cursor `high` default. Bare names for the non-default
  families (`sol`, `terra`, `luna`, `gpt-5.5`) still review at `medium`; execution is
  floored at `high` in every case.
- The plan harness uses `codex exec -s read-only` (file writes are sandboxed out while
  reads and `git diff`/`git log` are allowed); the execute harness uses
  `-s workspace-write` for full file access.
- The review temp file is written to `/tmp` and left in place after the run. Clean up
  with `rm /tmp/codex-review-*.md` if needed.
- Requires the `codex` CLI on `PATH` and valid OpenAI auth (`codex login`).
- Model availability is gated by the catalog the installed CLI fetches, not by this
  skill: run `codex debug models` to see exactly what your install offers. The alias
  table mirrors that catalog as of Codex CLI 0.154.0 (2026-09-24), which lists
  `gpt-6-astra` and the `ultra` tier (a 0.148.0-era catalog had neither) and no longer
  lists gpt-5.4, gpt-5.4-mini, gpt-5.3-codex-spark or the o-series. If a model is rejected, check `codex --version` and
  upgrade before assuming the alias table is wrong. Conversely, models newer than the
  alias table still work today: any full model ID or `MODEL:EFFORT` spec passes through
  verbatim (with a stderr warning), so a new release is usable before this skill learns
  its alias.
