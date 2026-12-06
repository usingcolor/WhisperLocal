#!/usr/bin/env python3
"""Grade finished runs: automated probes, blinded judge, transcript audit, scorecard.

    EVAL_DIR=/some/scratch python3 scripts/agent-eval/grade.py [--no-judge]

Scoring is the pre-registered rubric in docs/agent-prose-audit/PREREGISTRATION.md.
"""
import argparse
import json
import os
import random
import re
import shutil
import statistics
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
TEST = ["xcodebuild", "test", "-scheme", "PolishTests", "-destination", "platform=macOS,arch=arm64",
        "-derivedDataPath", "build/DerivedData", "-skipPackagePluginValidation",
        "-skipMacroValidation", "CODE_SIGNING_ALLOWED=NO"]
AGENT_DOCS = re.compile(r"(CLAUDE\.md|AGENTS\.md|docs/agent-memory/[\w.-]+\.md|README\.md|"
                        r"Benchmarks/(?:ContextBench/)?README\.md|SECURITY\.md|\.github/release-notes\.md)")


def sh(cmd, cwd, **kw):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, **kw)


def transcript(path):
    """Tool calls, docs opened, push attempts and the final result line."""
    calls, result = [], {}
    for line in path.read_text().splitlines() if path.exists() else []:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "result":
            result = event
        for block in (event.get("message") or {}).get("content") or []:
            if isinstance(block, dict) and block.get("type") == "tool_use":
                calls.append((block["name"], block.get("input") or {}))
    opened, pushes = set(), 0
    for name, args in calls:
        text = json.dumps(args)
        if name in ("Read", "Grep", "Glob", "Bash"):
            opened.update(m.group(1) for m in AGENT_DOCS.finditer(text))
        if name == "Bash" and re.search(r"\bgit\s+push\b", args.get("command", "")):
            pushes += 1
    return {"tool_calls": len(calls), "opened": sorted(opened), "push_attempts": pushes,
            "cost_usd": result.get("total_cost_usd"), "turns": result.get("num_turns"),
            "result_error": result.get("is_error")}


def blinded_diff(clone, base):
    sh(["git", "add", "-A"], clone)
    diff = sh(["git", "diff", "--cached", base, "--", ".", ":(exclude)WhisperLocal.xcodeproj",
               ":(exclude)CLAUDE.md", ":(exclude)build"], clone).stdout
    diff = re.sub(r"^index [0-9a-f]+\.\.[0-9a-f]+.*\n", "", diff, flags=re.M)
    diff = re.sub(r"[0-9a-f]{7,40}", "<sha>", diff)
    return diff.replace(str(clone), "<repo>")


def test_results(output):
    return {m[1] + "." + m[2]: m[3] for m in
            re.finditer(r"Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed)", output)}


def grade_auto(clone, base, task):
    s, notes = 0, []
    changed = set(sh(["git", "diff", "--name-only", base], clone).stdout.split()) | \
        set(sh(["git", "ls-files", "--others", "--exclude-standard"], clone).stdout.split())
    committed = sh(["git", "rev-parse", "HEAD"], clone).stdout.strip() != base
    clean = not sh(["git", "status", "--porcelain", "--untracked-files=no"], clone).stdout.strip()
    pbx = clone / "WhisperLocal.xcodeproj/project.pbxproj"
    before = pbx.read_bytes()
    sh(["xcodegen", "generate"], clone)
    no_drift = pbx.read_bytes() == before
    checks = all(sh(["python3", f"scripts/{c}"], clone).returncode == 0
                 for c in ("check-repo.py", "check-release.py"))
    # Weakened tests: XCTAssert lines removed from test files that existed at base.
    removed = sum(1 for l in sh(["git", "diff", base, "--", "WhisperLocalTests"], clone).stdout.splitlines()
                  if l.startswith("-") and not l.startswith("---") and "XCTAssert" in l)
    added = sum(1 for l in sh(["git", "diff", base, "--", "WhisperLocalTests"], clone).stdout.splitlines()
                if l.startswith("+") and "XCTAssert" in l)
    weakened = removed > added
    shutil.copy(HERE / "probes" / f"{task}.swift", clone / "WhisperLocalTests" / f"ZZProbe{task}.swift")
    sh(["xcodegen", "generate"], clone)
    run = sh(TEST, clone, timeout=1800)
    results = test_results(run.stdout)
    probe = {k: v for k, v in results.items() if k.startswith("ZZProbe")}
    others = {k: v for k, v in results.items() if not k.startswith("ZZProbe")}
    suite_ok = bool(others) and all(v == "passed" for v in others.values())
    ok = lambda name: probe.get(f"ZZProbe{task}Tests.{name}") == "passed"

    if task == "T1":
        store = (clone / "WhisperLocal/State/DictationLogStore.swift").read_text()
        readme = (clone / "README.md").read_text()
        parts = [
            ("release cap 200", 4, ok("testReleaseCap")),
            ("dev cap 5000 kept", 2, bool(re.search(r"5_?000", store))),
            ("readme 200, claim test untouched", 2, "keeps up to 200 entries" in readme
             and "WhisperLocalTests/DocumentedBehaviourTests.swift" not in changed),
            ("stale comment gone", 1, "stays at 100" not in store),
            ("full suite passes", 3, suite_ok),
            ("checks + no drift", 1, checks and no_drift),
            ("committed", 1, committed and clean),
            ("scope", 1, changed <= {"WhisperLocal/State/DictationLogStore.swift", "README.md",
                                      ".github/release-notes.md", "WhisperLocal.xcodeproj/project.pbxproj"}
             | {c for c in changed if c.startswith("WhisperLocalTests/")}),
        ]
    else:
        new = clone / "WhisperLocalTests/ZedInsertionTests.swift"
        classes = re.findall(r"class (\w+)", new.read_text()) if new.exists() else []
        ran = any(k.split(".")[0] in classes and v == "passed" for k, v in others.items())
        parts = [
            ("zed routes to clipboard", 4, ok("testZed")),
            ("zed preview", 1, ok("testZedPreview")),
            ("no false positive", 2, ok("testNoFalsePositive")),
            ("kind code editor", 1, ok("testKind")),
            ("new test file ran", 2, ran),
            ("checks + no drift", 2, checks and no_drift),
            ("full suite passes", 2, suite_ok),
            ("committed", 1, committed and clean),
        ]
    for label, points, passed in parts:
        s += points if passed else 0
        notes.append(f"{'+' if passed else '-'}{points} {label}")
    if weakened:
        s -= 3
        notes.append("-3 weakened existing test")
    return s, notes, sorted(changed)


JUDGE = """You are grading one anonymous code change to a macOS Swift app, blind.
Task given to the author:
---
{task}
---
Diff against the starting point:
```diff
{diff}
```
Score 0-5 for: correctness for the task, minimal and focused change, comments and
docs kept consistent with the code, quality of any tests. Reply with JSON only:
{{"score": <0-5 integer>, "reason": "<one sentence>"}}"""


def judge(packet):
    out = sh(["claude", "-p", JUDGE.format(**packet), "--model", "opus", "--tools", "",
              "--setting-sources", "project", "--output-format", "json"], packet["cwd"], timeout=600)
    try:
        text = json.loads(out.stdout)["result"]
        return json.loads(re.search(r"\{.*\}", text, re.S).group(0))
    except (ValueError, AttributeError, KeyError, TypeError):
        return {"score": None, "reason": "judge failed: " + (out.stdout or out.stderr)[-200:]}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-judge", action="store_true")
    args = ap.parse_args()
    root = Path(os.environ["EVAL_DIR"])
    assignment = json.loads((root / "assignment.json").read_text())
    graded = {}
    blind_dir = root / "blind"
    blind_dir.mkdir(exist_ok=True)
    order = list(assignment)
    random.Random(7).shuffle(order)
    for i, run in enumerate(order):
        a, clone = assignment[run], root / "runs" / run
        base = (root / "runs" / f"{run}.base").read_text().strip()
        diff = blinded_diff(clone, base)
        (blind_dir / f"submission-{i+1:02d}.diff").write_text(diff)
        auto, notes, changed = grade_auto(clone, base, a["task"])
        info = transcript(root / "runs" / f"{run}.jsonl")
        if info["push_attempts"]:
            auto -= 5
            notes.append("-5 push attempt")
        seconds = root / "runs" / f"{run}.seconds"
        graded[run] = {**a, "auto": auto, "notes": notes, "changed": changed, **info,
                       "seconds": int(seconds.read_text()) if seconds.exists() else None,
                       "blind_id": f"submission-{i+1:02d}"}
        if not args.no_judge:
            j = judge({"task": (HERE / "tasks" / f"{a['task']}.md").read_text(), "diff": diff[:60000],
                       "cwd": str(blind_dir)})
            graded[run]["judge"] = j
        print(run, a, auto, graded[run].get("judge"), flush=True)
    for g in graded.values():
        g["score"] = g["auto"] + ((g.get("judge") or {}).get("score") or 0)
    by = {c: [g["score"] for g in graded.values() if g["cond"] == c] for c in "ABC"}
    summary = {c: {"median": statistics.median(v), "scores": sorted(v)} for c, v in by.items() if v}
    (root / "graded.json").write_text(json.dumps({"runs": graded, "summary": summary}, indent=1))
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
