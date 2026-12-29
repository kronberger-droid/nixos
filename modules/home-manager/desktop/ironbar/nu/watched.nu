#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Says when the screen is being captured: a badge naming how, and the class
# `watched` on the two spacers, whose red edge runs along the empty middle.
#
# niri reports every cast in its event stream, whichever protocol it uses. A
# full `CastsChanged` comes first on connecting, so a restarted bar is right
# from the start. A cast that is paused, as OBS does on a scene switch, does
# not count.

use "@barLib@" *

# The casts after `event`, keyed by stream.
def apply [event: record]: list -> list {
  let casts = $in
  if "CastsChanged" in $event {
    $event.CastsChanged.casts
  } else if "CastStartedOrChanged" in $event {
    let cast = $event.CastStartedOrChanged.cast
    $casts | where stream_id != $cast.stream_id | append $cast
  } else {
    $casts | where stream_id != $event.CastStopped.stream_id
  }
}

def render [casts: list] {
  let live = ($casts | where is_active)
  # By session: capturing an output and the cursor is two casts of one.
  let n = ($live | get session_id | uniq | length)
  for spacer in [spacer spacer-end] {
    style (if $n > 0 { "add-class" } else { "remove-class" }) $spacer watched
  }
  if $n == 0 {
    {text: "", class: ""}
  } else {
    let targets = ($live | get target | each {|t| if ($t | describe) == "string" { $t } else { $t | columns | first } } | uniq)
    {
      text: "\u{f0379} shared"
      tooltip: $"Being captured: ($targets | str join ', ' | str lowercase)"
      class: "watched"
    }
  } | to json --raw | print
}

def main [] {
  ^niri msg -j event-stream
  | lines
  | where {|l| $l starts-with '{"Cast' }
  | generate {|line, casts = []|
      let next = ($casts | apply ($line | from json))
      render $next
      {out: null, next: $next}
    }
  | ignore
}
