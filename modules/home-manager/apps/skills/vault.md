---
name: vault
description: Read, search, and write durable notes in the Obsidian vault. Use as dynamic context and memory.
when_to_use: >-
  When working with Obsidian vault notes — reading context, searching for related notes,
  writing decisions, learnings, research or review notes. Also use proactively before non-trivial
  tasks to check active projects and preferences.
argument-hint: <action> [query-or-path]
user-invocable: true
allowed-tools: Read Write Edit Grep Glob Agent
---

# Obsidian Vault — Context & Memory

The vault is at `~/Documents/notes/general-vault/`.

## Actions

Determine the action from `$ARGUMENTS` or infer from context:

### `read <path>`
Read a note at the given path (relative to vault root).
- Use the Read tool on `~/Documents/notes/general-vault/<path>`
- If the note contains `[[wikilinks]]`, offer to follow them

### `search <query>`
Search the vault for notes matching a query.
- Use Grep to search note contents: `pattern: "<query>", path: "~/Documents/notes/general-vault/"`
- Use Glob to find notes by filename: `pattern: "**/*<query>*.md", path: "~/Documents/notes/general-vault/"`
- Combine both approaches for thorough results
- Show results with brief context (matching lines or frontmatter)

### `write <path>`
Write or update a note at the given path (relative to vault root).
- Use Write (new note) or Edit (existing note) on `~/Documents/notes/general-vault/<path>`
- Always include YAML frontmatter with `type`, `status`, `tags` fields
- Follow vault conventions (see below)

### `links <path>`
Follow wikilinks from a note to build context chains.
- Read the note, extract all `[[wikilinks]]`
- Use Glob to find the linked notes: `pattern: "**/<link-name>.md"`
- Read and summarize linked notes

### `context`
Load active project context (no arguments needed).
- Read `_context/active-projects.md`
- Read `_context/preferences.md`
- Summarize current priorities

### No action specified
If `$ARGUMENTS` is empty or unclear, ask what the user wants to do.

## When to use proactively

Even without being asked, use this skill:
- **Before non-trivial tasks**: load `_context/active-projects.md` for current priorities
- **When working on a topic**: search for related notes in the vault
- **When you need preferences**: read `_context/preferences.md`

## What to write

The vault holds **durable** notes: worth opening at any later time, whatever
became of the task that produced them. The test before every write: would this
still be worth reading once the PR is merged or the task is closed?

- **A decision**: append to `_context/claude/decisions.md`
- **Something non-obvious learned**: append to `_context/claude/learnings.md`
- **Research or a review** worth returning to: `_context/claude/research-<topic>.md`, `_context/claude/review-<topic>.md`
- **A session log**, `_context/claude/session-YYYY-MM-DD-topic.md` with frontmatter `type: session-log`: only for a session whose decisions or project state later work depends on, and holding those, since git already records what was done. Whether a session qualifies is your call.

Everything with an end date goes to the outbox, `~/outbox/`: drafts for
GitHub, a handoff to a later session, status. When you pick a handoff up, move
what is durable in it into the notes above.

## Vault conventions

- Notes use YAML frontmatter with `type`, `status`, `tags` fields
- Links use `[[wikilinks]]`
- Tags use `#tag` and `#parent/child` format
- Formulas use **Typst syntax**: inline `$...$`, display `$$...$$`
- Graphs use ` ```lilaq ... ``` ` code blocks
- The `_context/` folder is the shared interface between user and Claude
- The `_context/claude/` subfolder is where Claude writes — user reviews in Obsidian
