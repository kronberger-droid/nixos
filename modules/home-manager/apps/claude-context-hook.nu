# SessionStart hook for the context repo (see skills/wrap.md).
#
# Reads the hook's JSON on stdin and prints additional context for the
# session: its own id (a wrap records it), the `## Now` of the project whose
# checkout holds the working directory, the other projects by name, and the
# recent sessions in this directory that no wrap recorded. Every failure is
# silent: a missing repo or a broken file costs the session its context,
# never its start.

const max_age = 14day
# Sessions below this are a question or two, nothing a wrap would keep.
const min_size = 200kb
const max_listed = 5

def frontmatter [text: string] {
  let parts = ($text | split row "---\n")
  if ($parts | length) < 3 { return {} }
  try { $parts.1 | from yaml } catch { {} }
}

def now-section [text: string] {
  let after = ($text | split row "\n## Now\n")
  if ($after | length) < 2 { return "" }
  $after.1 | split row "\n## " | first | str trim
}

# The checkout a path names, `~` read as this account's home.
def expand [p: string] {
  $p | str replace -r '^~' $env.HOME | str trim -r -c '/'
}

def contains-dir [dir: string, cwd: string] {
  $cwd == $dir or ($cwd | str starts-with $"($dir)/")
}

def first-prompt [file: path] {
  let rec = (open --raw $file | lines | where ($it | str contains '"type":"user"') | first 1)
  if ($rec | is-empty) { return "" }
  let content = (try { $rec.0 | from json | get message.content } catch { "" })
  let text = if ($content | describe | str starts-with "list") {
    $content | where type? == "text" | get text? | default [] | str join " "
  } else { $content | into string }
  $text | str replace -ar '\s+' ' ' | str substring 0..90
}

def main [repo: path] {
  let input = (try { $in | from json } catch { {} })
  if not ($repo | path exists) { return }

  if ($input.source? | default "startup") == "startup" {
    do -i { ^timeout 5 git -C $repo pull --ff-only -q | complete } | ignore
  }

  let cwd = ($input.cwd? | default $env.PWD)
  let session = ($input.session_id? | default "")

  let projects = (glob $"($repo)/projects/*.md" | each {|f|
    let text = (open --raw $f)
    let fm = (frontmatter $text)
    {
      slug: ($f | path parse | get stem)
      status: ($fm.status? | default "active")
      dirs: ($fm.paths? | default [] | each {|p| expand $p })
      text: $text
    }
  })

  let here = ($projects
    | each {|p|
        let hits = ($p.dirs | where {|d| contains-dir $d $cwd } | each {|d| $d | str length })
        if ($hits | is-empty) { null } else { $p | insert depth ($hits | math max) }
      }
    | sort-by depth -r)

  mut out = [$"context repo: ($repo). This session: ($session)."]

  if ($here | is-not-empty) {
    let p = $here.0
    $out = ($out | append $"\nProject `($p.slug)`, its ## Now from projects/($p.slug).md:\n\n(now-section $p.text)")
  }

  let others = ($projects | where status == "active" | get slug | where {|s| $here | where slug == $s | is-empty })
  if ($others | is-not-empty) {
    $out = ($out | append $"\nOther active projects: ($others | str join ', ').")
  }

  let tpath = ($input.transcript_path? | default "")
  if $tpath != "" {
    let wrapped = (try {
      open --raw $"($repo)/wrapped.tsv" | lines | skip 1 | each {|l| $l | split row "\t" | first }
    } catch { [] })
    # Sessions from before the repo existed had nowhere to be wrapped to.
    let born = (try {
      ^git -C $repo log --reverse --format=%cI | complete | get stdout | lines | first | into datetime
    } catch { date now })
    let cutoff = ([((date now) - $max_age) $born] | math max)
    let pending = (glob $"($tpath | path dirname)*/*.jsonl"
      | each {|f| ls -l $f | first }
      | where modified > $cutoff and size > $min_size
      | insert id {|r| $r.name | path parse | get stem }
      | where id != $session and id not-in $wrapped
      | sort-by modified -r)
    if ($pending | is-not-empty) {
      let shown = ($pending | first $max_listed
        | each {|r| $"- ($r.modified | format date '%F') ($r.id): (first-prompt $r.name)" })
      let more = (($pending | length) - ($shown | length))
      $out = ($out | append ([
        $"\nSessions in this directory from the last 14 days that no wrap recorded:"
        ...$shown
        ...(if $more > 0 { [$"- and ($more) older"] } else { [] })
        "Offer `/wrap catch-up` for them once the user's first request is handled."
      ] | str join "\n"))
    }
  }

  {
    hookSpecificOutput: {
      hookEventName: "SessionStart"
      additionalContext: ($out | str join "\n")
    }
  } | to json -r
}
