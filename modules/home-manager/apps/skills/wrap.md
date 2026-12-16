---
name: wrap
description: Record a session in the context repo, Martin's project state and decision log. Use when he says wrap, wrap up or "write that down", when a session ends with a decision or a changed project state, and when the session-start context lists unwrapped sessions to catch up on.
argument-hint: "[catch-up]"
---

# Wrap

The context repo is `~/Projects/markdown/context`, a clone of
`kronberger-droid/context`. Martin reads it to see where things stand,
and the session-start hook hands the matching project's `## Now` to every
new session. A wrap keeps both true.

## The repo

```
projects/<slug>.md   one per project
reference/<topic>.md research, reviews, plans and triage worth rereading
archive/             session logs and notes whose content moved into a project
wrapped.tsv          one line per recorded session
```

A project file:

```markdown
---
paths: [~/Projects/rust/reedline]
status: active
---

# reedline

## Now

- Where it stands, one item per line.
- Merge order: #1240 before #1243, which is based on it.
- Taken: the resize fix, by the session on branch `fix/resize`.
- Next: the one step that comes after this.

## Log

### 2026-12-08: frame painter v2 behind a switch
- **Decision**: what was decided. Why: the reason.
- **Learned**: the non-obvious fact, and where it bit.
```

- `paths` are the checkouts the project lives in, `~`-relative. The hook
  matches the session's working directory against them, so a project with
  no checkout has `paths: []`.
- `status` is `active`, `paused` or `done`.
- **Now is rewritten, never appended to.** It describes the present only.
  Whatever stops being true leaves it; history lives in the log.
- **Now holds at most 350 words**, since every new session is handed all of
  it, and `context-push` refuses one that grew past that. One item per
  line, a sentence or two each. Every piece of work a session has taken
  gets its own line, so the next session finds it at a glance. Reasons go
  to the log, instructions to the repo's docs or `CLAUDE.md`.
- **Now holds what no tool can look up.** The start hook lists open PRs,
  recent branches and worktrees live. Now names one only for what git does
  not say: its merge order, what it waits on, who is on it.
- **Log entries are newest first**, one `###` heading per session with the
  date and a short title. An entry holds decisions with their reasons and
  learnings that a later session would otherwise rediscover. What git or
  the PR already records stays out.
- **A replaced entry says so itself**, since a search may land on it alone.
  Put `**Superseded <date>**:` with the new fact in a few words at the start
  of the old bullet, ahead of its `**Decision**` or `**Learned**`, and leave
  the rest as written. `<date>` is the log entry that holds now; when that
  one is replaced too, update the older marks to the newest. A fact that an
  open PR will change is marked once the PR is merged.
- Durable material too long for a log entry goes to `reference/`, linked
  from the log.

## Steps

1. **Pull.** `git -C ~/Projects/markdown/context pull --ff-only`.
   A failed pull is reported, and the wrap stops.
2. **Gather.** For a normal wrap, the session itself is the source. For
   `catch-up`, the sessions the start hook listed: read each transcript
   through a subagent that returns decisions, learnings and state changes
   with dates, never the transcript text. Done when every session to record
   has been read.
3. **Pick the project.** The one whose `paths` hold the working directory,
   else the one the work was about. A session spanning projects gets an
   entry in each. Work that fits no project starts a new file only when it
   will continue; a one-off goes into the log of the nearest project or
   nowhere.
4. **Draft the change.** The rewritten `## Now` and the new log entry,
   following the rules above. Check `Now` against the checkout: branch,
   last commit, open PRs (`gh pr list --author @me` in the repo). Count it,
   and cut until it fits the cap:
   `sed -n '/^## Now$/,/^## Log$/p' projects/<slug>.md | wc -w`.
   Then search the log for what the new entry corrects or reverses, and mark
   each hit as superseded.
5. **Check the diff.** Read `git diff` yourself, since nobody else does
   before it is pushed. No secrets or personal data. Every claim is something
   this session saw or Martin said; the rest is marked as unconfirmed. Only
   what he decided is a **Decision**. Changes in the checkout that this wrap
   did not make stay out of the commit and get a mention.
6. **Record.** Without asking: append `<session-id>\t<date>\t<project>\t<hostname>`
   to `wrapped.tsv` for every session recorded (and for a listed session
   Martin says to skip, with project `-`), commit with the `commit-writer`
   skill, and push with `context-push`, the one push that runs without a
   permission prompt, as a bare command. A rejected push is pulled with
   `--rebase` once and pushed again; a second failure is reported and
   left committed. When `context-push` refuses a `## Now` over the cap,
   shorten it, amend the commit and push again.
7. **Report.** Two or three lines: the commit, what changed in `Now`, what
   went into the log. A correction from Martin is a follow-up commit, pushed
   the same way.

Done when the push has landed, or the commit stands with the failure
reported.
