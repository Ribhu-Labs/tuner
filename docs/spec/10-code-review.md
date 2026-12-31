# Tuner Code Review Workflow

How work reaches `main` from T05 on. The core invariant of [09-git-workflow.md](09-git-workflow.md) — **`main` is always green** — is unchanged; this document adds the second invariant: **nothing merges on its author's own say-so.**

Review and merge are run by the [teamflow](https://github.com/Ribhu-Labs/teamflow) plugin (`teamflow@teamflow`, installed in `.claude/settings.json`, configured in `.claude/teamflow.json`). teamflow's own rules — roles, handoffs, `tf` exit codes, the claim/gate/verdict/merge steps — are the `teamflow:workflow` skill (`skills/workflow/SKILL.md` upstream) and are **not restated here**; this page says what is specific to Tuner: what the gate is, what reviewers check against, and how findings are graded. Where the two differ on mechanics, the skill wins; where they differ on what is checked, this page and the specs win — but see §5 for how little of that the plugin enforces. How to start the team: [05-agent-team-setup.md](../05-agent-team-setup.md).

Every build task is implemented by one agent and merged by a different one, with fresh context, that re-derives the verdict from the pushed head and the specs rather than from the implementer's report.

## 1. Roles

Who does what, who spawns whom, and that the reviewer of a round alone arms or runs a merge: the `teamflow:workflow` skill. On this page *the reviewer* is the agent that holds the round: `code-reviewer`, which works alone, or in an audit round `audit-lead`, which has five auditors review the head. Tuner adds one rule: the implementer never merges its own PR, not after a green gate, not for a one-line fix, not "to save a round".

**Reviewers never edit code.** If they fixed what they found, they would be reviewing their own work. A reviewer that wants a change files a finding and rejects. The teamflow review agents withhold Edit and Write for this reason — a guard rail, not a wall: they have `Bash`, and `Bash` can write files. Removing the easy path is not the same as making it impossible, so the rule is what holds the line, exactly as for the server-side enforcement in §9.

## 2. Lifecycle

The implementer runs the gate (§4) and opens the PR (§3). The manager then starts a review round as the skill describes ("Handoffs", "Review and merge"): a fresh reviewer claims the PR, checks CI's `gate` (§4), reviews the head or in an audit round has five fresh auditors review it (§5), and records one verdict (§6). `APPROVE` leads to the merge (§7); `REQUEST_CHANGES` leads to a rework and a new round (§8).

**Which kind of round** is the manager's choice before each round, by the skill's rule ("Kind of round"): an audit round when the PR closes a `severity:high` Issue, when the human asked for an audit, when the PR has already had one, or when the manager cannot read which of these holds; otherwise a code review round. This page applies to both kinds alike.

## 3. Implementer steps

```bash
# 1. branch from up-to-date main
git fetch origin && git switch main && git pull --ff-only
git switch -c <type>/<issue#>-<slug>

# 2. implement the task per 07-build-plan.md; atomic Conventional commits (09 §2–§3)

# 3. the gate (§4)
./scripts/gate.sh

# 4. publish — pushes the branch and opens the PR
tf pr create --title "TNN — <task title>" --body-file - <<'EOF_BODY'
...the filled-in .github/pull_request_template.md...
EOF_BODY
```

`tf pr create` refuses a dirty tree, the base branch, a detached HEAD and an unedited template, and pushes the branch first.

The PR body follows [.github/pull_request_template.md](../../.github/pull_request_template.md): which task, which suite cases, the red/green record, the gate transcript, any spec decision made along the way, and the areas the implementer most wants scrutinised. It carries `Closes #<n>` for each resolved Issue. Claims in the PR body are *hints* for the reviewers, never evidence — they re-derive everything.

**Red/green.** `.claude/teamflow.json` sets `tdd: required`; the skill ("Red/green") says what the PR body records. A change that cannot be tested (prose, configuration) says so and why. Missing red/green evidence on a testable change is a `major` (§6).

**Who spawns whom.** The implementer cannot spawn agents; it opens the PR and reports it (skill, "Handoffs"). The prompt a reviewer gets is deliberately bare (PR number, branch, Issue; an auditor also gets the pinned head SHA); §9 records why.

## 4. The gate at review, and running things locally

**The gate is `./scripts/gate.sh`**, and it is the single definition of green: ruff, the pickle ban, the shell-syntax check, the workflow-pin check ([09 §8](09-git-workflow.md)), the two secret scans (working tree and branch history), the HF-cache seed, unit and integration tests, coverage, and the docs, test-ID and per-module coverage checks. Read the script for the list; it is not repeated here. The implementer runs it before opening a PR. CI runs the same script: `.github/workflows/gate.yml` runs the job `gate` on every `pull_request`, which installs the toolchain, writes a throwaway `.env` (`scripts/write_ci_env.sh`), starts the compose stack and then runs `./scripts/gate.sh`. The job id is the check name, and the teamflow ruleset requires that context (§9). The only things that differ between the two runs are the environment: CI also starts `mock-judge` and uses the disposable `.env`.

The local run is mandatory before opening a PR because teamflow's implementer rule requires it and it surfaces a red gate before a review round is spent. Neither run covers `gpu` tests (run manually in T15, per the marker in `pyproject.toml`) or `slow` tests (run by the nightly workflow): `gate.sh` excludes both with its `-m` expression.

**At review**, the reviewer runs `tf pr checkout <N>` in its own worktree, then `tf pr gate <N>`. On GitHub that waits for CI's required checks on the exact head and does not run the script a second time. Red is a `blocker`; the round continues so the implementer gets the whole picture. A gate that could not run, or whose result is unreadable, is a STOP: no verdict is recorded on an unverified gate. `tf` exit codes are in the workflow skill.

A reviewer or auditor that needs to run the suite itself — to re-run a new test against the base branch's code for red/green, to reproduce a failure — does it in its own worktree:

```bash
tf pr checkout <N> && uv sync --extra dev --extra train && ./scripts/gate.sh
rm -f .env                                  # when you finish
```

`tf pr checkout` refuses the main worktree, detaches at the PR head and copies `.env` in from the main worktree. The sync is separate because `dev` is an extra and a bare `uv sync` uninstalls ruff and pytest, and `train` is needed from T11 on so `tests/integration/test_trainer.py` (which imports torch/peft/accelerate at collection time) doesn't fail the whole run on a collection error. `gate.sh` reads `.env` itself, so there is no export step to forget — and it refuses, naming the missing variables, when credentials are incomplete rather than proceeding on a partial set. It exits 2 naming the fix when a precondition is unmet, the toolchain sync included. If the main worktree has no `.env`, or the compose stack cannot be brought up, the local run cannot happen: say so and stop. Never invent credentials.

Delete `.env` when you finish. It is gitignored, so this is not about avoiding a stray commit — it is a real credentials file, and copies left in disposable worktrees are how one eventually outlives its worktree.

The gate is a script rather than a list of commands for a reason worth keeping: **no shell state persists between an agent's commands** — not variables, and not even the working directory. A runbook that assigns a variable in one step and uses it in the next silently does the wrong thing. A script runs as one command, and `gate.sh` syntax-checks every shell script in `scripts/` — identified by shebang, not by a `*.sh` glob.

The compose stack is a **single shared instance** on fixed ports (`9000`/`9001`/`5000`). `docker-compose.yaml` pins `name: tuner`, so commands issued from a worktree address that same project rather than starting a second, port-colliding stack. If the stack is down, bring it up with `docker compose up -d minio minio-init mlflow` — from any directory.

`tf` reads `.claude/teamflow.json` from the **main worktree**, which must stay on `main`; every `tf` command except `tf setup` stops (exit 2) otherwise. All work happens in separate worktrees. A PR that edits `.claude/teamflow.json` changes the rules its own review runs under only after it merges, because `tf` reads it from `main`. A PR that edits `.github/workflows/gate.yml` or anything it invokes is different: a `pull_request` workflow runs from the PR's own copy and checkout (PR #105's head got a `gate` check while `main` still had the old workflow), so the green `gate` on such a PR was produced by the gate it modified and proves nothing about that change. What `gate.yml` invokes: the workflow file itself; `scripts/write_ci_env.sh`; `docker compose`, which reads the compose file; and `scripts/gate.sh` with everything it runs (the scripts it names, `pytest` and `--cov` reading `pyproject.toml`, the tests under `tests/`). The reviewer must read that change itself, as a checker change under §5, and not rely on the green result.

## 5. Semantic analysis

The gate proves the tests pass. The review exists for what a green gate cannot show. This is Tuner's checklist, items **T-a to T-g** (prefixed so they cannot be confused with teamflow's own a to f).

**What is and is not enforced.** teamflow's reviewer records a verdict only once its *own* checks are accounted for (the skill's "Teams" table): a hard rules, b what the Issue asks, c test integrity, d commits and red/green, e decisions documented, f changes to a checker, plus the gate. In a code review round one agent makes them all; in an audit round they are split over the auditors. Coverage (T-d) and data contracts (T-e) have no counterpart among them. Only an audit round also makes a systematic pass over structure, security, coverage gaps, docs completeness and over-engineering.

Nothing in the plugin reads this page. The checklist reaches a reviewer through `CLAUDE.md`, which every agent loads and whose rules teamflow's check a covers: it says to apply T-a to T-g and to account for each in the verdict (§6). That is an instruction, **not mechanically enforced**: `tf` accepts a verdict that leaves a T-item out. A human or the manager reading a verdict should look for these items by their T-letters. A verdict's "item d" means teamflow's d (commits, red/green) unless written "T-d".

**T-a. Hard rules ([CLAUDE.md](../../CLAUDE.md)).** `import boto3` only inside `src/tuner/core/storage.py` (`CORE-U-046`); no `pickle`, no `torch.save`/`torch.load`, no `.bin` weights; secrets only via the `TUNER_*`/`MLFLOW_*`/`HF_TOKEN` env vars — never in configs, code, logs, or compose; stages stateless and idempotent (delete own output prefix → rewrite → manifest written **last**); exit codes 0 ok / 1 error / 2 config-or-validation / 3 zero-records; no stage branching on a model adapter's name.

**T-b. Spec conformance.** Read the task's **Spec** sections yourself. Every claim on its **Accept** line must trace to a real assertion, not a plausible-looking one. Canonical names — buckets, env vars, config keys, run-ID format ([01 §4](01-architecture.md)) — must be used verbatim, with no invented variants.

*When the PR is not a build task* — a `docs/`, `fix/`, `refactor/` or `chore/` branch, which §10 also brings under this gate — there is no build-plan entry, no **Suite** line and no **Accept** line. Every other item still applies verbatim; this one becomes: **does the change do what its PR body and Issue claim, and does anything it asserts as fact actually hold?** Verify factual claims in prose exactly as you would an assertion in code — run the command, read the spec, check the API response. A document that confidently states something false is this repo's equivalent of wrong behavior, because the docs are what the next agent executes from.

**T-c. Test integrity.** Every case ID on the task's **Suite** line is present, docstring-tagged as the first line ([08 README](08-test-specs/README.md)), and genuinely asserts the specified expectation. No case silently skipped; no case invented outside the spec. Then:

```bash
git diff origin/main...HEAD -- tests/
```

Edits to **pre-existing** tests are the strongest signal that a test was bent to fit the code. Every such edit needs a justification in the PR body, and the honest resolution of a wrong-looking test is a spec question, not an edit. Red/green evidence for new tests is checked here too (§3).

**T-d. Coverage.** ≥90 % branch globally; 100 % on the modules listed in [08 README](08-test-specs/README.md). Every `# pragma: no cover` carries a same-line justification naming the T15 manual check that covers it.

**T-e. Data contracts.** Anything touching a record, manifest, or schema is checked against [02-data-contracts.md](02-data-contracts.md), which wins over code.

**T-f. Commits.** Atomic and Conventional ([09 §2–§3](09-git-workflow.md)); code and its tests in the same commit; nothing committed that `.gitignore` should have caught.

**T-g. Documentation of decisions.** A spec ambiguity resolved during implementation belongs **in the docs**, not in a code comment or a commit message. The precedent is T04's `INF-I-005` footnote in [08 infra.md](08-test-specs/infra.md): the decision, its reasoning, and the task that owns the follow-up.

### Reviewing a checker

This applies to any change that greps, bans, validates or filters — and to changes to the *guidance* about such checks, which are judged by whether they would have caught the most recent defect found in that check's own history.

Running the gate proves nothing about a change *to* the gate. Anything that greps, bans, validates or filters needs its own controls, built by the reviewer — never reused from the implementer, since a check validated only against its author's examples is validated against its author's blind spots. Build true positives covering every form the check exists to catch (including awkward real-world ones), and **negative controls of legitimate code that superficially resembles what is banned** — that is where the defects are. A false positive in a gate blocks every future task and fails loudly on correct work, which is worse than failing open. Extract the pattern from the file under review rather than retyping it, and prove failure propagation by breaking something deliberately rather than by reasoning about shell semantics.

- **When a fix *widens* a check, ask what it now catches that it did not before.** "Does it still catch X, does it still allow Y" only tests properties someone already thought of; a widening fix's characteristic failure is a new false positive nobody was looking for. Recover the previous pattern with `git show origin/main:<file>`, run old and new over the same corpus, and read the difference — the lines the new one matches and the old one did not are the entire risk surface of the change. Prove the corpus is live before trusting the delta: at least one control must match the **old** pattern. A corpus that matches neither yields a clean, plausible, empty delta indistinguishable from "no new risk" — this failure mode looks exactly like success.

## 6. Verdict

The verdict is exactly one `tf pr review` per head per round, made by the reviewer once every check is accounted for, in an audit round after all five auditors have reported (skill, "Review and merge"):

```bash
tf pr review <N> --verdict APPROVE|REQUEST_CHANGES --sha <full head SHA> --body-file - <<'EOF_BODY'
...
EOF_BODY
```

The body carries the gate result as a table (check · result), each finding with its grade, and what was checked and how. It accounts for each item T-a to T-g (§5): checked and how, or not applicable and why. A review that finds nothing still posts, with an explicit statement of what was checked: "looks good" is not a review.

Each finding:

```
**N. [blocker] <one-line claim>**
**Where:** path/to/file.py:123
**Why required:** <which rule or spec section this breaks, and the consequence>
**Suggested fix:** <concrete — not "consider refactoring">; say so if you have not tested it
```

The body begins with three lines, each alone on its line (skill, "Opening of a verdict comment"):

```
Round: code review
Head reviewed: <full head SHA>
**Verdict: APPROVE**
```

The first is `Round: audit` in an audit round, and the third `**Verdict: REQUEST_CHANGES**` when changes are requested. No later line reads exactly like one of the forms of the first or third. No body line starts with `#`; use bold headings.

| Severity | Meaning | Blocks merge |
| :--- | :--- | :--- |
| `blocker` | Hard-rule breach, wrong behavior, or a contract violation | yes |
| `major` | Spec'd case missing, a pre-existing test weakened, coverage gate missed, red/green evidence missing on a testable change | yes |
| `minor` | Clarity, dead code, a comment that misstates what the code does | no |
| `nit` | Style preference | no |

**Findings against documentation use the same ladder**, because the docs here are normative and the next agent executes from them. A doc that states a verifiable falsehood, or prescribes a command that does not work, is a `major`: it will mislead someone who cannot check it. A doc that is merely unclear, incomplete or stale is a `minor`. A documentation `major` blocks the merge; that is intended.

**APPROVE requires zero `blocker` and zero `major`, in an audit round from any auditor, and a green gate.** `minor`/`nit` findings are posted in the comment and not worked on yet; they never hold up a merge on their own. These findings live in the PR, not in Issues. A problem *outside the PR's diff* is filed once by the reviewer as an Issue (in an audit round after merging the auditors' duplicates), labelled per the workflow skill.

`**Where:**` takes a section reference when the finding is not about a line of code — `docs/spec/10-code-review.md §9` is a perfectly good anchor. Links in a review body or PR body are rendered by GitHub, not by a file tree: use a repo-root path or plain inline code, never `../`.

## 7. Merging

How `APPROVE` becomes a merge (auto-merge armed by the verdict, `tf pr merge` as the fallback, exit 4, stacked PRs, a queued merge that stays open) is the skill's "Review and merge". Tuner-specific:

The merge is a merge commit (`--merge`), preserving the feature boundary in history, and `tf pr merge` does not delete the branch. `tf setup --apply` turns on the repository's delete-branch-on-merge setting, so GitHub deletes merged branches (status: §9); **if the setting is ever off**, a merged branch stays on the remote, so delete it by hand (`git push origin --delete <branch>`). Afterwards anyone with a checkout updates with `git switch main && git pull --ff-only`; if that pull is not a fast-forward, something wrote to `main` outside this workflow — stop and report rather than reconciling.

**Never `--admin`, a direct `git push` to `main`, or a self-approval** to get past a blocked merge: `mergeStateStatus: BLOCKED` means the ruleset is doing its job, or was changed; that decision belongs to the repository owner, not to a reviewer. Stop and report.

## 8. Rework loop

**A reviewer's `Suggested fix:` is an argument, not a verified patch.** It was written by someone who had just found a defect, not by someone who then tested the remedy — reviewers do not run their own suggestions, and §1 forbids them from applying one. Adopting the wording verbatim is how a reviewer's blind spot becomes the next commit's defect. That is measured, not hypothetical: it happened twice on `docs/merge-authority`, the branch that added this rule — once producing a claim that was false *in the same direction the same review had just rejected*. Check a suggested fix exactly as a reviewer is required to check a claim in the PR body, then write your own.

On `REQUEST_CHANGES` the implementer addresses every `blocker` and `major` on the same branch, in atomic commits that reference the finding, re-runs `./scripts/gate.sh`, and pushes. The next round is a brand-new reviewer, in an audit round with five brand-new auditors, that repeats the entire gate check and the entire checklist. It is never asked to "just re-check the fix" — a targeted re-check inherits the previous round's blind spots, and in practice each fresh pass finds defects its predecessor missed.

**The manager stops and escalates to the human when the disagreement stops being about defects** (the skill's "Escalate to the human"; the reasoning is Tuner's):

- a round **re-raises a finding already argued** — the implementer explained why it does not hold and the review restates it without new evidence; or
- a review **disputes what the spec requires**, rather than whether the code matches it; or
- **five rounds** have passed on one PR without a merge, whatever the reason (teamflow counts rounds per PR and keeps the same limit).

Those are the signals that a human is needed. A round that finds *new, reproducible* defects on a branch that is otherwise converging — every prior finding verified fixed — is the process working, and it continues. Counting rounds measures how much work remains; it does not measure whether the process is stuck. (This document once capped the loop at two rounds; round 2 of the first PR reviewed under it found three new majors and confirmed all eight of round 1's findings fixed, which falsified the cap.)

When it stops: the PR stays open with every review attached, nothing is merged, and the report to the human says which of the three conditions fired.

**Being the round that would trigger the stop must not change anyone's grading.** A defect suppressed so something can merge is worse than one more rejection. What the last round *should* do is state, for each finding, whether it genuinely blocks or is something the owner could reasonably accept as-is — that is the judgement the escalation needs, and withholding a finding is not a substitute for making it.

## 9. What enforces this

- **The ruleset.** `tf setup --forge github --apply` installs a branch ruleset on `main` that requires both the CI check `gate` and an approving `teamflow/code-review` status on the current head, with no bypass actors, and turns on auto-merge and delete-branch-on-merge. With it, no merge happens without the gate and a verdict on the head, and a push after approval always needs a new review. If it is absent or has been changed, `main` has no server-side protection, and `tf` itself refuses to merge without the `gate` check and an approving verdict: enforcement by the tool and by discipline, not by GitHub. Do not describe the ruleset as in force without checking (`gh api repos/{owner}/{repo}/rulesets`).
- **Ruleset status (the one place it is stated): applied (Issue #103, closed).** On 2026-11-09 the ruleset "teamflow: reviewed and gated" (id 26891363) was active with no bypass actors, requiring `gate` and `teamflow/code-review`, and delete-branch-on-merge and auto-merge were on. Every other page points here; if the setup changes, this is the line to edit.
- **Self-approval and `--admin` are still wrong for any agent to invoke.** Branch protection was once found (PR #4) still configured from the repository's private era, putting an approved PR into `mergeStateStatus: BLOCKED`; the owner removed it. The lesson holds under the new setup: a reviewer that meets `BLOCKED` neither routes around it nor assumes the workflow is broken — it stops and asks the owner.
- **It is a process control, not an access control, and must never be described as though it were.** Every agent authenticates as the same GitHub user and runs as the same OS user. Nothing on GitHub distinguishes reviewer from author, and any agent could set the `teamflow/code-review` status. The separation is real — separate context windows, separate worktrees, a fresh reviewer each round (and fresh auditors in an audit round), a gate that CI re-runs on the exact head, and a verdict trail that stays on the PR — and it has caught defects the implementer would have shipped, but it rests partly on convention. Recorded as a deliberate choice by the repository owner on 2026-08-21, and carried over to the teamflow model.

*What compensates:* CI's `gate` job runs on the head itself; every round is a fresh instance rather than a continuation; and only the reviewer of the round merges, once, after every check is accounted for.

*What does not, stated at full strength:*
- A code review round has one reader. It has no second opinion inside the round and makes none of the audit round's systematic passes (§5). Without a `severity:high` Issue, a PR gets those only if the human asks for an audit.
- The reviewer is spawned by the manager with only the PR number, branch and Issue, and an audit round's auditors are given only those plus the pinned SHA. That keeps the *implementer's* reasoning out of the review — in the old flow the implementer wrote the reviewer's prompt and chose which risks to name, the largest channel undermining independence. The PR body is still a channel, which is why §3 calls it a hint rather than evidence.
- The implementer's and the reviewers' sessions share a machine and a user, so abstaining from each other's working trees and transcripts is a convention, not a boundary.
- Later rounds can see earlier rounds' verdict comments on the PR, so blind spots are correlated across rounds, not independent.
- The PR trail is editable by the same account that merges.
- Nothing stops a determined human or agent with the shared login from merging their own work if no ruleset is in force.

Revisit when a stage begins producing artifacts whose defects are expensive to discover late.

## 10. Scope

Applies to build tasks **T05 onward**, and to any `fix/`, `refactor/`, `docs/` or `chore/` branch. T01–T04 predate the workflow and are not re-reviewed retroactively.

There is deliberately no size-based exemption. A trivial change still goes on a branch, still runs the gate, and still gets a review — the review is simply fast.
