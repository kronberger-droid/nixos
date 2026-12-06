#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Memory in use: the glyph alone below WARNING with the reading on hover,
# the number beside it and coloured from there up. As temp.nu does it.
#
# In use is what the kernel could not hand out without swapping, MemTotal
# less MemAvailable, which is also what sys_info's memory_percent showed.

const WARNING = 70
const CRITICAL = 90

def main [] {
  let kb = (open --raw /proc/meminfo | lines
    | parse --regex '^(?<key>\w+):\s+(?<kb>\d+)'
    | where key in [MemTotal MemAvailable]
    | reduce --fold {} {|r, acc| $acc | insert $r.key ($r.kb | into int) })
  if $kb.MemTotal? == null or $kb.MemAvailable? == null or $kb.MemTotal == 0 {
    print ({text: "", class: ""} | to json --raw)
    return
  }
  let used = $kb.MemTotal - $kb.MemAvailable
  let pct = ($used * 100 / $kb.MemTotal | math round | into int)
  let gib = {|n| $n / 1048576 | math round --precision 1 }
  print ({
    text: (if $pct >= $WARNING { $"($pct)% \u{f0c9}" } else { "\u{f0c9}" })
    detail: (if $pct >= $WARNING { "" } else { $"($pct)%" })
    tooltip: $"RAM: (do $gib $used) of (do $gib $kb.MemTotal) GiB"
    class: (if $pct >= $CRITICAL { "critical" } else if $pct >= $WARNING { "warning" } else { "" })
  } | to json --raw)
}
