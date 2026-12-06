#!/usr/bin/env python3
"""Repository rules that used to live in prose. Each check names the rule it enforces.

Run from anywhere: python3 scripts/check-repo.py
"""
import argparse
import json
import re
import subprocess
from pathlib import Path


class Failure(Exception):
    pass


def tracked_files(root):
    try:
        out = subprocess.run(
            ["git", "ls-files", "-z"], cwd=root, check=True, capture_output=True
        ).stdout
        return [root / p for p in out.decode().split("\0") if p]
    except (OSError, subprocess.CalledProcessError):
        return [p for p in root.rglob("*") if p.is_file() and ".git" not in p.parts]


# Real keys are long; fixtures in the tests are deliberately short.
SECRET = re.compile(
    rb"sk-ant-[a-z0-9]+-[A-Za-z0-9_-]{40,}"
    rb"|sk-(?:proj-)?[A-Za-z0-9_-]{40,}"
    rb"|AKIA[0-9A-Z]{16}"
    rb"|-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----"
)


def check_no_secrets(root, files):
    """Never commit API keys or signing identities."""
    hits = []
    for path in files:
        if path.suffix in {".png", ".gif", ".mp4", ".jpg", ".icns", ".car"}:
            continue
        try:
            data = path.read_bytes()
        except OSError:
            continue
        if SECRET.search(data):
            hits.append(str(path.relative_to(root)))
    if hits:
        raise Failure("possible secret committed in: " + ", ".join(hits))


def check_no_team_id(root, _files):
    """Signing team is set locally in Xcode; the project files carry none."""
    for rel in ("project.yml", "WhisperLocal.xcodeproj/project.pbxproj"):
        path = root / rel
        if not path.exists():
            continue
        for line in path.read_text().splitlines():
            m = re.search(r"DEVELOPMENT_TEAM\s*[:=]\s*\"?([A-Z0-9]+)", line)
            if m:
                raise Failure(f"{rel} commits DEVELOPMENT_TEAM {m[1]!r}; set the team locally")


def check_arm64_only(root, _files):
    """FluidAudio needs Float16, which x86_64 lacks: every config builds arm64 only."""
    project = (root / "project.yml").read_text()
    archs = re.findall(r"^\s*ARCHS:\s*(.+?)\s*$", project, re.M)
    excluded = re.findall(r"^\s*\"?EXCLUDED_ARCHS(?:\[[^\]]*\])?\"?:\s*(.+?)\s*$", project, re.M)
    if not archs or any(a != "arm64" for a in archs):
        raise Failure(f"project.yml ARCHS must all be arm64, found {sorted(set(archs))}")
    if not excluded or any(e != "x86_64" for e in excluded):
        raise Failure("project.yml EXCLUDED_ARCHS must all be x86_64")


def _version(spec):
    return tuple(int(x) for x in spec.split("."))


def check_transformers_pin(root, _files):
    """swift-transformers 1.3+ needs WhisperKit 1.x (which vendors transformers)."""
    project = (root / "project.yml").read_text()
    def pin(name):
        m = re.search(
            rf"^\s+{re.escape(name)}:\s*\n(?:\s+url:.*\n)\s+(?:from|minorVersion|exactVersion):\s*\"?([0-9.]+)",
            project, re.M,
        )
        if not m:
            raise Failure(f"project.yml: cannot find the {name} version")
        return _version(m[1])
    transformers, whisperkit = pin("swift-transformers"), pin("WhisperKit")
    if transformers >= (1, 3) and whisperkit < (1, 0):
        raise Failure("swift-transformers >= 1.3 needs WhisperKit >= 1.0; move both together")


NUMBER_WORDS = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
}


def _num(text):
    return NUMBER_WORDS.get(text.lower()) or int(text.replace(",", ""))


def check_benchmark_counts(root, _files):
    """Case counts quoted in the docs match the case files."""
    cases = json.loads((root / "Benchmarks/cases/transcripts.json").read_text())["cases"]
    total = len(cases)
    korean = sum(1 for c in cases if c.get("language") == "ko")
    english = sum(1 for c in cases if "language" not in c)
    sessions = json.loads((root / "Benchmarks/ContextBench/cases/sessions.json").read_text())["sessions"]
    take_counts = {len(s["takes"]) for s in sessions}

    expectations = [
        ("README.md", r"(\d+) scripted transcripts, including (\d+) Korean", (total, korean)),
        ("README.md", r"benchmark has (\d+) English and (\d+) Korean cases", (english, korean)),
        ("Benchmarks/README.md", r"(\d+) hand-written cases", (total,)),
        ("Benchmarks/ContextBench/README.md", r"(\w+) sessions of (\w+) takes",
         (len(sessions), take_counts.pop() if len(take_counts) == 1 else None)),
    ]
    for rel, pattern, actual in expectations:
        text = (root / rel).read_text()
        found = re.findall(pattern, text)
        if not found:
            raise Failure(f"{rel}: expected a sentence matching {pattern!r}")
        for groups in found:
            groups = groups if isinstance(groups, tuple) else (groups,)
            quoted = tuple(_num(g) for g in groups)
            if quoted != actual:
                raise Failure(f"{rel} says {quoted} for {pattern!r}; the case files have {actual}")


def check_bench_usage(root, _files):
    """`polish-bench help` lists every command the tool accepts (the README defers to it)."""
    source = (root / "Benchmarks/PolishBench/Bench.swift").read_text()
    usage = re.search(r'static let usage = """(.*?)"""', source, re.S)
    main = re.search(r"switch options\.command \{(.*?)default:", source, re.S)
    if not usage or not main:
        raise Failure("Bench.swift: cannot find usage text or command switch")
    commands = re.findall(r'case "([a-z]+)"', main[1])
    block = usage[1].split("commands", 1)[-1].split("\n\n", 1)[0]
    listed = set(re.findall(r"^\s+([a-z]+)\s+\S", block, re.M))
    missing = [c for c in commands if c not in listed and c not in {"help"}]
    if missing:
        raise Failure("polish-bench usage does not list: " + ", ".join(missing))


CHECKS = [
    check_no_secrets,
    check_no_team_id,
    check_arm64_only,
    check_transformers_pin,
    check_benchmark_counts,
    check_bench_usage,
]


def run(root):
    files = tracked_files(root)
    failures = []
    for check in CHECKS:
        try:
            check(root, files)
        except Failure as error:
            failures.append(f"{check.__name__}: {error}")
        except (OSError, KeyError, ValueError) as error:
            failures.append(f"{check.__name__}: cannot check ({error})")
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args()
    failures = run(args.root)
    if failures:
        parser.exit(1, "".join(f"error: {f}\n" for f in failures))
    print(f"Repository checks passed: {len(CHECKS)} rules.")


if __name__ == "__main__":
    main()
