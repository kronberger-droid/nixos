#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Shows the volume in percent beside its glyph for a moment after it changes.
#
# Only whether it shows: the number is a built-in's, which follows a held key
# without the 40ms an `ironbar` call takes. PipeWire's own events, so it does
# not matter what changed it: the keys, a scroll on the bar, the mixer or a
# headset's buttons.

const PACTL = "@pulseaudio@/bin/pactl"
const LINGER = 1500ms

use "@barLib@" *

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

  # Left on by a script that `ironbar reload` ended.
  set-var volume_level_shown "false"

  mut last = (read-volume)
  mut hide_at: any = null
  loop {
    if $hide_at == null {
      job recv | ignore
    } else {
      let left = ([($hide_at - (date now)) 0sec] | math max)
      if (try { job recv --timeout $left; false } catch { true }) {
        set-var volume_level_shown "false"
        $hide_at = null
        continue
      }
    }
    # One reading for all that has queued up. A sink also reports a change
    # when it starts or stops playing.
    job flush
    let now = (read-volume)
    if $now != null and $now != $last {
      # The first reading after the sound server came up is not a change.
      if $last != null {
        if $hide_at == null { set-var volume_level_shown "true" }
        $hide_at = (date now) + $LINGER
      }
      $last = $now
    }
  }
}
