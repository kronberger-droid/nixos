#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Draws the focused workspace's columns in the bar's middle: a line per column,
# as wide as the column is on the screen. A column of several windows gets two
# lines, the first window's and one for all below it. The focused window's line
# is lit.
#
# Ironbar cannot add widgets at runtime, so ironbar.nix lays out a fixed number
# of buttons, and this fills them through ironvars: `map_<n>` is the line,
# `map_<n>_tip` the apps in it and `map_<n>_shown` whether there is a column
# <n>.

const SLOTS = "@slots@"
const LIT = "@lit@"
const DIM = "@dim@"
# What a column as wide as the screen gets.
const FULL = 6

use "@barLib@" *

# niri is called bare, as scratchpad.nu does: this only runs inside its
# session.
def output-widths []: nothing -> record {
  let r = (^niri msg -j outputs | complete)
  if $r.exit_code != 0 { return {} }
  $r.stdout | from json | transpose name output
  | reduce --fold {} {|o, acc| $acc | upsert $o.name ($o.output.logical?.width? | default 0) }
}

# The state after `event`, or null when it changes nothing drawn here.
def apply [event: record]: record -> any {
  let s = $in
  let kind = ($event | columns | first)
  let e = ($event | get $kind)
  match $kind {
    "WorkspacesChanged" => { $s | update workspaces $e.workspaces | update widths (output-widths) }
    "WorkspaceActivated" => {
      if not $e.focused { return null }
      $s | update workspaces ($s.workspaces | each {|w| $w | update is_focused ($w.id == $e.id) })
    }
    "WorkspaceActiveWindowChanged" => {
      $s | update workspaces ($s.workspaces | each {|w|
        if $w.id == $e.workspace_id { $w | update active_window_id $e.active_window_id } else { $w }
      })
    }
    "WindowsChanged" => { $s | update windows $e.windows }
    "WindowOpenedOrChanged" => {
      $s | update windows ($s.windows | where id != $e.window.id | append $e.window)
    }
    "WindowClosed" => { $s | update windows ($s.windows | where id != $e.id) }
    "WindowLayoutsChanged" => {
      $s | update windows ($s.windows | each {|w|
        let new = ($e.changes | where {|c| $c.0 == $w.id } | get 0?.1?)
        if $new == null { $w } else { $w | update layout $new }
      })
    }
    _ => null
  }
}

# The lines to draw, one record per slot, and the window that is lit.
def render []: record -> record {
  let s = $in
  let ws = ($s.workspaces | where is_focused | get 0?)
  if $ws == null { return {slots: [], lit: null} }
  let tiled = ($s.windows
    | where workspace_id == $ws.id and $it.layout.pos_in_scrolling_layout? != null
    | insert col {|w| $w.layout.pos_in_scrolling_layout.0 })
  # A floating window has no column, so the last tiled one stays lit.
  let lit = ([$ws.active_window_id? $s.lit] | where $it != null and $it in $tiled.id | get 0?)
  let screen = ($s.widths | get -o ($ws.output? | default "") | default 0)

  let slots = ($tiled | group-by col --to-table | sort-by {|g| $g.col | into int } | each {|g|
    let width = ($g.items | each {|w| $w.layout.tile_size.0 } | math max)
    let n = if $screen > 0 { $width / $screen * $FULL | math round | into int } else { 1 }
    let line = ('' | fill --width ([$n 1] | math max) --character '━')
    let stack = ($g.items | sort-by {|w| $w.layout.pos_in_scrolling_layout.1 })
    let rows = ([($stack | first 1) ($stack | skip 1)] | where ($it | is-not-empty))
    {
      text: ($rows | each {|ws|
        $"<span color='(if $lit in $ws.id { $LIT } else { $DIM })' line_height='0.3'>($line)</span>"
      } | str join "\n")
      tip: ($stack | get app_id | str join ", ")
      shown: "true"
    }
  })
  {slots: ($slots | first ([($SLOTS | into int) ($slots | length)] | math min)), lit: $lit}
}

def main [] {
  mut state: any = {windows: [], workspaces: [], widths: {}, lit: null}
  let slots = ($SLOTS | into int)
  # Nothing is known of the ironvars yet: they outlive `ironbar reload`.
  mut drawn: any = (1..$slots | each { {text: null, tip: null, shown: null} })

  for line in (^niri msg -j event-stream | lines) {
    let next = ($state | apply ($line | from json))
    if $next == null { continue }
    let r = ($next | render)
    $state = ($next | update lit $r.lit)

    for i in 0..<$slots {
      let old = ($drawn | get $i)
      let new = ($r.slots | get -o $i | default ($old | update shown "false"))
      let var = $"map_($i + 1)"
      if $new.text != $old.text { set-var $var $new.text }
      if $new.tip != $old.tip { set-var $"($var)_tip" $new.tip }
      if $new.shown != $old.shown { set-var $"($var)_shown" $new.shown }
      if $new != $old { $drawn = ($drawn | update $i $new) }
    }
  }
}
