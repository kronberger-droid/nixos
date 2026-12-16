#!/usr/bin/env -S nu -n
# Plan GitHub PR reviews under the user's name: one thread per finding plus an overview.
#
# Shared by the nu-pr-review and nu-pr-recheck skills. Needs `gh` logged in. Reads only: the writes
# are MCP calls the agent makes from `plan`'s output, on the `github-nushell` server for nushell/*
# (the org's token) and on the github plugin for the user's own repos.
#
# usage (start it with `nu -n gh_review.nu ...`, so no user config loads):
#   gh_review.nu threads --pr N [--repo R] [--full] [--since SHA] [--json]
#       commits, reviews, review threads (with replies), issue comments; --full prints whole comment
#       bodies, --since marks the commits after SHA (or says it was force-pushed)
#   gh_review.nu check   FINDINGS.json
#       validate a findings file against the PR head, diff and threads
#   gh_review.nu preview FINDINGS.json --out FILE.html
#       render what would be posted, GitHub-style, sending nothing
#   gh_review.nu plan    FINDINGS.json --out DIR
#       run `check`, then write DIR/plan.json (the MCP calls, in order, with their arguments) and
#       DIR/preview.html; sends nothing, exits 1 when `check` finds problems
#
# The findings file format is in ../references/findings.md.

const SEVS = [high medium low]
const CSS = path self ../assets/github-markdown.css

def die [msg: string] {
    print -e $"error: ($msg)"
    exit 1
}

# A value the way Python's repr() shows it, for messages that quote ids and titles.
def py-repr [v: any]: nothing -> string {
    match ($v | describe) {
        "nothing" => "None"
        "bool" => (if $v { "True" } else { "False" })
        "string" => {
            if ($v | str contains "'") and not ($v | str contains '"') {
                '"' + $v + '"'
            } else {
                "'" + ($v | str replace -a '\' '\\' | str replace -a "'" "\\'") + "'"
            }
        }
        _ => ($v | to nuon)
    }
}

# `gh api ARGS`, sending PAYLOAD as JSON on stdin when given. Dies on failure.
def gh-api [args: list<string>, payload?: record]: nothing -> any {
    let r = if $payload == null {
        # An empty stdin, like Python's DEVNULL: nothing here waits on the caller's stdin.
        "" | ^gh api ...$args | complete
    } else {
        $payload | to json -r | ^gh api ...$args --input - | complete
    }
    if $r.exit_code != 0 {
        die $"gh api ($args | str join ' ') failed:\n($r.stderr)($r.stdout)"
    }
    if ($r.stdout | str trim | is-empty) { null } else { $r.stdout | from json }
}

def gql [query: string, variables: record]: nothing -> any {
    let r = gh-api [graphql] {query: $query, variables: $variables}
    if ($r.errors? | is-not-empty) {
        die $"graphql: ($r.errors | to json --indent 1)"
    }
    $r.data
}

# Every page of a REST list endpoint.
def paged [path: string]: nothing -> list {
    let sep = if ($path | str contains "?") { "&" } else { "?" }
    mut out = []
    mut page = 1
    loop {
        let chunk = gh-api [$"($path)($sep)per_page=100&page=($page)"]
        $out ++= $chunk
        if ($chunk | length) < 100 { break }
        $page += 1
    }
    $out
}

# The first N code points of TEXT (Python slicing, not bytes or graphemes).
def take-chars [n: int]: string -> string {
    split chars | first $n | str join
}

# The bold title after a badge, else the first line, with markup dropped.
def title-of [body: any]: nothing -> string {
    let text = $body | default "" | str replace -ar '(?s)<picture>.*?</picture>' '' | str trim
    let m = $text | parse -r '^\*\*(.+?)\*\*'
    if ($m | is-not-empty) {
        $m.0.capture0
    } else if ($text | is-empty) {
        ""
    } else {
        $text | lines | first | take-chars 100
    }
}

def sev-of [body: any]: nothing -> string {
    let m = $body | default "" | parse -r 'copilot-code-review/(high|medium|low)-v2'
    if ($m | is-empty) { "-" } else { $m.0.capture0 }
}

def snippet [body: any, n: int = 240]: nothing -> string {
    let text = (
        $body | default "" | str replace -ar '(?s)<picture>.*?</picture>' '[badge]'
        | str replace -ar '\s+' ' ' | str trim
    )
    if ($text | split chars | length) <= $n { $text } else { ($text | take-chars ($n - 1)) + "…" }
}

def short [sha: any]: nothing -> string {
    $sha | default "" | str substring 0..8
}

# ---------------------------------------------------------------- threads

const THREADS_Q = r#'
query($owner:String!, $name:String!, $pr:Int!, $after:String) {
  repository(owner:$owner, name:$name) { pullRequest(number:$pr) {
    headRefOid title
    reviewThreads(first:100, after:$after) {
      pageInfo { hasNextPage endCursor }
      nodes { id isResolved isOutdated path line originalLine subjectType resolvedBy { login }
        comments(first:50) { nodes {
          databaseId author { login } createdAt body
          pullRequestReview { databaseId } originalCommit { oid } } } } } } } }
'#

# {meta, threads}: the PR's head and title, and every review thread.
def fetch-threads [repo: string, pr: int]: nothing -> record {
    let owner_name = $repo | split row "/"
    mut nodes = []
    mut after: any = null
    mut meta: any = null
    loop {
        let vars = {owner: $owner_name.0, name: $owner_name.1, pr: $pr, after: $after}
        let d = (gql $THREADS_Q $vars).repository.pullRequest
        $nodes ++= $d.reviewThreads.nodes
        $meta = $d
        if not $d.reviewThreads.pageInfo.hasNextPage { break }
        $after = $d.reviewThreads.pageInfo.endCursor
    }
    {meta: $meta, threads: $nodes}
}

# {meta, threads, files} for check, preview and plan.
def pr-data [repo: string, pr: int]: nothing -> record {
    let t = fetch-threads $repo $pr
    {meta: $t.meta, threads: $t.threads, files: (paged $"repos/($repo)/pulls/($pr)/files")}
}

# A thread by node id (PRRT_...) or by its first comment's id.
def thread-for [ref: any, threads: list]: nothing -> any {
    if $ref == null { return null }
    let s = $ref | into string
    if ($ref | describe) == "string" and not ($s =~ '^\d+$') {
        return ($threads | where id == $s | get -o 0)
    }
    let id = $s | into int
    $threads | where {|t| ($t.comments.nodes | get -o 0.databaseId) == $id } | get -o 0
}

def viewer []: nothing -> string {
    (gh-api [user]).login
}

def main [] {
    print -e "usage: nu -n gh_review.nu (threads|check|preview|plan) ...; see --help on each"
    exit 2
}

# Commits, reviews, review threads (with replies) and issue comments of a PR.
def "main threads" [
    --repo: string = "nushell/nushell"
    --pr: int
    --full # print whole comment bodies instead of one-line snippets
    --since: string # mark the commits after SHA (the head the last review checked)
    --json
] {
    if $pr == null { die "--pr is required" }
    let ft = fetch-threads $repo $pr
    let threads = $ft.threads
    let reviews = paged $"repos/($repo)/pulls/($pr)/reviews"
    let issue = paged $"repos/($repo)/issues/($pr)/comments"
    let commits = paged $"repos/($repo)/pulls/($pr)/commits"
    if $json {
        let all = {
            head: $ft.meta.headRefOid, commits: $commits, reviews: $reviews, threads: $threads
            issue_comments: $issue
        }
        print ($all | to json --indent 1)
        return
    }
    let text = if $full {
        {|b| "\n      " + ($b | default "" | str trim | str replace -a "\n" "\n      ") }
    } else {
        {|b| snippet $b }
    }
    print $"head ($ft.meta.headRefOid)  \(($commits | length) commits\)"
    mut since_sha = $since
    if $since_sha == null {
        # Default: the head the user's latest review was posted on.
        let me = viewer
        let mine = $reviews | where {|r| $r.user?.login? == $me and ($r.commit_id? | is-not-empty) }
        if ($mine | is-not-empty) {
            $since_sha = ($mine | last | get commit_id | short $in)
            print $"($me)'s latest review was on ($since_sha)"
        }
    }
    let shas = $commits | get sha
    let since_idx = if $since_sha == null {
        null
    } else {
        let s = $since_sha
        $shas | enumerate | where {|e| $e.item | str starts-with $s } | get -o 0.index
    }
    if $since_sha != null and $since_idx == null {
        print $"($since_sha) isn't one of the PR's commits: the branch was force-pushed, so the whole diff is new"
    } else if $since_sha != null {
        print $"(($shas | length) - $since_idx - 1) commits after ($since_sha)"
    }
    for e in ($commits | enumerate) {
        let c = $e.item
        let new = if $since_idx != null and $e.index > $since_idx { " NEW" } else { "" }
        let subject = $c.commit.message | lines | get -o 0 | default ""
        print $"- (short $c.sha) ($c.commit.committer.date)($new): ($subject)"
    }
    print $"\n## reviews \(($reviews | length)\)"
    for r in $reviews {
        let when = $r.submitted_at? | default ""
        print $"- ($r.id) ($r.user?.login?) ($r.state) on (short $r.commit_id?) ($when): (snippet $r.body? 120)"
    }
    let open = $threads | where {|t| not $t.isResolved } | length
    print $"\n## review threads \(($threads | length); ($open) unresolved\)"
    for t in $threads {
        let cs = $t.comments.nodes
        let first = $cs | get -o 0 | default {}
        mut state = if $t.isResolved { $"RESOLVED by ($t.resolvedBy?.login? | py-none)" } else { "open" }
        if $t.isOutdated { $state += ",outdated" }
        let loc = $"($t.path):($t.line | default $t.originalLine | default 'file')"
        let who = $first.author?.login? | py-none
        let review = $first.pullRequestReview?.databaseId? | py-none
        print (
            $"- ($t.id) [($state)] ($loc) first=($first.databaseId? | py-none) by ($who) review=($review) "
            + $"sev=(sev-of $first.body?): (title-of $first.body?)"
        )
        if $full and ($first | is-not-empty) {
            print $"    (do $text $first.body)"
        }
        for c in ($cs | skip 1) {
            print $"    ↳ ($c.databaseId) ($c.author?.login? | py-none) ($c.createdAt): (do $text $c.body)"
        }
    }
    print $"\n## issue comments \(($issue | length)\)"
    for c in $issue {
        print $"- ($c.id) ($c.user.login) ($c.created_at): (do $text $c.body)"
    }
}

# A missing value printed the way Python prints None.
def py-none []: any -> string {
    if $in == null { "None" } else { $in | into string }
}

# ---------------------------------------------------------------- check

def load-findings [path: string]: nothing -> record {
    let raw = try { open --raw $path | decode utf-8 } catch {|e| die $"($path): ($e.msg)" }
    mut doc = try { $raw | from json } catch {|e| die $"($path): ($e.msg)" }
    for k in [findings resolve keep] {
        if $k not-in ($doc | columns) { $doc = $doc | insert $k [] }
    }
    let required = [repo pr sha] ++ (if ($doc.findings | is-not-empty) { [summary footer] } else { [] })
    for k in $required {
        if $k not-in ($doc | columns) { die $"($path): missing key (py-repr $k)" }
    }
    if "heading" not-in ($doc | columns) { $doc = $doc | insert heading "Changes recommended" }
    $doc
}

def kind [f: record]: nothing -> string {
    if $f.subject? == "file" { "file" } else { "line" }
}

# Paragraphs that open with bold text, outside code fences: each reads as a second point in one comment.
def stacked-points [text: any]: nothing -> list<string> {
    let prose = $text | default "" | str replace -ar '(?ms)^```.*?^```' ''
    $prose | parse -r '(?:\A|\n[ \t]*\n)[ \t]*(\*\*[^*\n]+\*\*)' | each { get capture0 }
}

# RIGHT-side line numbers that appear in the patch's hunks (added or context lines).
def commentable-lines [patch: any]: nothing -> list<int> {
    mut out = []
    mut right = 0
    for raw in ($patch | default "" | lines) {
        if ($raw | str starts-with "@@") {
            let m = $raw | parse -r '^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@'
            if ($m | is-not-empty) {
                $right = ($m.0.capture0 | into int)
                continue
            }
        }
        if ($raw | str starts-with "+") or ($raw | str starts-with " ") {
            $out ++= [$right]
            $right += 1
        }
        # '-' lines and '\ No newline' markers don't advance the right side
    }
    $out
}

def ranges [nums: list<int>]: nothing -> string {
    mut out = []
    for n in ($nums | uniq | sort) {
        if ($out | is-not-empty) and $n == ($out | last | get 1) + 1 {
            let lo = $out | last | get 0
            $out = ($out | drop 1) ++ [[$lo $n]]
        } else {
            $out ++= [[$n $n]]
        }
    }
    $out | each {|r| if $r.0 != $r.1 { $"($r.0)-($r.1)" } else { $"($r.0)" } } | str join ", "
}

# Problems visible in the file alone, before anything is fetched.
def file-problems [doc: record]: nothing -> list<string> {
    mut errs = []
    let titles = $doc.findings | each {|f| $f.title? }
    for t in ($titles | uniq --repeated) {
        $errs ++= [$"title used twice \(the overview names threads by title\): (py-repr $t)"]
    }
    if ($doc.sha | into string | str length) != 40 {
        $errs ++= [$"sha must be the full 40-char head sha, got (py-repr $doc.sha)"]
    }
    for e in ($doc.findings | enumerate) {
        let i = $e.index + 1
        let f = $e.item
        let old_key = [reply_to follows] | where {|k| $k in ($f | columns) } | get -o 0
        if $old_key != null {
            # A point an existing thread already makes is never posted again, as a reply or as a new thread:
            # the open thread says it, and repeating it badgers the author.
            let old = $f | get $old_key
            $errs ++= [(
                $"finding ($i) \((py-repr $f.title?)\): thread ($old) already makes this point. Post nothing "
                + $"about it: drop the finding and put thread ($old) on 'keep' \(the plan reopens it if it was resolved\)"
            )]
            continue
        }
        for k in [sev title text path] {
            if ($f | get -o $k | is-empty) { $errs ++= [$"finding ($i): missing (py-repr $k)"] }
        }
        if $f.sev? not-in $SEVS {
            $errs ++= [$"finding ($i): sev must be one of \('high', 'medium', 'low'\), got (py-repr $f.sev?)"]
        }
        if (kind $f) == "line" and ($f.line? | describe) != "int" {
            $errs ++= [$"finding ($i): a line finding needs an int 'line' \(or \"subject\": \"file\"\)"]
        }
        for lead in (stacked-points $f.text?) {
            $errs ++= [(
                $"finding ($i) \((py-repr $f.title?)\): the paragraph opening with ($lead) reads as a second "
                + "point. One point per thread: split it into its own finding, or drop the bold if it "
                + "is the same point"
            )]
        }
    }
    $errs
}

# Problems against the PR as it is now: head, threads and diff hunks.
def pr-problems [doc: record, pd: record]: nothing -> list<string> {
    let head = $pd.meta.headRefOid
    if $head != $doc.sha {
        # The files endpoint only serves the current head's diff, so line checks would be against the wrong tree.
        return [$"PR head is (short $head), findings are for (short $doc.sha): recheck the findings on the new head"]
    }
    mut errs = []
    mut seen = []
    for label in [resolve keep] {
        for r in ($doc | get $label) {
            let t = thread-for $r.thread? $pd.threads
            let prior = if $t == null { null } else { $seen | where id == $t.id | get -o 0.label }
            if $t == null {
                $errs ++= [$"($label) (py-repr $r.thread?): no review thread with that first-comment id or node id"]
            } else if $prior != null and $prior != $label {
                $errs ++= [$"($label) (py-repr $r.thread?): the same thread is also on (py-repr $prior)"]
            } else {
                $seen ++= [{id: $t.id, label: $label}]
            }
            if ($r.why? | is-empty) {
                $errs ++= [$"($label) (py-repr $r.thread?): give the reason in 'why'"]
            }
        }
    }
    for e in ($doc.findings | enumerate) {
        let i = $e.index + 1
        let f = $e.item
        let file = $pd.files | where filename == $f.path | get -o 0
        if $file == null {
            $errs ++= [(
                $"finding ($i) \((py-repr $f.title)\): ($f.path) isn't changed in this PR; anchor it on a "
                + "changed line it is about (e.g. the `use` line that brings the API in)"
            )]
            continue
        }
        if (kind $f) == "file" { continue }
        let ok = commentable-lines $file.patch?
        let want = [$f.start_line? $f.line] | compact
        if not ($want | all {|n| $n in $ok }) {
            let commentable = ranges $ok | if ($in | is-empty) { "none" } else { $in }
            $errs ++= [(
                $"finding ($i) \((py-repr $f.title)\): ($f.path):($f.line) is outside the diff hunks "
                + $"\(commentable: ($commentable)\); pick a changed line the finding is about, "
                + "or set \"subject\": \"file\""
            )]
        }
    }
    $errs
}

# Print `check`'s verdict: the problems, or the `ok:` counts line.
def report-check [doc: record, errs: list<string>] {
    if ($errs | is-not-empty) {
        print ($errs | each {|e| $"- ($e)" } | str join "\n")
        return
    }
    let n = $SEVS | each {|s| {sev: $s, n: ($doc.findings | where sev == $s | length)} } | transpose -r -d
    let lines = $doc.findings | where {|f| (kind $f) == "line" } | length
    let files = ($doc.findings | length) - $lines
    print (
        $"ok: ($doc.findings | length) findings \(($n.high)H/($n.medium)M/($n.low)L; "
        + $"($lines) line, ($files) file-level\), ($doc.resolve | length) to resolve, "
        + $"($doc.keep | length) kept open, on (short $doc.sha)"
    )
}

# {errs, pd}: every problem `check` reports, and the PR data when it was fetched.
def problems [doc: record]: nothing -> record {
    let errs = file-problems $doc
    if ($errs | is-not-empty) { return {errs: $errs, pd: null} }
    let pd = pr-data $doc.repo $doc.pr
    {errs: (pr-problems $doc $pd), pd: $pd}
}

# Validate a findings file against the PR head, diff and threads.
def "main check" [findings: string] {
    let doc = load-findings $findings
    let p = problems $doc
    report-check $doc $p.errs
    if ($p.errs | is-not-empty) { exit 1 }
}

# ---------------------------------------------------------------- bodies

# The thread's body. No severity badge: Copilot's icons would make a review under the user's name read
# as Copilot's, so the wording carries the severity. `sev-of` still reads them in others' threads.
def comment-body [f: record, doc: record]: nothing -> string {
    mut body = "**" + $f.title + "**\n\n" + ($f.text | str trim)
    if (kind $f) == "file" and ($f.line? | is-not-empty) {
        let start = $f.start_line? | default $f.line
        let anchor = if $start != $f.line { $"#L($start)-L($f.line)" } else { $"#L($start)" }
        $body += $"\n\nhttps://github.com/($doc.repo)/blob/($doc.sha)/($f.path)($anchor)"
    }
    $body
}

# The 'Review overview' body: summary, a counts line, one line per finding led by its severity,
# High→Low, and the footer saying what was checked on which head.
#
# The lines name the threads by title without linking them: the body is written when the review is
# created, before its comments have ids, and no MCP tool edits it afterwards.
def overview [doc: record]: nothing -> string {
    let items = $SEVS | each {|s| $doc.findings | where sev == $s } | flatten
    let lines = $items | each {|f| $"- ($f.sev | str capitalize): ($f.title)" } | str join "\n"
    let counts = $SEVS | each {|s| $"($items | where sev == $s | length) ($s)" } | str join " · "
    (
        "## Review overview\n\n### " + $doc.heading + "\n\n" + ($doc.summary | str trim) + "\n\n"
        + "**Findings:** " + $counts + "\n\n" + $lines + "\n\n" + ($doc.footer | str trim)
    )
}

# ---------------------------------------------------------------- preview

const PAGE_CSS = r#'
:root { --bg:#ffffff; --fg:#1f2328; --muted:#59636e; --border:#d1d9e0; --soft:#f6f8fa; --new:#dafbe1; --newfg:#1a7f37;
  --del:#ffebe9; --delfg:#cf222e; --hunk:#ddf4ff; --pill-r:#8250df; --pill-u:#9a6700; --pill-n:#0969da; }
@media (prefers-color-scheme: dark) { :root { --bg:#0d1117; --fg:#f0f6fc; --muted:#9198a1; --border:#3d444d; --soft:#151b23;
  --new:#12261e; --newfg:#3fb950; --del:#25171c; --delfg:#f85149; --hunk:#121d2f; --pill-r:#ab7df8; --pill-u:#d29922; --pill-n:#4493f8; } }
* { box-sizing: border-box; }
body { margin:0; background:var(--bg); color:var(--fg); font:14px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI","Noto Sans",Helvetica,Arial,sans-serif; }
main { max-width: 900px; margin: 0 auto; padding: 24px 16px 64px; }
h1 { font-size: 24px; font-weight: 400; margin: 0 0 4px; } h1 .num { color: var(--muted); }
.sub { color: var(--muted); margin-bottom: 8px; }
.banner { border:1px solid var(--pill-u); border-radius:6px; padding:8px 12px; margin:16px 0 24px; color:var(--pill-u); }
h2.sec { font-size: 16px; margin: 32px 0 12px; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
.box { border:1px solid var(--border); border-radius:6px; margin: 0 0 16px; overflow:hidden; background:var(--bg); }
.boxhead { background:var(--soft); border-bottom:1px solid var(--border); padding:8px 12px; color:var(--muted); font-size:13px;
  display:flex; gap:8px; align-items:center; flex-wrap:wrap; }
.boxhead b { color: var(--fg); } .boxhead code { font-size:12px; color:var(--fg); }
.comment { padding: 12px 16px; border-top: 1px solid var(--border); } .comment:first-of-type { border-top: 0; }
.comment.new { box-shadow: inset 3px 0 0 var(--newfg); }
.who { font-size:13px; color:var(--muted); margin-bottom:6px; } .who b { color:var(--fg); }
.markdown-body { background: transparent !important; font-size: 14px; }
.why { padding: 10px 16px; border-bottom: 1px solid var(--border); background: var(--soft); }
.why > b { font-size: 13px; }
.pill { font-size:12px; font-weight:600; border:1px solid currentColor; border-radius:2em; padding:0 8px; }
.pill.resolve { color:var(--pill-r); } .pill.unresolve { color:var(--pill-u); } .pill.new { color:var(--newfg); } .pill.open { color:var(--pill-n); }
table.diff { width:100%; border-collapse:collapse; font:12px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace; }
table.diff td { padding:0 8px; white-space:pre-wrap; word-break:break-all; vertical-align:top; }
table.diff td.ln { width:1%; min-width:40px; color:var(--muted); text-align:right; user-select:none; }
tr.add td { background:var(--new); } tr.rem td { background:var(--del); } tr.hunk td { background:var(--hunk); color:var(--muted); }
tr.target td { outline: 1px solid var(--pill-u); }
details.old > summary { cursor:pointer; padding:8px 16px; color:var(--muted); font-size:13px; }
.empty { color: var(--muted); font-style: italic; }
'#

# Python's html.escape: & < > " ' as entities.
def esc [s: any]: nothing -> string {
    $s | into string | str replace -a "&" "&amp;" | str replace -a "<" "&lt;" | str replace -a ">" "&gt;"
    | str replace -a '"' "&quot;" | str replace -a "'" "&#x27;"
}

# GitHub's own GFM renderer, so badges, suggestions and links look the way they will once posted.
def gfm [repo: string, text: string]: nothing -> string {
    let r = {text: $text, mode: "gfm", context: $repo} | to json -r | ^gh api markdown --input - | complete
    if $r.exit_code != 0 { die $"gh api markdown failed:\n($r.stderr)" }
    $r.stdout
}

# [{text, html}] for every body the page shows, rendered up front in parallel: each render is one
# GitHub round trip. If a long recheck ever hits GitHub's secondary rate limit (a 403 from
# `gh api markdown`), drop to 4 threads.
def prerender [repo: string, texts: list]: nothing -> list {
    $texts | compact | where {|t| $t != "" } | uniq
    | par-each --keep-order --threads 8 {|t| {text: $t, html: (gfm $repo $t)} }
}

# CTX: {repo, md}, where md is prerender's cache.
def render-md [ctx: record, text: string]: nothing -> string {
    let hit = $ctx.md | where text == $text | get -o 0.html
    let html = if $hit == null { gfm $ctx.repo $text } else { $hit }
    '<div class="markdown-body">' + $html + '</div>'
}

# The hunk lines GitHub shows above an inline comment: a few lines before the commented range, then the range.
def diff-excerpt [patch: any, start: int, end: int, context: int = 4]: nothing -> string {
    mut rows = []
    mut left = 0
    mut right = 0
    mut hunk: any = null
    for raw in ($patch | default "" | lines) {
        if ($raw | str starts-with "@@") {
            let m = $raw | parse -r '^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@'
            if ($m | is-not-empty) {
                $left = ($m.0.capture0 | into int)
                $right = ($m.0.capture1 | into int)
                $hunk = $raw
                continue
            }
        }
        if ($raw | str starts-with "-") {
            $rows ++= [{cls: "rem", l: $left, r: null, raw: $raw, hunk: $hunk}]
            $left += 1
        } else if ($raw | str starts-with "+") {
            $rows ++= [{cls: "add", l: null, r: $right, raw: $raw, hunk: $hunk}]
            $right += 1
        } else if ($raw | str starts-with " ") {
            $rows ++= [{cls: "ctx", l: $left, r: $right, raw: $raw, hunk: $hunk}]
            $left += 1
            $right += 1
        }
    }
    let idx = $rows | enumerate | where {|e| $e.item.r != null and $e.item.r >= $start and $e.item.r <= $end } | get index
    if ($idx | is-empty) { return '<p class="comment empty">(line not in the diff)</p>' }
    let first = $idx | first
    let target_hunk = ($rows | get $first).hunk
    mut lo = [0 ($first - $context)] | math max
    while $lo < $first and ($rows | get $lo).hunk != $target_hunk { $lo += 1 }
    let head = (
        '<tr class="hunk"><td class="ln"></td><td class="ln"></td><td>' + (esc ($target_hunk | default ""))
        + '</td></tr>'
    )
    let body = $rows | slice $lo..($idx | last) | each {|row|
        let tgt = if $row.r != null and $row.r >= $start and $row.r <= $end { " target" } else { "" }
        (
            '<tr class="' + $row.cls + $tgt + '"><td class="ln">' + ($row.l | default "" | into string)
            + '</td><td class="ln">' + ($row.r | default "" | into string) + '</td><td>' + (esc $row.raw)
            + '</td></tr>'
        )
    } | str join
    '<table class="diff">' + $head + $body + '</table>'
}

def comment-html [ctx: record, author: any, body: string, when: string = "", --new]: nothing -> string {
    let tag = if $new { ' <span class="pill new">new</span>' } else { "" }
    (
        '<div class="comment' + (if $new { " new" } else { "" }) + '"><div class="who"><b>'
        + (esc ($author | default "?")) + '</b> ' + (esc $when) + $tag + '</div>' + (render-md $ctx $body)
        + '</div>'
    )
}

# An existing thread as GitHub shows it, with the action this run takes on it and (for a resolve) why.
def thread-html [ctx: record, t: record, pill: string, why: string, why_label: string]: nothing -> string {
    let cs = $t.comments.nodes
    let loc = $"($t.path):($t.line | default $t.originalLine | default 'file')"
    let state = if $t.isResolved { "resolved" } else { "open" }
    let old = $cs | each {|c|
        let when = $c.createdAt | str substring 0..15 | str replace -a "T" " "
        comment-html $ctx $c.author?.login? $c.body $when
    } | str join
    let reason = if ($why | is-empty) { "" } else {
        '<div class="why"><b>' + $why_label + ':</b>' + (render-md $ctx $why) + '</div>'
    }
    let starter = if ($cs | is-empty) { "?" } else { $cs.0.author?.login? | default "?" }
    let title = if ($cs | is-empty) { "" } else { title-of $cs.0.body }
    (
        '<div class="box"><div class="boxhead"><code>' + (esc $loc) + '</code> · now ' + $state + ' · '
        + 'started by ' + (esc $starter) + ' ' + $pill + '<b>' + (esc $title) + '</b></div>' + $reason
        + '<details class="old" open><summary>' + ($cs | length | into string) + ' earlier comment(s)</summary>'
        + $old + '</details></div>'
    )
}

# Write a self-contained GitHub-style page of everything the plan would send.
# ITEMS: [{kind, path, line, start_line, body}]; resolve/keep: [{thread, why}].
def render-preview [
    doc: record, pd: record, items: list, overview_md: any, user: string, out: string
] {
    let shown = $doc.resolve ++ $doc.keep | each {|r| thread-for $r.thread? $pd.threads } | compact
    let texts = (
        [$overview_md] ++ ($items | get -o body | default []) ++ ($doc.resolve ++ $doc.keep | each {|r| $r.why? })
        ++ ($shown | each {|t| $t.comments.nodes | get body } | reduce -f [] {|it, acc| $acc ++ $it })
    )
    let ctx = {repo: $doc.repo, md: (prerender $doc.repo $texts)}
    let css = if ($CSS | path exists) { open --raw $CSS | decode utf-8 } else { "" }
    mut parts = [
        ('<h1>' + (esc $pd.meta.title) + ' <span class="num">#' + ($doc.pr | into string) + '</span></h1>')
        ('<div class="sub">' + (esc $doc.repo) + ' · head <code>' + (short $doc.sha) + '</code></div>')
        '<div class="banner">Preview: nothing here has been sent to GitHub.</div>'
        '<h2 class="sec">Review body</h2>'
    ]
    if $overview_md != null {
        $parts ++= [(
            '<div class="box"><div class="boxhead"><b>' + (esc $user) + '</b> reviewed · Comment</div>'
            + (comment-html $ctx $user $overview_md --new) + '</div>'
        )]
    } else {
        $parts ++= ['<p class="empty">No review would be posted.</p>']
    }
    $parts ++= [$"<h2 class=\"sec\">New threads \(($items | length)\)</h2>"]
    for f in $items {
        # A non-int line is already a `check` problem; the preview still renders the rest.
        let excerpt = if $f.kind == "file" or ($f.line | describe) != "int" {
            '<p class="comment empty">File-level comment</p>'
        } else {
            let patch = $pd.files | where filename == $f.path | get -o 0.patch
            diff-excerpt $patch ($f.start_line | default $f.line) $f.line
        }
        let at = if $f.line == null { "" } else { ":" + ($f.line | into string) }
        $parts ++= [(
            '<div class="box"><div class="boxhead"><code>' + (esc $f.path) + $at + '</code>'
            + '<span class="pill new">new thread</span></div>' + $excerpt + (comment-html $ctx $user $f.body --new)
            + '</div>'
        )]
    }
    if ($items | is-empty) { $parts ++= ['<p class="empty">None.</p>'] }
    let sections = [
        {label: "Threads to resolve", rows: $doc.resolve, cls: "resolve"}
        {label: "Threads kept open, no new comment", rows: $doc.keep, cls: "keep"}
    ]
    for s in $sections {
        $parts ++= [$"<h2 class=\"sec\">($s.label) \(($s.rows | length)\)</h2>"]
        for r in $s.rows {
            let t = thread-for $r.thread? $pd.threads
            if $t == null {
                $parts ++= [('<p class="empty">' + (esc $r.thread?) + ': no such thread</p>')]
                continue
            }
            let pill = if $s.cls == "resolve" {
                '<span class="pill resolve">will resolve</span>'
            } else if $t.isResolved {
                '<span class="pill unresolve">will unresolve</span>'
            } else {
                '<span class="pill open">stays open</span>'
            }
            let label = if $s.cls == "keep" { "What's still missing" } else { "Why it is addressed" }
            $parts ++= [(thread-html $ctx $t $pill ($r.why? | default "") $label)]
        }
        if ($s.rows | is-empty) { $parts ++= ['<p class="empty">None.</p>'] }
    }
    let page = (
        '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" '
        + 'content="width=device-width, initial-scale=1"><title>Review preview #' + ($doc.pr | into string)
        + '</title><style>' + $css + "\n" + $PAGE_CSS + '</style></head><body><main>' + ($parts | str join)
        + '</main></body></html>'
    )
    $page | save -f $out
    print $"preview: ($out)"
}

def preview-from-findings [doc: record, pd: record, out: string, user: string] {
    let items = $doc.findings | each {|f|
        {kind: (kind $f), path: $f.path?, line: $f.line?, start_line: $f.start_line?, body: (comment-body $f $doc)}
    }
    let md = if ($items | is-empty) { null } else { overview $doc }
    render-preview $doc $pd $items $md $user $out
}

# Render what would be posted, GitHub-style, sending nothing.
def "main preview" [findings: string, --out: string] {
    if $out == null { die "--out is required" }
    let doc = load-findings $findings
    preview-from-findings $doc (pr-data $doc.repo $doc.pr) $out (viewer)
}

# ---------------------------------------------------------------- plan

# The MCP calls that carry out a findings file, in order. `pull_request_review_write` and
# `add_comment_to_pending_review` build one pending review that the user submits; resolving and
# unresolving go out at once.
def plan-calls [doc: record, threads: list]: nothing -> list {
    let owner_name = $doc.repo | split row "/"
    let pr = {owner: $owner_name.0, repo: $owner_name.1, pullNumber: $doc.pr}
    let create = if ($doc.findings | is-empty) { [] } else {
        let args = $pr | merge {method: "create", commitID: $doc.sha, body: (overview $doc)}
        [{tool: "pull_request_review_write", args: $args}]
    }
    let comments = $doc.findings | each {|f|
        let body = comment-body $f $doc
        let place = if (kind $f) == "file" {
            {path: $f.path, subjectType: "FILE", body: $body}
        } else {
            let at = {path: $f.path, subjectType: "LINE", line: $f.line, side: "RIGHT", body: $body}
            if ($f.start_line? | is-not-empty) and $f.start_line != $f.line {
                $at | merge {startLine: $f.start_line, startSide: "RIGHT"}
            } else { $at }
        }
        {tool: "add_comment_to_pending_review", args: ($pr | merge $place)}
    }
    # A thread that isn't fixed gets no new comment; it is only reopened when someone resolved it.
    let state = [[rows method from]; [$doc.resolve resolve_thread false] [$doc.keep unresolve_thread true]]
    let moves = $state | each {|s|
        $s.rows | each {|r| {why: $r.why, t: (thread-for $r.thread $threads)} }
        | where {|r| $r.t.isResolved == $s.from }
        | each {|r|
            {tool: "pull_request_review_write", args: ($pr | merge {method: $s.method, threadId: $r.t.id}), why: $r.why}
        }
    } | flatten
    $create ++ $comments ++ $moves
}

# Check a findings file, then write the MCP calls that post it and a preview; sends nothing.
def "main plan" [findings: string, --out: string] {
    if $out == null { die "--out is required" }
    let doc = load-findings $findings
    let p = problems $doc
    report-check $doc $p.errs
    if ($p.errs | is-not-empty) { exit 1 }
    mkdir $out
    let calls = plan-calls $doc $p.pd.threads
    let server = if ($doc.repo | str starts-with "nushell/") { "github-nushell" } else { "plugin_github_github" }
    let plan_file = $out | path join plan.json
    {server: $server, calls: $calls} | to json --indent 1 | save -f $plan_file
    preview-from-findings $doc $p.pd ($out | path join preview.html) (viewer)
    let comments = $calls | where tool == "add_comment_to_pending_review" | length
    let methods = $calls | each {|c| $c.args.method? }
    let resolves = $methods | where $it == "resolve_thread" | length
    let unresolves = $methods | where $it == "unresolve_thread" | length
    print (
        $"plan: ($calls | length) calls on mcp__($server)__*: ($comments) pending comments, "
        + $"($resolves) resolves, ($unresolves) unresolves; wrote ($plan_file)"
    )
}
