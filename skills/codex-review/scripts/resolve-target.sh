#!/usr/bin/env bash
# Decide what a review covers. Prints the target on stdout: either a git revision
# range, or the literal UNCOMMITTED for the working tree (staged, unstaged and
# untracked changes). Notes about the choice go to stderr.
# Usage: resolve-target.sh [workspace-path] [rev-range] [uncommitted: 0|1]
#
# An explicit --range or --uncommitted is honoured as given. With neither, the
# default is the first of these that has something in it:
#   1. <base>..HEAD   commits on the current branch that the base branch (main,
#                     else master) does not have
#   2. UNCOMMITTED    the working tree, when the branch has nothing ahead of base
#                     (for example when working directly on main)
#   3. HEAD~1..HEAD   the last commit, when the tree is clean too
# Exits 1 with an error on a bad range, a clean tree with --uncommitted, or both
# options given together.

set -euo pipefail

WORKSPACE="${1:-$(pwd)}"
RANGE="${2:-}"
UNCOMMITTED="${3:-0}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! git -C "$WORKSPACE" rev-parse -q --verify HEAD >/dev/null 2>&1; then
  echo "ERROR: no commits in '$WORKSPACE' to review." >&2
  exit 1
fi

dirty() {
  [[ -n "$(git -C "$WORKSPACE" status --porcelain 2>/dev/null)" ]]
}

if [[ -n "$RANGE" && "$UNCOMMITTED" == "1" ]]; then
  echo "ERROR: give --range or --uncommitted, not both." >&2
  exit 1
fi

if [[ "$UNCOMMITTED" == "1" ]]; then
  if ! dirty; then
    echo "ERROR: --uncommitted given, but the working tree in '$WORKSPACE' is clean." >&2
    exit 1
  fi
  echo "UNCOMMITTED"
  exit 0
fi

if [[ -n "$RANGE" ]]; then
  "$SCRIPT_DIR/validate-range.sh" "$WORKSPACE" "$RANGE"
  echo "$RANGE"
  exit 0
fi

BASE=""
for candidate in main master; do
  if git -C "$WORKSPACE" rev-parse -q --verify "refs/heads/$candidate" >/dev/null 2>&1; then
    BASE="$candidate"
    break
  fi
done

if [[ -n "$BASE" ]]; then
  AHEAD="$(git -C "$WORKSPACE" rev-list --count "$BASE..HEAD" 2>/dev/null || echo 0)"
  if [[ "$AHEAD" -gt 0 ]]; then
    if dirty; then
      echo "NOTE: reviewing $BASE..HEAD ($AHEAD commit(s)); uncommitted changes are not included. Use --uncommitted to review those." >&2
    fi
    echo "$BASE..HEAD"
    exit 0
  fi
fi

if dirty; then
  echo "NOTE: nothing ahead of ${BASE:-a base branch}; reviewing uncommitted changes." >&2
  echo "UNCOMMITTED"
  exit 0
fi

echo "NOTE: nothing ahead of ${BASE:-a base branch} and the working tree is clean; reviewing the last commit." >&2
echo "HEAD~1..HEAD"
