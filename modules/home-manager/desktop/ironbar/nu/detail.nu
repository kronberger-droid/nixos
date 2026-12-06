#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The full reading behind a glyph, shown beside it while the pointer is on it.
#
# Each compact module has a label on its left that reads `<name>_detail` and
# shows on `<name>_hover`. On the left, so the glyph under the pointer stays
# where it is while the text slides out. The status scripts push their detail
# through the bridge. The built-ins (volume, brightness, battery) have no
# script, so theirs is read here: on entry, and again after a scroll or a
# click that changes it.
#
# Enter and leave are a process each, started in the order the pointer moved
# but finishing in any order: enter has a value to read first, and a leave
# chained behind another hook starts late. Whichever wrote `<name>_hover`
# last used to win, so a quick pass left the reading out, and a leave that
# was slow took it away from under the pointer. Each call now carries `seq`,
# the pid of the shell ironbar ran the hook in, which grows in the order the
# events fired. It records that first, writes the state only if no newer
# call of the other kind has recorded its own, and looks once more after
# writing, so the newer of two overlapping calls has the last word.
#
#   detail (enter | leave) <name> <seq>
#   detail refresh <name>

use "@barLib@" *

const WPCTL = "@wireplumber@/bin/wpctl"

# "Volume: 0.45 [MUTED]"
def volume []: nothing -> string {
  # Not spelled out: replaceVars would take the literal for a placeholder.
  let sink = (["@" "DEFAULT_AUDIO_SINK" "@"] | str join)
  let out = (^$WPCTL get-volume $sink | complete).stdout
  let v = ($out | parse --regex 'Volume: (?<v>[\d.]+)' | get 0?.v?)
  if $v == null { return "" }
  let pct = $"(($v | into float) * 100 | math round | into int)%"
  if ($out | str contains "MUTED") { $"($pct) muted" } else { $pct }
}

def brightness []: nothing -> string {
  let dir = (glob /sys/class/backlight/* | get 0?)
  if $dir == null { return "" }
  let now = (open --raw ($dir | path join brightness) | str trim | into int)
  let max = (open --raw ($dir | path join max_brightness) | str trim | into int)
  if $max == 0 { "" } else { $"(($now * 100 / $max) | math round | into int)%" }
}

# Empty where the module's own format already carries the number: charging,
# and at 30% and below. See batteryBands in ironbar.nix.
def battery []: nothing -> string {
  let dir = (glob /sys/class/power_supply/BAT* | get 0?)
  if $dir == null { return "" }
  let pct = (open --raw ($dir | path join capacity) | str trim | into int)
  let status = (open --raw ($dir | path join status) | str trim)
  if $status == "Charging" or $pct <= 30 { "" } else { $"($pct)%" }
}

# null for a module whose detail the bridge pushes.
def read [name: string]: nothing -> any {
  match $name {
    "volume" => (volume)
    "brightness" => (brightness)
    "battery" => (battery)
    _ => null
  }
}

def "main refresh" [name: string] {
  # The built-in applies its own scroll over D-Bus; reading the backlight
  # straight away would get the old value.
  if $name == "brightness" { sleep 60ms }
  let v = (read $name)
  if $v != null { set-var $"($name)_detail" $v }
}

# Whether a call of `kind` (entered, left) later than `seq` has recorded
# itself. Pids wrap at pid_max, so later means ahead by less than half of it.
def newer [name: string, kind: string, seq: int]: nothing -> bool {
  let other = (try { get-var $"($name)_($kind)" | into int } catch { return false })
  let max = (open --raw /proc/sys/kernel/pid_max | str trim | into int)
  let ahead = (($other - $seq + $max) mod $max)
  $ahead > 0 and $ahead < ($max // 2)
}

# Nothing to say, nothing to show: an empty label would still slide its
# padding out.
def "main enter" [name: string, seq: int] {
  set-var $"($name)_entered" ($seq | into string)
  # A built-in's reading is written even when empty, so `leave` can tell
  # this enter showed nothing. A pushed one is the bridge's to write.
  let own = (read $name)
  if $own != null { set-var $"($name)_detail" $own }
  let v = ($own | default (get-var $"($name)_detail"))
  if ($v | is-empty) or (newer $name left $seq) { return }
  set-var $"($name)_hover" "true"
  if (newer $name left $seq) { set-var $"($name)_hover" "false" }
}

def "main leave" [name: string, seq: int] {
  set-var $"($name)_left" ($seq | into string)
  if (newer $name entered $seq) { return }
  set-var $"($name)_hover" "false"
  # An enter that came in meanwhile may have been overwritten just now.
  if (newer $name entered $seq) and (get-var $"($name)_detail" | is-not-empty) {
    set-var $"($name)_hover" "true"
  }
}

def main [] {
  print "usage: detail (enter | leave) <name> <seq>, detail refresh <name>"
}
