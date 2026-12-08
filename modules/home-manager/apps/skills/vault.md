---
name: vault
description: Read, search and write notes in Martin's Obsidian vault, his own notes on coursework, physics and personal projects. Use when he points at a vault note, asks what his notes say on a topic, or asks for a note written there.
argument-hint: <action> [query-or-path]
allowed-tools: Read Write Edit Grep Glob Agent
---

# Obsidian vault

The vault at `~/Documents/notes/general-vault/` holds Martin's own notes.
Project state, decisions and what agents learned live in the context
repo instead, which the `wrap` skill writes. The vault's `_context/claude/`
folder is the old home of that material and is read-only history now.

## Actions

Take the action from `$ARGUMENTS`, or infer it from the request:

- **`read <path>`**: Read the note (path relative to the vault root) and
  offer to follow its `[[wikilinks]]`.
- **`search <query>`**: Grep note contents and Glob filenames
  (`**/*<query>*.md`) under the vault root, and show each hit with its
  matching line or frontmatter.
- **`links <path>`**: Read the note, find each `[[wikilink]]` target with
  Glob (`**/<link-name>.md`), and summarise the linked notes.
- **`write <path>`**: Only when Martin asks for a note. Write or Edit the
  file following the conventions below.

## Conventions

- YAML frontmatter with `type`, `status` and `tags`.
- Links are `[[wikilinks]]`; tags are `#tag` and `#parent/child`.
- Formulas use **Typst** syntax, inline `$...$` and display `$$...$$`;
  the `typst` skill has the details. Plots are ` ```lilaq ` code blocks.
