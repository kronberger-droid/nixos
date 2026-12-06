#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Hover-peek, click-pin drawers on ironvars.
#
# `show_if` takes a single `#var` and no expression, so `hover || pinned`
# cannot be written in the config. This owns the inputs and writes the
# result to `<name>_open`, which is what the drawer's children show on.
#
# Leaving is debounced. The handle and every child carry enter/leave hooks,
# and moving from one to the next fires a leave and an enter in either
# order. Each call carries `seq`, the pid of the shell ironbar ran the hook
# in, which orders the events as they fired; see `pid-after` in lib.nu.
# An enter records itself in `<name>_tok` as `<seq> <member>`, keeping only
# the latest. A leave waits DEBOUNCE, then reads it: an enter after the
# leave means the pointer came back, and a latest enter from another member
# means the pointer moved into that sibling, whose own leave decides. Only
# the latest enter being the leaving member's own, from before, closes.
#
# Ordering by a time taken inside the script got this wrong on a quick pass:
# nu takes about 30ms to start, not always the same, so an enter could stamp
# a later time than the leave that followed it and hold the drawer open.
#
#   drawer (enter | leave) <name> <member> <seq>
#   drawer out <name> <seq>
#   drawer pin <name>

use "@barLib@" *

const MENUS = '@menuDrawers@'

# Long enough to cross the gap between two members, short enough that
# leaving reads as immediate.
const DEBOUNCE = 150ms

# How a menu drawer's leave is watched; see `leave`. MENU_REACH is how far
# from the tray, sideways and down, a menu can hang.
const WATCH_EVERY = 150ms
const WATCH_FOR = 30sec
const MENU_REACH = {x: 220, y: 350}

# niri is called bare, as scratchpad.nu does: this only runs inside its
# session. Logical pixels, as the bar is laid out in.
def cursor []: nothing -> any {
  try { ^niri msg -j cursor-position | from json | select x y } catch { null }
}

# `known` holds the inputs this call has just written, so only the others are
# read back from the bar.
def refresh [name: string, known: record] {
  let open = ([hover pinned] | any {|k|
    if $k in $known { $known | get $k } else { (get-var $"($name)_($k)") == "true" }
  })
  set-var $"($name)_open" ($open | into string)
}

# A `<seq> <member>` record from `var`, or null when unset.
def mark [name: string, var: string]: nothing -> any {
  let parts = (get-var $"($name)_($var)" | split row " ")
  try { {seq: ($parts | get 0 | into int), member: ($parts | get -o 1 | default "")} } catch { null }
}

def close [name: string] {
  set-var $"($name)_hover" "false"
  refresh $name {hover: false}
}

def "main enter" [name: string, member: string, seq: int] {
  let tok = (mark $name tok)
  if $tok == null or (pid-after $seq $tok.seq) {
    set-var $"($name)_tok" $"($seq) ($member)"
  }
  set-var $"($name)_hover" "true"
  # Hovered is open, whatever the other inputs say.
  set-var $"($name)_open" "true"
  # This enter may have started late enough that a leave from this member,
  # fired after it, already looked and closed. Opening now would stick, so
  # close again, unless a later enter has the pointer.
  let tok = (mark $name tok)
  let left = (mark $name left)
  if $tok != null and $tok.seq == $seq and $left != null and $left.member == $member and (pid-after $left.seq $seq) {
    close $name
  }
}

# Whether the pointer is back in the drawer, or in another member of it,
# since a leave from `member` at `seq`; see the header.
def reentered [name: string, member: string, seq: int]: nothing -> bool {
  let tok = (mark $name tok)
  $tok != null and ((pid-after $tok.seq $seq) or $tok.member != $member)
}

# Whether a neighbour was entered after the drawer last was.
def gone-out [name: string]: nothing -> bool {
  let out = (try { get-var $"($name)_out" | into int } catch { return false })
  let tok = (mark $name tok)
  $tok == null or (pid-after $out $tok.seq)
}

def "main leave" [name: string, member: string, seq: int] {
  let left = (mark $name left)
  if $left == null or (pid-after $seq $left.seq) {
    set-var $"($name)_left" $"($seq) ($member)"
  }
  sleep $DEBOUNCE
  if (reentered $name $member $seq) { return }
  if not ($name in ($MENUS | from json)) { close $name; return }

  # A tray icon's menu is a popover that grabs the pointer, so the bar reads
  # a leave the moment it opens, with the pointer still on the icon, and
  # again as the pointer moves down into it. Collapsing on either would take
  # the menu with it, and ironbar tells nothing outside itself that a menu
  # is open. So this watches until the pointer settles the question: back
  # in the drawer, it stays open; into a neighbour (`main out`), or more
  # than a menu's reach from where it left, on the bar or below it, it
  # closes. Anything else, the pointer on the icon or in the menu, keeps it
  # open for up to WATCH_FOR, which is also how long a pointer parked just
  # under the tray holds it.
  let from = (cursor)
  for _ in 1..($WATCH_FOR // $WATCH_EVERY) {
    if (reentered $name $member $seq) { return }
    if (gone-out $name) { close $name; return }
    let at = (cursor)
    if $at != null and $from != null {
      if ($at.x - $from.x | math abs) > $MENU_REACH.x or $at.y > $MENU_REACH.y {
        close $name
        return
      }
    }
    sleep $WATCH_EVERY
  }
  close $name
}

def "main pin" [name: string] {
  let pinned = not ((get-var $"($name)_pinned") == "true")
  set-var $"($name)_pinned" ($pinned | into string)
  # The handle lights up while pinned.
  style (if $pinned { "add-class" } else { "remove-class" }) $"($name)-handle" pinned
  refresh $name {pinned: $pinned}
}

# The drawer's neighbours on the bar call this on entry; see `leave`.
def "main out" [name: string, seq: int] {
  set-var $"($name)_out" ($seq | into string)
}

def main [] {
  print "usage: drawer (enter | leave) <name> <member> <seq>, drawer out <name> <seq>, drawer pin <name>"
}
