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
#   detail (enter | leave | refresh) <name>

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

# Nothing to say, nothing to show: an empty label would still slide its
# padding out.
def "main enter" [name: string] {
  let v = (read $name | default (get-var $"($name)_detail"))
  if ($v | is-empty) { return }
  set-var $"($name)_detail" $v
  set-var $"($name)_hover" "true"
}

def "main leave" [name: string] {
  set-var $"($name)_hover" "false"
}

def main [] {
  print "usage: detail (enter | leave | refresh) <name>"
}
