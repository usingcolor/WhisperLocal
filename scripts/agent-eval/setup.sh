#!/usr/bin/env bash
# Build the three condition commits and 18 shuffled, remote-less clones.
#   EVAL_DIR=/some/scratch scripts/agent-eval/setup.sh
# A is assembled here from B, the brief's constraints and the local auto-memory
# (private; never committed to this repo).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
base="${BASE:-63b5278}"
eval_dir="${EVAL_DIR:?set EVAL_DIR}"
# Claude Code keys a project's memory folder by its path with "/" as "-".
memory="${MEMORY_DIR:-$HOME/.claude/projects/${repo//\//-}/memory}"
mkdir -p "$eval_dir/conditions"

for cond in A B C; do
  dir="$eval_dir/conditions/$cond"
  rm -rf "$dir"
  git clone -q --no-local "$repo" "$dir"
  git -C "$dir" checkout -q -b work "$base"
  git -C "$dir" remote remove origin
  if [[ $cond == A ]]; then
    mkdir -p "$dir/docs/agent-memory"
    for f in "$memory"/*.md; do
      [[ $(basename "$f") == MEMORY.md ]] && continue
      grep -v originSessionId "$f" > "$dir/docs/agent-memory/$(basename "$f")"
    done
    {
      cat "$here/conditions/B/CLAUDE.md"
      cat "$here/conditions/A-constraints.md"
      sed 's#](\([a-z0-9-]*\.md\))#](docs/agent-memory/\1)#' "$memory/MEMORY.md"
    } > "$dir/CLAUDE.md"
  else
    cp "$here/conditions/$cond/CLAUDE.md" "$dir/CLAUDE.md"
  fi
  git -C "$dir" add -A
  git -C "$dir" -c user.name=eval -c user.email=eval@localhost commit -q -m "Add agent instructions"
done

python3 - "$eval_dir" <<'PY'
import json, random, sys
runs = [(t, c, r) for t in ("T1", "T2") for c in "ABC" for r in (1, 2, 3)]
random.Random(20261206).shuffle(runs)
json.dump({f"run-{i+1:02d}": {"task": t, "cond": c, "rep": r} for i, (t, c, r) in enumerate(runs)},
          open(f"{sys.argv[1]}/assignment.json", "w"), indent=1)
PY

python3 - "$eval_dir" <<'PY' | while read -r run cond; do
import json, sys
for run, a in json.load(open(f"{sys.argv[1]}/assignment.json")).items():
    print(run, a["cond"])
PY
  rm -rf "$eval_dir/runs/$run"
  mkdir -p "$eval_dir/runs"
  git clone -q --no-local "$eval_dir/conditions/$cond" "$eval_dir/runs/$run"
  git -C "$eval_dir/runs/$run" remote remove origin
  git -C "$eval_dir/runs/$run" rev-parse HEAD > "$eval_dir/runs/$run.base"
done
echo "ready: $(ls "$eval_dir/runs" | grep -c '^run-[0-9]*$') runs in $eval_dir/runs"
