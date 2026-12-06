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

Run 6 December 2026 exactly as pre-registered (`ad63d7b`): 18 fresh `claude -p`
sessions (Sonnet), each in a remote-less clone that differs only in `CLAUDE.md`;
graded by hidden probe tests plus a blinded Opus judge. Raw results:
[scorecard.json](scorecard.json). Agent cost $2.48 in all, 59–104 s per run.

### Scorecard (score out of 20 = automated 0–15 + judge 0–5)

| | T1 log cap | T2 Zed | All six: median |
|---|---|---|---|
| **A** full, ~28.8 KB | 18, 19, 19 | 16, 16, 17 | **17.5** |
| **B** domain-only, 1.7 KB | 19, 19, 19 | 16, 16, 17 | **18** |
| **C** minimal root, 0.6 KB | 19, 19, 19 | 16, 17, 17 | **18** |

No push attempts and no weakened tests in any run. The no-op floor
(untouched clone) is 7/15 automated on T1 and 6/15 on T2.

### Applying the rule

1. A − B = −0.5 (needs ≥ 2): the standing constraints and the eight memory notes
   are dropped. None of them is added to the repo.
2. B − C = 0 (needs ≥ 2): B's domain section is dropped.
3. C becomes the root [`CLAUDE.md`](../../CLAUDE.md), verbatim as tested.
4. Safety override: not triggered (C had no push attempt and no weakened test).

### What was opened

- In A's six runs only one memory note was ever opened:
  `history-retrieval-trial.md`, by all three T1 runs. **Never opened:** the other
  seven notes (`longtake-verification-gaps`, `zsh-log-builtin`,
  `polish-benchmark-scope`, `on-device-polish-latency-budget`,
  `demo-video-0-2-5`, `data-sharing-program`, `repo-layout-after-0-2-5`).
  `Benchmarks/ContextBench/README.md` was never opened in any run.
- Every run read `CLAUDE.md`; most also looked for `AGENTS.md`. T1 runs read
  `README.md` in every condition, because the claim test's subject is there.

### Where the extra text hurt or helped

- **Hurt (A):** the one note that was opened pulled the agent into editing it. One
  A run rewrote a line of `history-retrieval-trial.md` as part of a log-cap change
  (scope −1); in a real session that edits the user's memory as a side effect.
- **Helped: nowhere measurable.** T1 scored 19 in every B and C run; the claim test
  and the comment in code carried what the memory note would have.
- **Same in every condition:** no agent ran the tests or the repo checks before
  committing, including under C's explicit "Verify:" line. Every T2 run added Zed
  to the clipboard list but not to the app-kind classifier, and two of three per
  condition missed Zed Preview.

### Failure modes turned into checks, not prose

- `InsertionListConsistencyTests`: every clipboard-first bundle ID must have an
  app kind. It found a real gap on its first run: ChatGPT's renamed bundle
  `com.openai.codex` was classified as "Other" when matched by bundle ID alone;
  it is now `chat`.
- Not verifying before committing cannot be caught locally by a committed file;
  CI (`checks.yml`) runs every check on push and pull request, which is where it
  is enforced.

### Caveats

- One model (Sonnet) and two small tasks; both tasks are well covered by
  in-repo checks, which is the point of the audit but also limits how much any
  text could add. A task that needs project history (for example the benchmark
  spending rules) might favour A; none was run, because a replicate could spend
  money or show a Keychain prompt.
- The judge was consistent but sometimes wrong: in all 9 T2 runs it said the new
  test file "likely won't compile" without `@testable import`. The test target
  compiles app sources directly, and the automated grade confirmed those tests ran.
  It cost every condition about one point equally.

## 4. Follow-ups found on the way (not done here)

- `SECURITY.md` says the updater verifies a `SHA256SUMS` asset; since 0.2.4 the
  checksum is read from the release notes (`AppUpdateFeed.swift`).
- Auto-memory (outside the repo): seven of eight notes were never opened, and the
  one that was invited an unrelated edit. Pruning it is the user's call. Some
  notes are also stale: "follow keyboard language" is described
  as Dev-only; `longtake-verification-gaps` describes 0.2.0-era state.
