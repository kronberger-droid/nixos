#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Keeps a list of the Claude Code sessions that want attention where the
# primary user's bar can read it (desktop/ironbar/nu/claude.nu). That account
# is in this one's group but cannot read ~/.claude, nor run `claude` here
# without opening a session.
#
# Only sessions that wait for me or failed go in, each with its name and the
# one line it says it is waiting for.

const CLAUDE = "@claude@/bin/claude"

const LOOK_EVERY = 10sec
# A list without changes is written again after this, since the bar takes an old
# file for a dead writer.
const WRITE_EVERY = 30sec
# A failed session stays in the list until it is deleted there.
const FAILED_FOR = 1day

def job-file [id: string]: nothing -> string {
  $nu.home-dir | path join ".claude" "jobs" $id "state.json"
}

# When the sessions last changed, by Claude Code's own files. Asking it costs
# 100ms of CPU, too much for every look. Only a hint: should the files move,
# WRITE_EVERY still asks.
def last-change []: nothing -> any {
  let base = ($nu.home-dir | path join ".claude")
  let times = (glob $"($base)/{sessions/*.json,jobs/*/state.json}"
    | each {|f| try { ls -D $f | get 0.modified } })
  {count: ($times | length), last: ($times | sort | last 1)}
}

# The line is not in `claude agents --json`, so it comes from the job's file,
# and goes missing quietly if that changes.
def attention []: list -> list {
  each {|s|
    let state = if $s.state? == "blocked" or $s.status? == "waiting" { "needs" } else if $s.state? == "failed" { "failed" }
    if $state == null { return null }
    let job = (try { job-file $s.id | open } catch { {} })
    if $state == "failed" and $job.updatedAt? != null and ($job.updatedAt | into datetime) < (date now) - $FAILED_FOR {
      return null
    }
    {name: ($s.name? | default "unnamed"), state: $state, what: ($s.waitingFor? | default $job.detail? | default "")}
  }
}

def main [file: path] {
  mkdir ($file | path dirname)
  mut seen: any = null
  mut written = (date now) - $WRITE_EVERY

  loop {
    let now = (last-change)
    if $now != $seen or (date now) - $written >= $WRITE_EVERY {
      let r = (^$CLAUDE agents --json --all | complete)
      # On an error nothing is written, and the bar hides its item.
      if $r.exit_code == 0 {
        try {
          let list = ($r.stdout | from json | attention)
          $list | to json --raw | save -f $"($file).new"
          mv -f $"($file).new" $file
        } catch {|e| print -e $e.msg }
      }
      $seen = $now
      $written = (date now)
    }
    sleep $LOOK_EVERY
  }
}
