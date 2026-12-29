#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The Claude Code sessions that want attention: a yellow dot when one waits for
# me, a red one when one failed, and in the tooltip which and why. With
# neither there is no text, which hides the item.
#
# The list is written by the sandbox account (apps/session-status.nu), so it is
# data from the other side of the boundary: it is only ever shown, as plain
# text and cut to length.

const SESSIONS = "@sessions@"
# See system/security/agent-sandbox-grants.nix. Root writes this one.
const GRANTS = "/run/claude-sandbox-grant-state"
const NOTIFY_SEND = "@libnotify@/bin/notify-send"
const NEEDS = "@needs@"
const FAILED = "@failed@"

# Older than this, the writer is gone and the list says nothing.
const STALE = 90sec

def clean [max: int]: any -> string {
  let s = ($in | into string | str replace -ar '[\p{C}\s]+' ' ' | str trim)
  if ($s | str length -g) > $max { ($s | str substring -g 0..<$max) + "…" } else { $s }
}

def sessions []: nothing -> list {
  try {
    # Not a link or a pipe, which could lead or hang this elsewhere.
    let f = (ls -lD $SESSIONS | get 0)
    if $f.type != "file" or $f.size > 64kb or $f.modified < (date now) - $STALE { return [] }
    open --raw $SESSIONS | from json
    | each {|s| {name: ($s.name | clean 40), state: $s.state, what: ($s.what | clean 100)} }
  } catch { [] }
}

def grants []: nothing -> list<string> {
  try {
    ls $GRANTS | get name | each {|f|
      let g = (open --raw $f | lines)
      let until = ($g.1 | into datetime --format "%s" | date to-timezone local | format date "%H:%M")
      $"Open until ($until): ($g.2)"
    }
  } catch { [] }
}

def main [] {
  let all = (sessions)
  let dots = ([[state color]; [failed $FAILED] [needs $NEEDS]]
    | where {|d| $d.state in ($all | get state) }
    | each {|d| $"<span color='($d.color)'>●</span>" })
  let lines = ($all | sort-by state | first ([8 ($all | length)] | math min) | each {|s|
    let what = if $s.what == "" { if $s.state == "failed" { "failed" } else { "needs you" } } else { $s.what }
    $"($s.name): ($what)"
  })
  {
    text: ($dots | str join "<span size='4pt'> </span>")
    tooltip: ($lines | append (grants) | str join "\n")
  } | to json --raw | print
}

# The niri windows with a Claude session in them. The launcher runs as a
# process named `claude` (see claude-enter.nu) for as long as the session does,
# so whichever window's process it descends from is one, however it was opened.
def claude-windows [windows: list]: nothing -> list {
  let pids = ($windows | get pid)
  let found = (glob "/proc/[0-9]*/comm" | each {|f|
    if (try { open --raw $f | str trim } catch { "" }) != "claude" { return null }
    mut pid = ($f | path dirname | path basename | into int)
    while $pid > 1 and $pid not-in $pids { $pid = (parent $pid) }
    $pid
  })
  $windows | where pid in $found
}

# 0 once the process is gone. The name in the second field may hold spaces and
# brackets itself, so the fields are counted from its last closing one.
def parent [pid: int]: nothing -> int {
  try {
    open --raw $"/proc/($pid)/stat" | str replace -r '(?s)^.*\) ' '' | split row " " | get 1 | into int
  } catch { 0 }
}

# Focuses the closest Claude window other than the focused one: by column on
# this workspace, then by workspace on this output, then on the others. Between
# two as close, the one focused last.
def "main open" [] {
  let windows = (^niri msg -j windows | from json)
  let workspaces = (^niri msg -j workspaces | from json)
  let here = ($workspaces | where is_focused | first)
  let claudes = (claude-windows $windows)
  if ($claudes | is-empty) {
    ^$NOTIFY_SEND -a claude "Claude" "No session is open in a window" | complete | ignore
    return
  }
  let column = {|w| $w.layout?.pos_in_scrolling_layout?.0? }
  let from = ($windows | where is_focused | get 0? | do $column $in)
  let target = ($claudes | where not is_focused
    | each {|w|
      let ws = ($workspaces | where id == $w.workspace_id | get 0? | default $here)
      let to = (do $column $w)
      {
        id: $w.id
        elsewhere: (if $ws.output == $here.output { 0 } else { 1 })
        workspaces: ($ws.idx - $here.idx | math abs)
        # Floating windows have no column, nor has an empty workspace.
        columns: (if $ws.id != $here.id or $from == null or $to == null { 0 } else { $to - $from | math abs })
        age: (0 - ($w.focus_timestamp?.secs? | default 0))
      }
    }
    | sort-by elsewhere workspaces columns age
    | get 0?)
  if $target != null { ^niri msg action focus-window --id $target.id | complete | ignore }
}
