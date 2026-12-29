#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# CPU load over all cores. On the bar only from WARNING up; the panel always
# has it.
#
# A status script for temp.nu's reason: sys_info has no state class to
# colour with. The load is the busy share of the jiffies counted since the
# previous poll, whose counts are kept in the runtime directory. The first
# poll of a session has none and reports the share since boot.
#
# The text and its colour show a running average, since a single 5 s window
# jumps with every short burst. The tooltip has the last window as it was.

const WARNING = 70
const CRITICAL = 90

# What the newest window counts for in the running average.
const WEIGHT = 0.3

# A poll sooner than this after the last one repeats it. The sample file is
# shared, so with a bar on each monitor the later poll would otherwise
# measure the few milliseconds since the earlier one.
const MIN_GAP = 2sec

# The aggregate line of /proc/stat: user nice system idle iowait irq softirq
# steal. Waiting on I/O counts as idle.
def sample []: nothing -> record {
  let f = (open --raw /proc/stat | lines | first | split row --regex '\s+' | skip 1 | first 8 | into int)
  {total: ($f | math sum), idle: (($f | get 3) + ($f | get 4))}
}

def report [load: float, average: float] {
  let pct = ($average | math round | into int)
  print ({
    text: (if $pct >= $WARNING { $"($pct)% \u{f2db}" } else { "" })
    detail: $"($pct)%"
    tooltip: $"CPU right now: ($load | math round | into int)%"
    class: (if $pct >= $CRITICAL { "critical" } else if $pct >= $WARNING { "warning" } else { "" })
  } | to json --raw)
}

def main [] {
  let file = ($env.XDG_RUNTIME_DIR? | default "/tmp" | path join "bar-cpu-sample.json")
  let prev = (try { open $file } catch { {} })
  let at = (date now | into int)

  # Null without a previous average: no file, or one from before it was kept.
  let average = $prev.average?
  if $average != null and ($at - $prev.at) < ($MIN_GAP | into int) {
    report ($prev.load | into float) ($average | into float)
    return
  }

  let now = (sample)
  let total = $now.total - ($prev.total? | default 0)
  let idle = $now.idle - ($prev.idle? | default 0)
  let load = if $total <= 0 { 0.0 } else { ($total - $idle) * 100 / $total | into float }
  let average = if $average == null { $load } else { $WEIGHT * $load + (1 - $WEIGHT) * $average }

  $now | merge {at: $at, load: $load, average: $average} | save --force $file
  report $load $average
}
