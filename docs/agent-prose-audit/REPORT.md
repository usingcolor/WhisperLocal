# Agent-facing prose audit

Branch `chore/agent-prose-audit`, cut from `ba57aa1` (public `main`; local `main`
is stale at `41f1a59`). Pre-registration: [PREREGISTRATION.md](PREREGISTRATION.md).

## 1. Inventory

The repo has no `AGENTS.md`, `CLAUDE.md`, `.claude/` skills or agents, or cursor
rules. The agent-facing text lives in four places in the repo, plus the
auto-memory outside it, which is what agents in this project actually load.

| Text | Bytes before → after | Audience |
|---|---|---|
| `README.md`: Contributing, Build from source, project layout | 23,557 → 23,633 (whole file) | humans and agents |
| `.github/release-notes.md`: two HTML comments (signing placeholder note; 0.2.5 prep log + volunteer-sharing backlog) | 20,243 → 16,453 | maintainers and agents only (stripped from release pages) |
| `Benchmarks/README.md` | 5,746 → 4,516 | humans and agents |
| `Benchmarks/ContextBench/README.md` | 10,169 (unchanged) | research record + usage |
| `project.yml` comments (team ID, transformers pin) | 3 lines → 2 | agents and humans |
| `SECURITY.md` | 1,137 (unchanged) | reporters |
| Auto-memory, outside the repo: `MEMORY.md` index + 8 notes | 1,123 index, 26,553 total | agents only; the index loads every session |

## 2. Classification

**Restates the code (deleted)**
- Benchmark README command and flag table: `polish-bench help` prints the same; it
  now points there.
- Benchmark README open-weight model ids and sizes: `Engines.swift`.
- Release-notes 0.2.5 preparation log (test counts, signing state, demo checks): stale
  history of a shipped release; git and the release page hold it.

**Mechanically enforceable (converted, then the prose went)**

| Rule (where it was) | Now |
|---|---|
| Never commit API keys or signing identities (README) | `check-repo.py` `check_no_secrets` |
| Do not commit a team ID (project.yml) | `check_no_team_id` |
| arm64 only, FluidAudio needs Float16 (README) | `check_arm64_only` |
| Don't bump swift-transformers to 1.3 without WhisperKit 1.x (project.yml) | `check_transformers_pin` |
| "125 cases", "103 English and 22 Korean", "ten sessions of twelve takes" (READMEs) | `check_benchmark_counts` |
| Benchmark command list (Benchmarks README) | `check_bench_usage`; it found `probe` missing from `help`, now added |
| Signing placeholder: "do not hand-write it" (release notes comment) | `check-release.py`: one placeholder, no hand-written signing state above the first version |
| Maintainer notes in release notes | `check-release.py` rejects HTML comments there |
| Regenerate after adding or moving files (README) | CI: `xcodegen generate` then `git diff --exit-code` on the project |
| README numbers and defaults: context limits, cloud defaults, log cap, bundle IDs, Dev-only capture | `DocumentedBehaviourTests` (mutation-checked: editing the README fails it) |
| Volunteer sharing and window titles stay Dev-only (release notes) | `DataSharingTests` (existing) + `DocumentedBehaviourTests` |

CI (`checks.yml`) now runs both scripts, the drift step, and the Python tests
(`scripts/tests/test_check_repo.py`, 19 tests: each rule passes the real repo and
fails a mutated copy).

**Irreducible judgment (kept, short)**
- The remotes are public: never push. Ask before spending money or sending
  someone's own dictations to a provider. No check can see intent; these are the
  candidate root text (condition C).
- The volunteer-sharing release backlog (consent origin binding, renewed opt-in,
  in-flight cancellation, server retention, redaction by language): moved from the
  release notes to a 10-line comment beside the Dev gate in `DataSharingPayload.swift`.
- Benchmark rationale (why baselines, why open-weight models are not in `all`,
  licence caution, thinking-model caveat) and the ContextBench research record:
  kept; they are results and reasons, not instructions.
- README user documentation: kept; only its contributor line now names the check.

## 3. Ablation

Status: **pre-registered and harness validated; replicates not yet run.**

- Conditions, tasks, rubric and prune rule are fixed in the pre-registration,
  committed (`951e578`) before any run.
- The harness builds 18 shuffled, remote-less clones that differ only in
  `CLAUDE.md` (A 3.6 KB + 25 KB of notes, B 1.7 KB, C 0.6 KB), and grades with
  hidden probe tests and a blinded judge. Dry grading of untouched clones gives
  the no-op floor: T1 7/15, T2 6/15 automated. A fresh clone builds and tests in
  about 46 s.
- Blocked: fresh headless `claude -p` processes fail with "OAuth session expired",
  and cold subagents are not a substitute: they load this project's auto-memory
  index automatically (which would contaminate B and C) and start in another
  session's checkout. `codex` fails to decode its model list, so it cannot judge
  either.

To run once `claude` is logged in again:

```bash
EVAL_DIR=/tmp/wl-eval bash scripts/agent-eval/setup.sh
EVAL_DIR=/tmp/wl-eval PARALLEL=3 bash scripts/agent-eval/run.sh
EVAL_DIR=/tmp/wl-eval python3 scripts/agent-eval/grade.py
```

Until it runs, no root `CLAUDE.md` is added: the pre-registered rule decides
whether B's domain text earns its place over C, and whether anything from the
auto-memory belongs in the repo at all.

## 4. Follow-ups found on the way (not done here)

- `SECURITY.md` says the updater verifies a `SHA256SUMS` asset; since 0.2.4 the
  checksum is read from the release notes (`AppUpdateFeed.swift`).
- Auto-memory notes are stale in places: "follow keyboard language" is described
  as Dev-only; `longtake-verification-gaps` describes 0.2.0-era state. They live
  outside the repo, so they are the user's to prune.
