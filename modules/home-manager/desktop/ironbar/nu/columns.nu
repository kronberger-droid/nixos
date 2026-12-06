#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Walks niri's columns from a scroll on the bar's empty middle.
#
# Every focus action in niri ends in the `warp-mouse-to-focus` warp, which
# takes the pointer off the bar and into the window, so the next notch
# scrolls that window instead. niri has no switch for it at runtime. It does
# load a config from any path on request, so the first scroll swaps in a copy
# of the config without the warp, and the pointer leaving the middle swaps
# the real one back. Both swaps are a full config reload, hence once per
# visit and not once per notch.
#
# While the pointer rests on the middle after a scroll, keyboard focus moves
# do not warp either.
#
#   columns (left | right | leave)

const NIRI    = "@niri@"
const NO_WARP = "@noWarp@"
const CONFIG  = "@realConfig@"

# Present while the copy is loaded.
def flag []: nothing -> string {
  $env.XDG_RUNTIME_DIR? | default "/tmp" | path join "bar-no-warp"
}

def step [dir: string] {
  if not (flag | path exists) {
    ^$NIRI msg action load-config-file --path $NO_WARP | complete | ignore
    # The reload is handed to niri's watcher thread; an action sent straight
    # after it still runs under the old config. 50ms was enough every time.
    sleep 50ms
    touch (flag)
  }
  ^$NIRI msg action $"focus-column-($dir)" | complete | ignore
}

def "main left" [] { step left }
def "main right" [] { step right }

def "main leave" [] {
  if not (flag | path exists) { return }
  rm -f (flag)
  # By path, not a bare reload: niri now watches the copy.
  ^$NIRI msg action load-config-file --path $CONFIG | complete | ignore
}

def main [] {
  print "usage: columns (left | right | leave)"
}
