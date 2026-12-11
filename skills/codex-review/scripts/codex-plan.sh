#!/usr/bin/env bash
# Harness: run an external OpenAI Codex agent to review a commit range (default: the
# last commit) against the workspace's own documented standards (CLAUDE.md and any file
# it designates as binding).
# Codex exec is one-shot (no resumable sessions), so the verdict + plan are captured to a
# temp file via --output-last-message; the execute phase picks that file up.
# The range is driven entirely through the prompt (the agent runs `git diff RANGE`
# itself), matching composer-review so both skills behave identically.
# Output always contains:
#   REVIEW_FILE: <path>     (first line, emitted by this script)
#   PLAN_NEEDED: yes|no     (from the agent, first line of the captured review)
#   REVIEW_TARGET: <target> (second line, emitted by this script)
# Usage: codex-plan.sh [workspace-path] [model-spec] [rev-range | UNCOMMITTED]
# The literal UNCOMMITTED reviews the working tree (staged, unstaged and untracked
# changes) instead of a commit range; resolve-target.sh picks the target.
# model-spec is MODEL_ID or MODEL_ID:EFFORT (e.g. gpt-6-astra:high)

set -euo pipefail

WORKSPACE="${1:-$(pwd)}"
MODEL_SPEC="${2:-gpt-6-astra:high}"
RANGE="${3:-HEAD~1..HEAD}"

# Root-commit safety: the default range references HEAD~1, which does not exist when
# HEAD is the repo's first commit. In that case, diff against the empty tree so the
# initial commit can still be reviewed.
if [[ "$RANGE" == "HEAD~1..HEAD" ]] && ! git -C "$WORKSPACE" rev-parse -q --verify HEAD~1 >/dev/null 2>&1; then
  RANGE="$(git -C "$WORKSPACE" hash-object -t tree /dev/null)..HEAD"
fi

# Parse model spec: split on : into model ID and optional reasoning effort
if [[ "$MODEL_SPEC" == *:* ]]; then
  MODEL_ID="${MODEL_SPEC%%:*}"
  REASONING_EFFORT="${MODEL_SPEC##*:}"
  EFFORT_ARGS=(-c "model_reasoning_effort=$REASONING_EFFORT")
else
  MODEL_ID="$MODEL_SPEC"
  EFFORT_ARGS=()
fi

# BSD mktemp (macOS) only substitutes Xs at the END of a template, so a
# trailing ".md" makes it treat the whole path as a literal name — which then
# fails with "File exists" on every run after the first. Create the file with
# the Xs last, then add the suffix. GNU mktemp is happy with this too, and the
# `/tmp/codex-review-*.md` cleanup glob still matches.
REVIEW_FILE=$(mktemp /tmp/codex-review-XXXXXX)
mv "$REVIEW_FILE" "$REVIEW_FILE.md"
REVIEW_FILE="$REVIEW_FILE.md"
echo "REVIEW_FILE: $REVIEW_FILE"
echo "REVIEW_TARGET: $RANGE"

# Note: read -r -d '' (not $(cat <<EOF)) because macOS bash 3.2 mis-parses a
# heredoc nested inside command substitution. read returns non-zero at EOF, so
# `|| true` keeps it happy under `set -e`.
read -r -d '' PROMPT <<'EOF' || true
You are reviewing SCOPE_PLACEHOLDER in this workspace for
compliance with the project's own documented standards.

Step 1: Read ./CLAUDE.md in full. If it names another file as binding or canonical
(for example GUIDE.md), read that file too. These documents define the rules; treat
every rule, constraint, naming convention, and required pattern they describe as a
checklist item. If no CLAUDE.md exists, fall back to a general code-quality review.

RULES_PLACEHOLDER

STEP2_PLACEHOLDER

Step 3: Cross-check each changed file against every applicable rule from Step 1. Be
specific: cite the rule and the file location for each finding.

If any issues need fixing, output EXACTLY this line first (no other text before it on
that line):
PLAN_NEEDED: yes
Then describe each issue and the concrete fix, numbered.

If no issues are found, output EXACTLY this line first (no other text before it on that
line):
PLAN_NEEDED: no
Then tell a programming joke.
EOF

# The heredoc is single-quoted (no expansion, for macOS bash 3.2); inject the scope and
# the range here. Keep "&" out of these texts: bash 5.2 treats it as the matched
# pattern in a ${var//pattern/replacement} replacement.
if [[ "$RANGE" == "UNCOMMITTED" ]]; then
  SCOPE_TEXT='the uncommitted changes (staged, unstaged, and untracked files)'
  STEP2_TEXT='Step 2: Nothing under review is committed yet. Run
`git status --porcelain --untracked-files=all` to list every modified, added, deleted
and untracked file, and `git diff HEAD` to see the changes to tracked files. Untracked
files are new: all of their content is under review. Then read every changed and
untracked file in full. Skip binary files. Wherever a later step says "the range", it
means these uncommitted changes.'
else
  SCOPE_TEXT='the changes in the range RANGE_PLACEHOLDER'
  STEP2_TEXT='Step 2: Run `git diff --stat RANGE_PLACEHOLDER` and `git diff --name-only RANGE_PLACEHOLDER`
to see what changed in the range under review, then read every changed file in full.'
fi
PROMPT="${PROMPT//SCOPE_PLACEHOLDER/$SCOPE_TEXT}"
PROMPT="${PROMPT//STEP2_PLACEHOLDER/$STEP2_TEXT}"
PROMPT="${PROMPT//RANGE_PLACEHOLDER/$RANGE}"

# Path-scoped rule files (.claude/rules/*.md). When the workspace can list the
# ones that bind this range, name exactly those; otherwise describe the
# convention and let the reviewer match the globs.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RULE_FILES="$("$SCRIPT_DIR/instruction-files.sh" "$WORKSPACE" "$RANGE" 2>/dev/null | grep -v '^CLAUDE\.md$' || true)"
if [[ -n "$RULE_FILES" ]]; then
  RULES_TEXT="This workspace also keeps path-scoped rule files. For this range the binding ones
are exactly the files listed here. Read each in full and treat it as you treat
CLAUDE.md. Do not read other files under .claude/rules/ because CLAUDE.md lists them:
they bind other paths.
$RULE_FILES"
else
  RULES_TEXT="If the workspace has a .claude/rules/ directory, each file in it starts with a
\`paths:\` list of globs. After Step 2, read every rule file whose globs match a file
changed in the range, and treat it as you treat CLAUDE.md."
fi
PROMPT="${PROMPT//RULES_PLACEHOLDER/$RULES_TEXT}"

# Plan phase is review-only: -s read-only sandboxes out any file writes while still
# allowing reads and `git diff`/`git log`. The verdict + plan land in REVIEW_FILE via
# --output-last-message; we also echo it so the captured background output carries it.
codex exec \
  -C "$WORKSPACE" \
  -s read-only \
  -m "$MODEL_ID" \
  "${EFFORT_ARGS[@]}" \
  --ephemeral \
  -o "$REVIEW_FILE" \
  "$PROMPT"

cat "$REVIEW_FILE"
