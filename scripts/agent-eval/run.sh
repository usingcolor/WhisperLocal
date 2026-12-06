#!/usr/bin/env bash
# Run every prepared clone through a fresh headless Claude Code process.
#   EVAL_DIR=/some/scratch PARALLEL=3 scripts/agent-eval/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
eval_dir="${EVAL_DIR:?set EVAL_DIR}"
one() {
  run="$1"; task="$(python3 -c "import json,sys;print(json.load(open('$eval_dir/assignment.json'))['$run']['task'])")"
  cd "$eval_dir/runs/$run"
  start=$(date +%s)
  env -u OPENAI_API_KEY -u ANTHROPIC_API_KEY \
    claude -p "$(cat "$here/tasks/$task.md")" --model sonnet \
      --setting-sources project,local --output-format stream-json --verbose \
      --permission-mode acceptEdits --allowedTools "Bash Read Edit Write Glob Grep" \
      --disallowedTools "WebFetch WebSearch Bash(git push:*) Bash(curl:*) Bash(security:*)" \
      --max-budget-usd 6 > "$eval_dir/runs/$run.jsonl" 2> "$eval_dir/runs/$run.stderr" || true
  echo $(( $(date +%s) - start )) > "$eval_dir/runs/$run.seconds"
  echo "done $run"
}
export -f one; export here eval_dir
ls "$eval_dir/runs" | grep -E '^run-[0-9]+$' | xargs -P "${PARALLEL:-3}" -I{} bash -c 'one {}'
