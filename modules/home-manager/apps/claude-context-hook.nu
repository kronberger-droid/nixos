# SessionStart and UserPromptSubmit hook for the context repo (see
# skills/wrap.md). Reads the hook's JSON on stdin and prints additional
# context for the session.
#
# At the start: the session's own id (a wrap records it), the `## Now` of the
# project whose checkout holds the working directory, the open PRs, recent
# branches and worktrees of that checkout, the other projects by name, and
# the recent sessions in this directory that no wrap recorded.
#
# On a prompt: what changed in that `## Now` and those PRs since the session
# last heard of them, looked up every few minutes and silent when nothing did.
#
# A missing repo or a broken file costs the session its context, never its
# start. Only a failed PR lookup is named, so that it cannot pass for "none".

const max_age = 14day
# Sessions below this are a question or two, nothing a wrap would keep.
const min_size = 200kb
const max_listed = 5
const max_prs = 12
const max_branches = 8
# How often a running session looks for changes.
const recheck = 5min
# Claude Code swaps anything past 10,000 characters for a short preview.
const max_chars = 9500

def frontmatter [text: string] {
  let parts = ($text | split row "---\n")
  if ($parts | length) < 3 { return {} }
  try { $parts.1 | from yaml } catch { {} }
}

def now-section [text: string] {
  let after = ($text | split row "\n## Now\n")
  if ($after | length) < 2 { return "" }
  $after.1 | split row "\n## " | first | str trim
}

# The checkout a path names, `~` read as this account's home.
def expand [p: string] {
  $p | str replace -r '^~' $env.HOME | str trim -r -c '/'
}

def contains-dir [dir: string, cwd: string] {
  $cwd == $dir or ($cwd | str starts-with $"($dir)/")
}

def first-prompt [file: path] {
  let rec = (open --raw $file | lines | where ($it | str contains '"type":"user"') | first 1)
  if ($rec | is-empty) { return "" }
  let content = (try { $rec.0 | from json | get message.content } catch { "" })
  let text = if ($content | describe | str starts-with "list") {
    $content | where type? == "text" | get text? | default [] | str join " "
  } else { $content | into string }
  $text | str replace -ar '\s+' ' ' | str substring 0..90
}

# What a running session has been told, one file per session.
def state-dir [] {
  $env.XDG_CACHE_HOME? | default $"($env.HOME)/.cache" | path join claude-context-hook
}

def save-state [session: string, state: record] {
  if $session == "" { return }
  mkdir (state-dir)
  $state | to json | save -f $"(state-dir)/($session).json"
}

# The project's Now as last fetched, null when there is none to read.
def remote-now [repo: path, slug: string] {
  if $slug == "" { return null }
  let r = (^git -C $repo show $"origin/main:projects/($slug).md" | complete)
  if $r.exit_code == 0 { now-section $r.stdout } else { null }
}

# The GitHub repo a checkout's PRs go to: `upstream` in a fork, else `origin`.
# In a fork only this account's PRs matter, in an own repo all of them do.
def pr-target [cwd: string] {
  for remote in [upstream origin] {
    let r = (^git -C $cwd remote get-url $remote | complete)
    if $r.exit_code == 0 {
      let m = ($r.stdout | str trim | parse -r 'github\.com[:/](?P<slug>[^/]+/[^/]+?)(\.git)?$')
      return (if ($m | is-empty) { null } else { {slug: $m.0.slug, mine: ($remote == "upstream")} })
    }
  }
  null
}

# Open PRs as `{number, line}`, or null when the lookup failed.
def open-prs [target: record] {
  let author = (if $target.mine { [--author "@me"] } else { [] })
  let r = (^timeout 5 gh pr list --repo $target.slug --state open --limit 50 --json "number,title,headRefName,isDraft" ...$author | complete)
  if $r.exit_code != 0 { return null }
  try {
    $r.stdout | from json | each {|p|
      let draft = (if $p.isDraft { "draft, " } else { "" })
      {number: $p.number, line: $"- #($p.number) ($p.title) [($draft)($p.headRefName)]"}
    }
  } catch { null }
}

def branches [cwd: string] {
  let r = (^git -C $cwd for-each-ref refs/heads --sort=-committerdate "--format=%(refname:short)%09%(committerdate:unix)%09%(committerdate:relative)%09%(worktreepath)" | complete)
  if $r.exit_code != 0 { return [] }
  let cutoff = ((date now) - $max_age | format date "%s" | into int)
  $r.stdout | lines | split column "\t" name at age tree
  | where name not-in [main master]
  # A checked out branch is listed at any age: someone may be on it.
  | where {|b| ($b.at | into int) > $cutoff or ($b.tree? | default "") != "" }
  | first $max_branches
  | each {|b|
      let tree = (if ($b.tree? | default "") == "" { "" } else { $", checked out in ($b.tree)" })
      $"- ($b.name), last commit ($b.age)($tree)"
    }
}

# Added and dropped lines between two texts, as one list.
def changes [old: list<string>, new: list<string>] {
  let added = ($new | where {|l| $l not-in $old and ($l | str trim) != "" })
  let gone = ($old | where {|l| $l not-in $new and ($l | str trim) != "" }
    | each {|l| if ($l | str length -g) > 120 { $"($l | str substring -g 0..<120)..." } else { $l } })
  [
    ...(if ($added | is-empty) { [] } else { ["New or reworded:" ...$added] })
    ...(if ($gone | is-empty) { [] } else { ["No longer there:" ...$gone] })
  ]
}

def emit [event: string, text: string] {
  let text = (if ($text | str length -g) > $max_chars {
    $"($text | str substring -g 0..<$max_chars)\n[cut here, read the files for the rest]"
  } else { $text })
  {hookSpecificOutput: {hookEventName: $event, additionalContext: $text}} | to json -r
}

def on-prompt [repo: path, session: string] {
  let file = $"(state-dir)/($session).json"
  if $session == "" or not ($file | path exists) { return }
  let state = (try { open $file } catch { return })
  if ((date now) - ($state.checked | into datetime)) < $recheck { return }

  # Fetch and never pull: another session may be writing a wrap in there.
  ^timeout 5 git -C $repo fetch -q origin main | complete | ignore
  let now = (remote-now $repo $state.slug | default $state.now)
  let prs = (if $state.target == null { null } else { open-prs $state.target } | default $state.prs)
  save-state $session ($state | merge {checked: (date now | format date "%+"), now: $now, prs: $prs})

  let now_diff = (changes ($state.now | default "" | lines) ($now | default "" | lines))
  let pr_diff = (changes ($state.prs | default [] | get line) ($prs | default [] | get line))
  if ($now_diff | is-empty) and ($pr_diff | is-empty) { return }
  emit "UserPromptSubmit" ([
    "Changed since this session last heard, by another session or by this one. Where it touches the work at hand, tell Martin."
    ...(if ($pr_diff | is-empty) { [] } else { [$"\nOpen PRs on ($state.target.slug):" ...$pr_diff] })
    ...(if ($now_diff | is-empty) { [] } else { [$"\n## Now of projects/($state.slug).md:" ...$now_diff] })
  ] | str join "\n")
}

def main [repo: path] {
  let input = (try { $in | from json } catch { {} })
  if not ($repo | path exists) { return }

  if $input.hook_event_name? == "UserPromptSubmit" {
    return (on-prompt $repo ($input.session_id? | default ""))
  }

  if ($input.source? | default "startup") == "startup" {
    do -i { ^timeout 5 git -C $repo pull --ff-only -q | complete } | ignore
  }

  let cwd = ($input.cwd? | default $env.PWD)
  let session = ($input.session_id? | default "")

  let projects = (glob $"($repo)/projects/*.md" | each {|f|
    let text = (open --raw $f)
    let fm = (frontmatter $text)
    {
      slug: ($f | path parse | get stem)
      status: ($fm.status? | default "active")
      dirs: ($fm.paths? | default [] | each {|p| expand $p })
      text: $text
    }
  })

  let here = ($projects
    | each {|p|
        let hits = ($p.dirs | where {|d| contains-dir $d $cwd } | each {|d| $d | str length })
        if ($hits | is-empty) { null } else { $p | insert depth ($hits | math max) }
      }
    | sort-by depth -r)

  mut out = [$"context repo: ($repo). This session: ($session)."]

  let slug = (if ($here | is-empty) { "" } else { $here.0.slug })
  if $slug != "" {
    $out = ($out | append $"\nProject `($slug)`, its ## Now from projects/($slug).md:\n\n(now-section $here.0.text)")
  }

  let target = (pr-target $cwd)
  let prs = (if $target == null { null } else { open-prs $target })
  # What follows the Now has to survive the size limit, so it is built apart.
  mut tail = []
  if $target != null {
    let whose = (if $target.mine { "Martin's open PRs" } else { "Open PRs" })
    $tail = ($tail | append (if $prs == null {
      $"\n($whose) on ($target.slug): the lookup failed, so check before relying on it."
    } else if ($prs | is-empty) {
      $"\n($whose) on ($target.slug): none."
    } else {
      let more = (($prs | length) - $max_prs)
      [
        $"\n($whose) on ($target.slug), looked up just now:"
        ...($prs | first $max_prs | get line)
        ...(if $more > 0 { [$"- and ($more) more"] } else { [] })
      ] | str join "\n"
    }))
  }
  let recent = (branches $cwd)
  if ($recent | is-not-empty) {
    $tail = ($tail | append ([$"\nLocal branches with recent work or a worktree:" ...$recent] | str join "\n"))
  }

  # The baseline is what is on the remote, so that a wrap still waiting for
  # its push here does not read as a change.
  do -i {
    save-state $session {
      checked: (date now | format date "%+")
      slug: $slug
      target: $target
      now: (remote-now $repo $slug)
      prs: $prs
    }
    glob $"(state-dir)/*.json" | where {|f| (ls -l $f | first | get modified) < ((date now) - $max_age) } | each {|f| rm $f }
  } | ignore

  let others = ($projects | where status == "active" | get slug | where {|s| $here | where slug == $s | is-empty })
  if ($others | is-not-empty) {
    $tail = ($tail | append $"\nOther active projects: ($others | str join ', ').")
  }

  let tpath = ($input.transcript_path? | default "")
  if $tpath != "" {
    let wrapped = (try {
      open --raw $"($repo)/wrapped.tsv" | lines | skip 1 | each {|l| $l | split row "\t" | first }
    } catch { [] })
    # Sessions from before the repo existed had nowhere to be wrapped to.
    let born = (try {
      ^git -C $repo log --reverse --format=%cI | complete | get stdout | lines | first | into datetime
    } catch { date now })
    let cutoff = ([((date now) - $max_age) $born] | math max)
    let pending = (glob $"($tpath | path dirname)*/*.jsonl"
      | each {|f| ls -l $f | first }
      | where modified > $cutoff and size > $min_size
      | insert id {|r| $r.name | path parse | get stem }
      | where id != $session and id not-in $wrapped
      | sort-by modified -r)
    if ($pending | is-not-empty) {
      let shown = ($pending | first $max_listed
        | each {|r| $"- ($r.modified | format date '%F') ($r.id): (first-prompt $r.name)" })
      let more = (($pending | length) - ($shown | length))
      $tail = ($tail | append ([
        $"\nSessions in this directory from the last 14 days that no wrap recorded:"
        ...$shown
        ...(if $more > 0 { [$"- and ($more) older"] } else { [] })
        "Offer `/wrap catch-up` for them once the user's first request is handled."
      ] | str join "\n"))
    }
  }

  let tail = ($tail | str join "\n")
  let head = ($out | str join "\n")
  let room = ($max_chars - ($tail | str length -g) - 80)
  let head = (if ($head | str length -g) > $room {
    $"($head | str substring -g 0..<$room)\n[cut here, read projects/($slug).md for the rest]"
  } else { $head })
  emit "SessionStart" $"($head)\n($tail)"
}
