#!/usr/bin/env bash
# instruction-files.sh <workspace> <range>
#
# The instruction files that bind the files changed in <range>, one per line,
# when the workspace can say so itself; nothing otherwise.
#
# A workspace may split its standards into a small CLAUDE.md plus path-scoped
# rule files (.claude/rules/*.md, each with a `paths:` list). Claude Code loads
# those by path; an external reviewer told only "read ./CLAUDE.md" never sees
# them. A workspace that ships scripts/check-instruction-budget.py answers
# "which files apply to these paths" with its --files-for mode, and that list
# is printed here. Any failure prints nothing, and the caller falls back to
# describing the convention to the reviewer in words.
set -uo pipefail

WORKSPACE="${1:?usage: instruction-files.sh <workspace> <range>}"
RANGE="${2:?usage: instruction-files.sh <workspace> <range>}"
CHECKER="$WORKSPACE/scripts/check-instruction-budget.py"

[[ -f "$CHECKER" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

if [[ "$RANGE" == "UNCOMMITTED" ]]; then
  # Working-tree review: tracked files that differ from HEAD, plus untracked files.
  CHANGED="$( { git -C "$WORKSPACE" diff --name-only HEAD; git -C "$WORKSPACE" ls-files --others --exclude-standard; } 2>/dev/null)" || exit 0
else
  CHANGED="$(git -C "$WORKSPACE" diff --name-only "$RANGE" 2>/dev/null)" || exit 0
fi
[[ -n "$CHANGED" ]] || exit 0

# A broken rule file makes --files-for exit 1 and still print the rest; keep
# what it printed. Only lines that name a file in the workspace are passed on.
LIST="$(printf '%s\n' "$CHANGED" | python3 "$CHECKER" --repo "$WORKSPACE" --files-for - 2>/dev/null)"
while IFS= read -r line; do
  [[ -n "$line" && -f "$WORKSPACE/$line" ]] && printf '%s\n' "$line"
done <<< "$LIST"
exit 0
