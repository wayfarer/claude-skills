#!/usr/bin/env bash
# Harness: apply the remediation plan produced by codex-plan.sh.
# The review file's contents are embedded in the prompt so the agent has full context.
# Usage: codex-execute.sh <review-file> [workspace-path] [model-spec] [target]
# model-spec is MODEL_ID or MODEL_ID:EFFORT (e.g. gpt-6-astra:high)
# target is the REVIEW_TARGET the plan harness printed. When it is UNCOMMITTED the
# review covered the working tree, so the fixes are left uncommitted too: a commit
# here would sweep the user's unfinished work in with them.
# The body lives in main() so bash parses the whole file before running any of
# it: the agent has workspace-write access and may edit this very script (it did,
# when the skill reviewed its own repo), and bash otherwise resumes reading the
# modified file at a stale byte offset after codex exec returns.
# Execution runs at least at high reasoning effort: a low/medium review spec is
# raised to high here, while xhigh/max/ultra are kept as requested.

set -euo pipefail

main() {
  if [[ -z "${1:-}" ]]; then
    echo "ERROR: REVIEW_FILE required. Usage: codex-execute.sh <review-file> [workspace-path] [model-spec]" >&2
    exit 1
  fi

  REVIEW_FILE="$1"
  WORKSPACE="${2:-$(pwd)}"
  MODEL_SPEC="${3:-gpt-6-astra:high}"
  TARGET="${4:-}"

  if [[ "$TARGET" == "UNCOMMITTED" ]]; then
    FINISH="The review covered uncommitted work, so do not commit, stage, stash or reset anything: leave every fix as an uncommitted edit in the working tree, then list the files you changed."
  else
    FINISH="When every fix is applied, commit the changes with a concise commit message."
  fi

  # Parse model spec: split on : into model ID and optional reasoning effort
  if [[ "$MODEL_SPEC" == *:* ]]; then
    MODEL_ID="${MODEL_SPEC%%:*}"
    REASONING_EFFORT="${MODEL_SPEC##*:}"
    case "$REASONING_EFFORT" in
      low|medium) REASONING_EFFORT="high" ;;
    esac
    EFFORT_ARGS=(-c "model_reasoning_effort=$REASONING_EFFORT")
  else
    MODEL_ID="$MODEL_SPEC"
    EFFORT_ARGS=(-c "model_reasoning_effort=high")
  fi

  if [[ ! -f "$REVIEW_FILE" ]]; then
    echo "ERROR: review file not found: $REVIEW_FILE" >&2
    exit 1
  fi

  codex exec \
    -C "$WORKSPACE" \
    -s workspace-write \
    -m "$MODEL_ID" \
    "${EFFORT_ARGS[@]}" \
    --ephemeral \
    "The following code review identified issues that need fixing. Execute the remediation plan exactly as described — work through each numbered item in order, making all file edits. $FINISH

$(cat "$REVIEW_FILE")"
}

main "$@"
