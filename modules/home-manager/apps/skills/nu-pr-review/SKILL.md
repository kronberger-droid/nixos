---
name: nu-pr-review
description: "Review a nushell/nushell or nu_scripts PR and post each finding as its own review thread, verified on a built branch binary. Use when asked to review a PR, to post /code-review findings on a PR, or for \"a review comment for each finding\". A PR the user already reviewed goes to nu-pr-recheck. Posting always needs a fresh yes."
---

# Nushell PR review

The review goes out under the user's GitHub account, so every finding has to be one the user would stand behind: run on a real binary, not already raised on the PR, and written in the voice of the `github-voice` skill.

`$N` is the PR number, `$R` the repo (`nushell/nushell` unless the URL says otherwise), `$S` this skill's `scripts/` dir, `$T` the PR's tools dir `~/Projects/nushell-review/pr${N}_<slug>/` (outside every repo, so nothing gets committed). The helper scripts are nushell: `nu -n <file>`, where `-n` skips the user's config.

## 1. Read the PR

```sh
gh pr view $N --repo $R --json title,body,author,headRefOid,files,statusCheckRollup; gh pr diff $N --repo $R
nu -n $S/gh_review.nu threads --repo $R --pr $N --full
```

Done when you can say: the head sha, what the PR claims to fix (and the issue it closes), which CI jobs ran (a first-time contributor's PR often ran only triage, so clippy and tests are unchecked), and every point already raised, by whom, and whether the user called it settled ("fine leaving", "it's probably ok"). Copilot's review counts as raised.

- A review of the user's already on the PR makes this a recheck: switch to `nu-pr-recheck`.
- "Depends on <sha>", or another PR's commits in the diff, means it's stacked: `gh pr list --repo $R --author <author> --state all` and match commit titles. Findings in the other PR's commits belong to that PR.

## 2. Start code-review and the build

Both run in the background while you do step 3. In one message:

- Invoke the `code-review` skill: `skill: code-review`, `args: <PR URL>`, with neither `--comment` nor `--fix`. It runs on every review, even when step 1 already points at the answer, unless it ran on this PR earlier in this conversation.
- Run `nu -n $S/pr_worktree.nu $N $R` with `run_in_background`: it checks the head out in `<clone>/.claude/worktrees/pr_$N` (`~/Projects/rust/nushell` or `~/Projects/rust/nu_scripts`), builds it on a cloned target (nu_scripts needs no build), and prints the branch binary and the "before" one, the installed `nu` (a nightly of upstream main), with its version next to the commit of main's. Call both by full path: a bare `nu` is the installed nightly, not the branch. Exit 3 means the worktree has local changes: ask the user.

The worktree is for reading and probing: no commits, nothing pushed.

## 3. Find and verify

Read the diff against what step 1 says the PR is for. `code-review` reads only code, so it misses scope gaps (fixes `def` but not `alias`), missing tests for the stated fix, missing `examples()` entries, and release notes that skip a behavior change. Add its findings when it reports back.

Write `$T/probe.nu`, a one-line usage comment on top, that runs each candidate on both binaries:

```nu
#!/usr/bin/env -S nu -n
# Probe <what> on main (installed nu) vs PR #N. usage: nu -n probe.nu [branch_nu]
const JAIL = "~/.claude/skills/nu-pr-review/scripts/pr_jail.sh" | path expand
def main [branch: string = "~/Projects/rust/nushell/.claude/worktrees/pr_N/target/debug/nu"] {
    let bins = [[name bin]; [main $nu.current-exe] [branch ($branch | path expand)]]
    for c in [
        "'a-b' | split column '-' col col | to nuon"
    ] {
        print $"== ($c)"
        for b in $bins {
            let r = with-env {NO_COLOR: "1"} { ^$JAIL $b.bin -n -c $c o+e>| complete }
            print $"-- ($b.name):" ($r.stdout | str trim --right)
        }
    }
}
```

Where CI hasn't run clippy or the tests on this head, run them in the worktree, scoped to the touched crates. Anything that compiles or runs the PR goes through `$S/pr_jail.sh`: it is a stranger's code, and the jail takes the ssh key, the logins, the token variables and the network away from it. That includes the built `target/debug/nu` when probing.

```sh
$S/pr_jail.sh cargo clippy -p <crate> --profile ci --all-targets --offline -- -D warnings -D clippy::unwrap_used -D clippy::unchecked_time_subtraction
$S/pr_jail.sh cargo test -p <crate> --offline --test tests -- <filter>
cargo fmt --all --check && typos <changed files>
```

A probe that needs the network takes `pr_jail.sh --net`, which still hides the credentials.

Then the **simplification pass**: read the diff once more at the head you verified on and look for code in it that can go: checks an earlier one already makes or whose downstream error is acceptable, over-general functions, one-time-use helpers, redundant or low-value tests. Finding none is a fine result. What it turns up are candidates like the rest, minus any a thread already raises. The bar in `references/findings.md` ("Simplifications") decides which go on the PR.

Every candidate ends in one state:

- **verified**: the probe, clippy or a test shows it on the branch binary. Its output goes into the thread. A simplification is verified by the trial patch below.
- **read-only**: it can't run here (Windows-only, needs a network service). It can still be posted, saying it comes from reading the code.
- **reported**: a simplification under the bar. It goes in the report to the user and stays off the PR.
- **dropped**: the probe shows no bug, or it's already raised, settled by the user, pre-existing on main and outside the PR's scope, or documented behavior.

A trial patch that proves a suggested fix is worth its build for a high or medium whose fix isn't obvious; revert it with `git checkout -- .` and rebuild before probing again. A low gets its suggestion from reading, except a simplification: apply every one that clears the bar as one trial patch, build, and run fmt, clippy and the touched crates' tests as above. Drop any that breaks them, then revert and rebuild.

Done when every candidate has a state, every file in the diff has had the simplification pass, and the dropped and reported ones are listed with reasons in `$T/README.md` so a recheck doesn't raise them.

## 4. Write and preview the findings

Load the `github-voice` skill (review kind), then write `$T/findings.json` from `references/findings.md`: it is the complete format, severity rubric and voice. Pin `sha` to the full head sha you verified on.

```sh
nu -n $S/gh_review.nu plan $T/findings.json --out $T/plan
```

It sends nothing, writes `plan/preview.html` (the review as GitHub will render it) and `plan/plan.json` (the MCP calls that will post it), and lists any problems: a moved head means re-verify on the new head; a line outside the diff hunks comes with the commentable ranges, so move the finding to a changed line it's about or make it `"subject": "file"`. Done when it prints `ok:` and the preview reads right.

## 5. Post, or hand over

Never post on the strength of the original request, even one that said "post" or "leave a comment for each finding". Posting is outward-facing: the review stays pending, seen only by the user until they submit it, but on `nushell/*` it carries their maintainer weight once they do. Give the user the `preview.html` path the findings, numbered with severities, and the reported simplifications, then ask, naming the exact action: "post one pending review with N threads on `$R#$N`, pinned to `<short sha>`, for you to submit". Post only after a yes to that question. A yes covers that one post, not a later one on a new head.

Rerun `plan` first, so the calls are made against the head as it is now. Then make each call in `plan/plan.json`, in order, as the tool `mcp__<server>__<tool>` with its `args`: `server` is `github-nushell` for `nushell/*`, whose token is the org's. The first call creates the pending review with the "Review overview" body; each `add_comment_to_pending_review` adds one finding's thread to it. Submitting is the user's step, on GitHub. A call that fails leaves the pending review standing: GitHub holds one per user per PR, so fix the cause and continue from the failed call rather than starting over. Done when every call has succeeded.

## 6. Record and report

Append to `$T/README.md`: the review id, head sha, files, counts, one line per finding, what was dropped and why, the worktree state, and what a recheck should rerun. That file is the record, nothing goes to memory.

Tell the user: the review link to submit from, the head sha, counts by severity, what was built and run (and what's from reading the code only), each dropped finding in one line, and each reported simplification as `file:line` and what it removes (or that the pass found none).

The skill's output is the pending review, once confirmed, and the local notes. Commits, pushes, issues and PRs are outside it.
