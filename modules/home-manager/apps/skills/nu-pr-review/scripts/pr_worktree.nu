#!/usr/bin/env -S nu -n
# Check out a PR's head in its own worktree and build it, seeding target/debug from main's build first.
# usage: nu -n pr_worktree.nu N [nushell/nushell|nushell/nu_scripts]
# Stops without touching anything when the worktree has local changes (exit 3).
# The worktree goes in the clone's own .claude/worktrees/, where Claude Code keeps its worktrees.
# PR_WORKTREE_ROOT moves it elsewhere. A missing clone is made from upstream first.

const JAIL = path self pr_jail.sh

def main [n: int, repo: string = "nushell/nushell"] {
    let src = match $repo {
        "nushell/nushell" => ($env.HOME | path join Projects rust nushell)
        "nushell/nu_scripts" => ($env.HOME | path join Projects rust nu_scripts)
        _ => {
            print -e $"unknown repo ($repo)"
            exit 2
        }
    }
    let root = $env.PR_WORKTREE_ROOT? | default ($src | path join .claude worktrees)
    let branch = $"pr_($n)"
    let wt = $root | path join $branch

    # The clone's remotes are the user's: origin is the fork, upstream is where PRs live.
    if not ($src | path exists) {
        ^git clone -q $"https://github.com/($repo).git" $src
        ^git -C $src remote rename origin upstream
    }
    # Keep the worktrees out of the clone's `git status` without touching its tracked .gitignore.
    let exclude = ^git -C $src rev-parse --path-format=absolute --git-path info/exclude | str trim
    let excluded = if ($exclude | path exists) { open --raw $exclude | decode utf-8 | lines } else { [] }
    if ".claude/worktrees/" not-in $excluded {
        mkdir ($exclude | path dirname)
        ".claude/worktrees/\n" | save --append $exclude
    }

    if ($wt | path exists) {
        let status = ^git -C $wt status --short | str trim --right
        if ($status | is-not-empty) {
            print $status
            print -e $"STOP: ($wt) has local changes; ask the user before moving it"
            exit 3
        }
    }
    # origin is the user's fork; PRs live on upstream. A named ref, not FETCH_HEAD: code-review's fork
    # fetches in the same repo at the same time and would overwrite FETCH_HEAD between two commands.
    # --no-prune: with the user's fetch.prune=true, a refetch deletes the ref it was asked to update.
    let head_ref = $"refs/pr-heads/($n)"
    ^git -C $src fetch -q --no-prune upstream $"+refs/pull/($n)/head:($head_ref)"
    if ($wt | path exists) {
        ^git -C $wt checkout -q -B $branch $head_ref
    } else {
        ^git -C $src worktree prune
        ^git -C $src branch -f $branch $head_ref
        ^git -C $src worktree add -q $wt $branch
    }
    print $"worktree: ($wt) at (^git -C $wt log -1 '--format=%h %s' | str trim)"

    # The nu running this script is the installed one, a nightly of upstream main (flake input
    # nushell). Its commit_hash is nushell/nightly's version bump, thus not in this clone.
    let main_sha = ^git -C $src rev-parse --short=9 upstream/main | str trim
    let v = version
    print $"before: ($nu.current-exe) ($v.version), upstream main is ($main_sha)"
    if $repo != "nushell/nushell" { return }

    let target = $wt | path join target
    if not ($target | path exists) {
        # Seeding from main's debug dir cuts the build to a few minutes: PRs branch from main, so most of
        # its artifacts match. cp --reflink=auto is a copy-on-write clone on btrfs or xfs and a plain,
        # slower copy elsewhere (ext4). Never seed from a worktree's target. Cargo never prunes deps, so a
        # clone inherits every generation that worktree ever built, and a branch with its own rustflags
        # misses the cache for every crate (850K deps entries, a 32-minute rebuild, 143 GB held by three
        # PR targets).
        let seed = $src | path join target debug
        print $"disk: (^df -h --output=avail $env.HOME | lines | last | str trim) free \(a seeded build adds about 4 GB\)"
        if ($seed | path exists) {
            mkdir $target
            # GNU cp: nushell's own has no --reflink.
            ^cp --reflink=auto -R $seed ($target | path join debug)
            print $"seeded target/debug from ($seed)"
        } else {
            print "main has no debug build to seed from: this is a cold build"
        }
    }
    mkdir $target
    let log = $target | path join pr_build.log
    # The build runs the PR: build.rs, proc macros. In the jail, and offline once the crates are fetched.
    # The worktree builds into its own target, whatever CARGO_TARGET_DIR the caller has.
    let built = do {
        cd $wt
        hide-env -i CARGO_TARGET_DIR
        try { ^$JAIL --net cargo fetch o+e> $log } catch { }
        try { ^$JAIL cargo build --offline o+e>> $log; true } catch { false }
    }
    let lines = open --raw $log | decode utf-8 | lines
    if not $built {
        print ($lines | last 40 | str join "\n")
        print -e $"build failed: full log in ($log)"
        exit 1
    }
    print ($lines | last)
    # Not `version | get commit_hash`: build.rs doesn't rerun on an incremental build, so it can name an older head.
    print $"branch: ($target | path join debug nu)"
}
