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
const CLAUDE = "@claude@"
const NEEDS = "@needs@"
const FAILED = "@failed@"
const APP_ID = "claude-agents"

# Older than this, the writer is gone and the list says nothing.
const STALE = 90sec

use "@barLib@" *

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

# The session list, in a window of its own.
def "main open" [] {
  let windows = (^niri msg -j windows | complete)
  let open = (if $windows.exit_code == 0 { $windows.stdout | from json } else { [] }
    | where app_id? == $APP_ID)
  if ($open | is-not-empty) {
    ^niri msg action focus-window --id $open.0.id | complete | ignore
  } else {
    spawn-terminal $APP_ID $CLAUDE agents
  }
}
