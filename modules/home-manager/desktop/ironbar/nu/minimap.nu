#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Draws the focused workspace's columns in the bar's middle: a line per column,
# as wide as the column is on the screen, the focused one lit. Stacked windows
# get two lines, the first window's and one for all below it. Tabbed ones show
# one window at a time, and get one line that is broken.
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
def output-sizes []: nothing -> record {
  let r = (^niri msg -j outputs | complete)
  if $r.exit_code != 0 { return {} }
  $r.stdout | from json | transpose name output
  | reduce --fold {} {|o, acc| $acc | upsert $o.name ($o.output.logical? | default {width: 0, height: 0}) }
}

# The state after `event`, or null when it changes nothing drawn here.
def apply [event: record]: record -> any {
  let s = $in
  let kind = ($event | columns | first)
  let e = ($event | get $kind)
  match $kind {
    "WorkspacesChanged" => { $s | update workspaces $e.workspaces | update outputs (output-sizes) }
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

# A line of `n` characters with breaks in it, as wide and as thick as an
# unbroken one. A half dash takes the room of a whole one, thus next to one it
# leaves a gap. Two characters have room for one gap only, and one for none:
# there the double dash comes closest.
def broken [n: int]: nothing -> string {
  if $n <= 1 { return "╍" }
  if $n == 2 { return "╸━" }
  let side = ($n / 3 | math round)
  let dashes = {|len| '' | fill --width $len --character '━' }
  $"(do $dashes ($side - 1))╸(do $dashes ($n - 2 * $side))╺(do $dashes ($side - 1))"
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
  let screen = ($s.outputs | get -o ($ws.output? | default "") | default {width: 0, height: 0})

  let slots = ($tiled | group-by col --to-table | sort-by {|g| $g.col | into int } | each {|g|
    let width = ($g.items | each {|w| $w.layout.tile_size.0 } | math max)
    let n = if $screen.width > 0 { $width / $screen.width * $FULL | math round | into int } else { 1 }
    let stack = ($g.items | sort-by {|w| $w.layout.pos_in_scrolling_layout.1 })
    # niri does not say which columns are tabbed. Tabs are each as tall as the
    # column, thus together taller than the screen, which a stack never is.
    let height = ($stack | each {|w| $w.layout.tile_size.1 } | math sum)
    let tabbed = ($stack | length) > 1 and $screen.height > 0 and $height > $screen.height
    let stacked = ($stack | length) > 1 and not $tabbed
    # The two lines of a stack are thinner, thus set in a smaller size, and take
    # more characters to be as wide. `rise` puts the pair on the others' height.
    let line = if $tabbed { broken $n } else {
      let len = if $stacked { $n / 0.7 | math round } else { $n }
      '' | fill --width ([$len 1] | math max) --character '━'
    }
    let style = if $stacked { "size='70%' line_height='0.1' rise='-1pt'" } else { "" }
    let rows = if $stacked { [($stack | first 1) ($stack | skip 1)] } else { [$stack] }
    {
      text: ($rows | each {|ws|
        $"<span color='(if $lit in $ws.id { $LIT } else { $DIM })' ($style)>($line)</span>"
      } | str join "\n")
      tip: ($stack | get app_id | str join ", ")
      shown: "true"
    }
  })
  {slots: ($slots | first ([($SLOTS | into int) ($slots | length)] | math min)), lit: $lit}
}

# Which way niri slides from state `a` to `b`: "rise" to a workspace further
# down, "drop" to one further up, null when the focus stays or changes output.
def slide [a: record, b: record]: nothing -> any {
  let from = ($a.workspaces | where is_focused | get 0?)
  let to = ($b.workspaces | where is_focused | get 0?)
  if $from == null or $to == null or $from.id == $to.id or $from.output != $to.output { return null }
  # An empty workspace left behind is gone from `b`, and the ones below it have
  # moved up, so the old order decides.
  let idx = ($a.workspaces | where id == $to.id | get 0?.idx? | default $to.idx)
  if $idx > $from.idx { "rise" } else { "drop" }
}

def main [] {
  mut state: any = {windows: [], workspaces: [], outputs: {}, lit: null}
  # The class of the last slide. A CSS animation starts over only under another
  # name, hence two of each direction.
  mut slid = ""
  let slots = ($SLOTS | into int)
  # Nothing is known of the ironvars yet: they outlive `ironbar reload`.
  mut drawn: any = (1..$slots | each { {text: null, tip: null, shown: null} })

  for line in (^niri msg -j event-stream | lines) {
    let next = ($state | apply ($line | from json))
    if $next == null { continue }
    let r = ($next | render)
    let way = (slide $state $next)
    $state = ($next | update lit $r.lit)

    # Before the lines change, since the animation starts with them hidden.
    if $way != null {
      let class = if $slid == $"($way)-a" { $"($way)-b" } else { $"($way)-a" }
      [[op class]; [remove-class $slid] [add-class $class]]
      | where class != ""
      | par-each {|c| style $c.op map $c.class }
      $slid = $class
    }

    let old = $drawn
    let new = ($old | enumerate | each {|o|
      $r.slots | get -o $o.index | default ($o.item | update shown "false")
    })
    # All at once: a call takes about 30ms, and a slide shows the lines after 60.
    $old | zip $new | enumerate | each {|p|
      let var = $"map_($p.index + 1)"
      [[key field]; [$var text] [$"($var)_tip" tip] [$"($var)_shown" shown]]
      | each {|v| {key: $v.key, old: ($p.item.0 | get $v.field), new: ($p.item.1 | get $v.field)} }
    } | flatten | where {|v| $v.old != $v.new }
    | par-each {|v| set-var $v.key $v.new }
    $drawn = $new
  }
}
