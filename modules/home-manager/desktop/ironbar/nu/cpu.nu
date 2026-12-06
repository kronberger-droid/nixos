#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# CPU load over all cores: the number always, coloured from WARNING up.
#
# A status script for temp.nu's reason: sys_info has no state class to
# colour with. The load is the busy share of the jiffies counted since the
# previous poll, whose counts are kept in the runtime directory. The first
# poll of a session has none and reports the share since boot.

const WARNING = 70
const CRITICAL = 90

# The aggregate line of /proc/stat: user nice system idle iowait irq softirq
# steal. Waiting on I/O counts as idle.
def sample []: nothing -> record {
  let f = (open --raw /proc/stat | lines | first | split row --regex '\s+' | skip 1 | first 8 | into int)
  {total: ($f | math sum), idle: (($f | get 3) + ($f | get 4))}
}

def main [] {
  let file = ($env.XDG_RUNTIME_DIR? | default "/tmp" | path join "bar-cpu-sample.json")
  let now = (sample)
  let prev = (try { open $file } catch { {total: 0, idle: 0} })
  $now | save --force $file

  let total = $now.total - $prev.total
  let pct = if $total <= 0 {
    0
  } else {
    ($total - ($now.idle - $prev.idle)) * 100 / $total | math round | into int
  }
  print ({
    text: $"($pct)% \u{f2db}"
    tooltip: $"CPU: ($pct)%"
    class: (if $pct >= $CRITICAL { "critical" } else if $pct >= $WARNING { "warning" } else { "" })
  } | to json --raw)
}
