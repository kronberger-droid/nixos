---
name: nu-pr-recheck
description: "Recheck a nushell/nushell or nu_scripts PR the user already reviewed: verify each review thread on the new head, resolve the addressed ones, and keep the rest open without commenting again. Use when asked to recheck a PR, to check whether review comments were addressed, or to resolve review threads. Resolving and posting always need a fresh yes."
---

# Nushell PR recheck

A recheck answers one question per review thread: is it addressed on the current head? Addressed threads get resolved. One that isn't stays open, and is reopened if the author resolved it, with no new comment: the open thread already tells the author what's needed, and repeating it badgers them. It all goes out under the user's account, so each verdict rests on a run against the new head, not on the author saying "fixed".

`$N` is the PR number, `$R` the repo (`nushell/nushell` unless the URL says otherwise), `$S=~/.claude/skills/nu-pr-review/scripts`, `$T` the PR's tools dir. The findings format, severity and voice are in `~/.claude/skills/nu-pr-review/references/findings.md`.

## 1. Load what was posted

```sh
ls -d ~/Projects/nushell-review/pr${N}_*; cat ~/Projects/nushell-review/pr${N}_*/README.md
nu -n $S/gh_review.nu threads --repo $R --pr $N --full
gh pr checks $N --repo $R
```

The README gives the review ids, the dropped findings and what to rerun, and `$T` holds the probe script (`probe.nu`, or `probe.sh` in older dirs) and the earlier findings files. `threads` marks the commits after the user's latest review as NEW, or says the branch was force-pushed, which makes the whole diff new.

Done when you have every review thread (first-comment id, who started it, title, severity, resolved or open, the author's reply) and the commits since the last review. Every thread is in scope, Copilot's and other reviewers' included: the user resolves those too once they're fixed.

## 2. Start code-review and the build

When the head is still the one the last review or recheck checked (the README names it, and `threads` shows no NEW commits), those runs still hold: skip this step, and judge only what changed in the threads since (author replies, threads the author resolved). Otherwise, in one message:

- invoke the `code-review` skill (`skill: code-review`, `args: high <PR URL>`, neither `--comment` nor `--fix`) for a fresh look at them;
- run `nu -n $S/pr_worktree.nu $N $R` with `run_in_background`. It moves the worktree to the head and builds it, or creates it; exit 3 means local changes: ask the user.

## 3. Give every thread a verdict

Rerun the probe script on the new binary. Add a `recheck.nu` beside it, in the shape of the review skill's `probe.nu` with its jail, for what the fixes need that it doesn't cover: the fix's side effects and the code paths the author touched. Run `cargo test` or clippy only for what `gh pr checks` doesn't already show green on this head.

A thread is **addressed** when one of these holds:

- the probe, a test or clippy on the new head shows the fix;
- the author defers it to a follow-up the thread allowed ("fine as a follow-up") or the user agreed to;
- the author kept the behavior with a reason the user would accept.

Otherwise it is **not addressed**: the probe still shows the problem, the fix leaves a case, or the reply says "fixed" and the code says otherwise. A thread the author resolved without fixing it counts as not addressed.

A thread that isn't addressed is a `keep`, whether the fix is missing, partial, or nothing changed since the user's last comment. A question or pushback from the author goes in the report for the user to answer.

When code-review reports back, probe its candidates and dedupe them against every thread, resolved ones included, and against the dropped findings in the README. A problem the new commits introduced that no thread covers becomes a new line finding.

Then the **simplification pass** on the PR diff: read it once more and look for code in it that can go: checks an earlier one already makes or whose downstream error is acceptable, over-general functions, one-time-use helpers, redundant or low-value tests. Finding none is a fine result. Dedupe against the threads and the README, then sort the rest by the bar in `findings.md` ("Simplifications") and prove those that clear it with the trial patch from the review skill's step 3. On an unchanged head every one is reported only: a PR with no new commits gets no new threads.

Done when every thread has a verdict backed by a run or a diff read, and every file in the diff has had the simplification pass.

## 4. Write and preview the recheck file

Load the `github-voice` skill (review kind), then write `$T/recheck_findings.json` from `findings.md` alone, which is the complete format:

- a `resolve` entry per addressed thread, its `why` naming the evidence ("`recheck.nu` on 0b3de87c9: `exit 3` under `NU_BACKTRACE=1` now exits 3");
- a `keep` entry per thread that isn't addressed, its `why` naming what's still missing on the new head;
- a line finding per new problem the new commits introduced and per simplification that cleared the bar;
- `summary` (only with findings): how many threads are fixed and resolved, then what's left. `footer`: "I used Claude to check this on <short sha>." and what was run.

```sh
nu -n $S/gh_review.nu plan $T/recheck_findings.json --out $T/plan
```

It runs the checks, sends nothing, and writes `plan/preview.html` and `plan/plan.json`. Done when it prints `ok:` and the preview reads right: each resolve with its evidence, each kept thread marked "stays open" or "will unresolve" with what's missing, and new threads only for new points.

## 5. Act

Never act on the strength of the original request, even one that said "resolve them" or "comment on what isn't addressed" (met by keeping those threads open; comment again on one only when the user names it after seeing the verdicts). Resolving, reopening and posting are outward-facing and visible to the author and the other reviewers. Give the user the preview path, the verdict list and the reported simplifications, then ask, naming the exact action: "resolve N threads and reopen M now, and put K new threads in one pending review on `$R#$N`, pinned to `<short sha>`, for you to submit". Act only after a yes to that question. A yes covers that one run, not a later one on a new head.

Rerun `plan`, then make each call in `plan/plan.json`, in order, as the tool `mcp__<server>__<tool>` with its `args` (`github-nushell` for `nushell/*`). New threads go into one pending review with an overview naming each; resolving the `resolve` list and reopening kept threads go out at once. The review waits for the user to submit it. With no new threads the plan has no review at all. Done when every call has succeeded.

## 6. Record and report

Add a "Recheck on <sha> (<date>)" section to `$T/README.md` naming `recheck.nu` and `recheck_findings.json`, with the threads resolved, each open thread with what's missing, the reported simplifications, and the review id if there is one. That file is the record, nothing goes to memory.

Tell the user: resolved N of M, each thread left open (and which were reopened) with a one-line reason and its link, any author question waiting on them, the review link if there is one, CI state on the head, anything checked only by reading the code, and each reported simplification as `file:line` and what it removes.

The skill's output is resolves, reopened threads and new threads for new points, once confirmed, and the local notes. Replies, commits, pushes, issues and PRs are outside it.
