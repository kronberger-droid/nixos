#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Says when the battery runs low, at the levels where the bar changes colour.
#
# battery.service runs it, not a bar poll: every output has a bar of its own,
# and each would send the notification.
#
# Each level is announced once per discharge, so a reading that wobbles around
# a threshold stays quiet. The notification stays up until dismissed or until
# the charger is plugged in.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const MAKOCTL     = "@mako@/bin/makoctl"
const NOTIFY_SEND = "@libnotify@/bin/notify-send"

const SUPPLIES = "/sys/class/power_supply"
const POLL     = 1min

# Highest first. ironbar.nix colours the bar with the first two.
const LEVELS = [
  {at: "@warning@", urgency: "normal", title: "Battery low"}
  {at: "@critical@", urgency: "critical", title: "Battery critical"}
  {at: "5", urgency: "critical", title: "Battery almost empty"}
]

# How many of the levels `pct` has reached.
def reached [pct: int]: nothing -> int {
  $LEVELS | where {|l| ($l.at | into int) >= $pct } | length
}

# Sends the notification, in place of `previous` if there is one, and returns
# its id.
def notify [level: record, pct: int, previous: string]: nothing -> string {
  let replace = if ($previous | is-empty) { [] } else { ["-r" $previous] }
  let args = ["-p" "-t" "0" "-u" $level.urgency ...$replace $level.title $"($pct)% left"]
  (^$NOTIFY_SEND ...$args | complete).stdout | str trim
}

def main [] {
  let dir = (glob $"($SUPPLIES)/BAT*" | get 0?)
  if $dir == null { return }

  mut told = 0
  mut id = ""
  loop {
    # A read can fail for a moment around a resume; the next one will do.
    let now = (try {
      {
        pct: (open --raw ($dir | path join capacity) | str trim | into int)
        status: (open --raw ($dir | path join status) | str trim)
      }
    } catch { null })

    if $now != null {
      if $now.status == "Discharging" {
        let n = (reached $now.pct)
        if $n > $told {
          $id = (notify ($LEVELS | get ($n - 1)) $now.pct $id)
          $told = $n
        }
      } else if $now.status != "Unknown" {
        if ($id | is-not-empty) { ^$MAKOCTL dismiss -n $id | complete | ignore }
        $told = 0
        $id = ""
      }
    }
    sleep $POLL
  }
}
