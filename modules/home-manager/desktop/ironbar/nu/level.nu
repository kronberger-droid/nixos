#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The reading behind a built-in's glyph, for its tooltip.
#
# The status scripts push theirs through the bridge. The built-ins (volume,
# brightness, battery) have no script, so this reads the level and sets
# `<name>_tip`: on entry, and again after a scroll or a click changes it.
#
#   level <name>

use "@barLib@" *

const WPCTL = "@wireplumber@/bin/wpctl"

# "Volume: 0.45 [MUTED]"
def volume []: nothing -> string {
  # Not spelled out: replaceVars would take the literal for a placeholder.
  let sink = (["@" "DEFAULT_AUDIO_SINK" "@"] | str join)
  let out = (^$WPCTL get-volume $sink | complete).stdout
  let v = ($out | parse --regex 'Volume: (?<v>[\d.]+)' | get 0?.v?)
  if $v == null { return "No output" }
  let pct = $"Volume: (($v | into float) * 100 | math round | into int)%"
  if ($out | str contains "MUTED") { $"($pct), muted" } else { $pct }
}

def brightness []: nothing -> string {
  let dir = (glob /sys/class/backlight/* | get 0?)
  if $dir == null { return "No backlight" }
  # The built-in applies its own scroll over D-Bus; reading straight away
  # would get the old value.
  sleep 60ms
  let now = (open --raw ($dir | path join brightness) | str trim | into int)
  let max = (open --raw ($dir | path join max_brightness) | str trim | into int)
  if $max == 0 { "No backlight" } else { $"Brightness: (($now * 100 / $max) | math round | into int)%" }
}

def battery []: nothing -> string {
  let dir = (glob /sys/class/power_supply/BAT* | get 0?)
  if $dir == null { return "No battery" }
  let pct = (open --raw ($dir | path join capacity) | str trim)
  let status = (open --raw ($dir | path join status) | str trim | str lowercase)
  $"Battery: ($pct)%, ($status)"
}

def main [name: string] {
  let tip = match $name {
    "volume" => (volume)
    "brightness" => (brightness)
    "battery" => (battery)
    _ => { error make {msg: $"unknown level: ($name)"} }
  }
  set-var $"($name)_tip" $tip
}
