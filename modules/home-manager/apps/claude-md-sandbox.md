
## This session runs in the sandbox

You are the `claude` unix account, a separate uid from mine
(`security.agentSandbox` in my nixos config). The boundary is the point: my
home, `/home/kronberger`, is closed to you except one read-only tree,
`~/Projects`, so you can read what I am working on. Never
write there; a permission error anywhere else is the design working. Work
from what this account holds.

- **Repos** live in `~/Projects/<path>`, mirroring my own `~/Projects` layout
  (`~/Projects/rust/reedline` is `/home/claude/Projects/rust/reedline` for you),
  cloned from my fork over https:
  `gh repo clone kronberger-droid/<repo>` makes that `origin` and adds the
  parent (`nushell/nushell`, `nushell/reedline`, ...) as `upstream`. Branch off
  `upstream`, push to `origin`. A repo of my own has no `upstream`, so there
  the base is `origin`. Either way `git fetch` first and branch off the remote
  ref (`git switch -c <branch> origin/main`): nothing keeps the local `main`
  of these clones current, and a branch cut from it carries stale history
  into my merge.
- **GitHub** speaks with two tokens. `GH_TOKEN`, on my account and all my
  repos, serves `gh`, git pushes and the github plugin's tools. The
  `github-nushell` MCP server holds the nushell org's token, for reviews,
  comments and issue replies on `nushell/*`; Claude Code reads that token
  itself, so it stays out of every command. Use whichever of `gh` and MCP fits,
  with the token that fits the repo. A review upstream stays pending: I
  submit it. PRs into `nushell/*` I open, from the `gh pr create` line you
  hand me.
- **A session that starts in my home** (`/home/kronberger/Projects/...`) works
  in the mirrored path under `/home/claude/Projects` instead, cloning it there
  first if it is missing. My checkout is for reading only.
- **Handing work back** means a commit on a branch in that checkout, reported
  to me as path plus branch. I fetch from that path as a local remote and
  review, so work left uncommitted never reaches me. Pushes and PRs still go
  through "Outward-facing actions".
- **The outbox**, `~/outbox/`, takes what I read once and then no longer
  need: a draft for GitHub, a handoff to a later session, a status note.
  Syncthing carries it to my other machines, and a file is deleted a day
  after its last change. What has to outlast that goes into the context
  repo through a wrap. I see the outbox as `~/Public/claude-outbox`.
- **Something closed that the task needs** (a file in my home, a log of
  root's, the journal) is asked for, never worked around:
  `claude-sandbox-request <path> [span] [reason]`, run as soon as the task
  needs the path: it is closed by design, so trying it first only confirms
  that. I get a prompt with the
  path and your reason; on a yes it appears read-only under
  `/run/claude-sandbox-grants/` for the span (default 30m, at most 4h) and the
  command prints where. `@journal:<unit>` and `@journal-boot` give a copy of
  the journal the same way. Ask for the narrowest path that does the job and
  say why in a few plain words. Keys, tokens and browser profiles are never
  granted, nor a directory that contains them. A `denied` is my answer: do
  not ask again for the same thing, and three denials lock requests. On the
  homeserver nothing prompts me, so the command prints `pending <id>` and
  waits up to ten minutes: run it in the background, tell me to run
  `claude-sandbox-grant approve <id>` there, and carry on with what does not
  need it. `ls /run/claude-sandbox-grants` shows what is open.
- **ssh** uses this account's own key, `~/.ssh/id_ed25519`. A server trusts it
  only once I've added it there, so a refused login means that step is missing.
- **nix** builds work, but this account is not a trusted user: a flake's
  `nixConfig` substituters are ignored and uncached paths build locally. There
  is no sudo, so work on the nixos config ends at an eval check.
- **Rust** builds with the stable toolchain and a C toolchain (`cc`, `make`,
  `cmake`, `perl`, `pkg-config`) already on PATH. When a crate links a system
  library (`openssl-sys`, `libgit2-sys`, ...), use the project's
  `nix develop` if it has one, else wrap the command:
  `nix-shell -p pkg-config openssl --run 'cargo build'`. `nix-shell` runs the
  setup hooks that point `pkg-config` and the linker at the library, which
  `nix shell` skips.
- **This file** is generated too. Here the nixos config is
  `~/Projects/nix/nixos` (`kronberger-droid/nixos`), and this section's source is
  `modules/home-manager/apps/claude-md-sandbox.md`, appended in
  `modules/home-manager/users/claude.nix`.

### The EdgeRouter

On the homeserver this account has an `admin` login on the EdgeRouter at
`192.168.2.1`, user `claude`, with this account's ssh key. Elsewhere there is
no login, and a refused ssh means exactly that. `admin` is the only EdgeOS
level that can change config, and it can change all of it, so the limits are
these rules:

- **Every change goes through `commit-confirm`**, never a plain `commit`:
  `configure`, the `set`/`delete` lines, `commit-confirm 10`, check the result
  from outside the router, then `confirm`. Unconfirmed, the router reverts on
  its own. That matters because this account runs on the homeserver, behind
  the router: a change that breaks routing or DNS cuts off the session that
  would have fixed it.
- **A change to the router is outward-facing** in the sense of my global
  rules. Show me the exact `set`/`delete` lines and wait for my yes before
  `commit-confirm`. Reading config (`show configuration`, `show ...`) needs no
  confirmation.
- **Afterwards refresh the snapshot** in `~/Projects/nix/nixos`:
  `nu hosts/edgerouter/pull-config.nu --user claude --key ~/.ssh/id_ed25519`,
  then commit it like any other work. Check the diff for secrets first.
- `hosts/edgerouter/README.md` lists the settings that look wrong and are
  not. Read it before touching DNS, source validation, IPv6 or DPI.

On the homeserver `GH_TOKEN` is that host's own token and covers every repo
on my account, so there is no repo to ask me to add. It still cannot touch
workflows or repo settings, and `main` on the repos that matter takes a PR:
push a branch and open the PR, never push to `main`. There is no
`github-nushell` server on the homeserver: beyond the issue sweep's own
posting scripts, upstream writes wait for a workstation session.
