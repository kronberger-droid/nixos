#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The volume in percent, for a moment after it changes.
#
# PipeWire's own events, so it does not matter what changed it: the keys, a
# scroll on the bar, the mixer or a headset's buttons.

const PACTL = "@pulseaudio@/bin/pactl"
const LINGER = 1500ms

use "@barLib@" *

def render [v: record]: nothing -> string {
  let glyph = if $v.muted { "\u{f075f}" } else { "\u{f028}" }
  {text: $"($glyph) ($v.pct)%", tooltip: (volume-tip $v)} | to json --raw
}

def main [] {
  # pactl ends when the sound server restarts. Its events are translated,
  # hence the locale.
  job spawn {
    loop {
      try {
        with-env {LC_ALL: C} { ^$PACTL subscribe }
        | lines
        | where {|l| $l has "'change' on sink #" }
        | each { "change" | job send 0 }
        | ignore
      }
      sleep 2sec
    }
  }

  mut last = (read-volume)
  mut hide_at: any = null
  loop {
    if $hide_at == null {
      job recv | ignore
    } else {
      let left = ([($hide_at - (date now)) 0sec] | math max)
      if (try { job recv --timeout $left; false } catch { true }) {
        print ({text: ""} | to json --raw)
        $hide_at = null
        continue
      }
    }
    # A held key sends events faster than the bar takes records. What arrives
    # during the sleep is one more reading.
    job flush
    let now = (read-volume)
    if $now != null and $now != $last {
      # The first reading after the sound server came up is not a change.
      if $last != null {
        print (render $now)
        $hide_at = (date now) + $LINGER
      }
      $last = $now
    }
    sleep 50ms
  }
}
