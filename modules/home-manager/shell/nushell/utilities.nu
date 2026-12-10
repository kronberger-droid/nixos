# Utility functions for various tasks

# Quick Q&A using Claude Haiku — pipe a question or pass directly.
# The question travels as an argument: for the primary user `claude`
# crosses into the sandbox through a pty (security/claude-enter.nu),
# which is no place to send a pipe.
def ask [question?: string] {
    let q = if ($question | is-not-empty) { $question } else { $in }
    claude -p --model haiku --system-prompt "Answer in 1-3 concise sentences. Be direct, no preamble." $q
}

# Kept from when `cl` was the sandbox launcher and `claude` ran here.
alias cl = claude

# Open helix in the Obsidian vault. `cd` is scoped to this function, so
# your shell's working dir is unchanged after you quit helix.
def vault [] {
    let dir = ("@vault@" | path expand)
    if not ($dir | path exists) {
        print $"(ansi red)Vault not found: ($dir)(ansi reset)"
        return
    }
    cd $dir
    hx .
}

# Devices Taildrop can reach right now (offline ones left out)
def send-targets [] {
    ^tailscale file cp --targets | lines | where $it !~ offline | split column "\t" ip name | get name
}

# Send files to one of your own devices over Taildrop: send nothing a.pdf
def send [
    device: string@send-targets   # device name from `tailscale status`
    ...files: path                # what to send
] {
    if ($files | is-empty) { error make {msg: "no files to send"} }
    ^tailscale file cp ...($files | path expand) $"($device):"
}

# Fetch what is waiting in Taildrop now. The taildrop-receive service does
# this on its own as files arrive; this is for a host without it.
def receive [] {
    ^tailscale file get --conflict=rename ($nu.home-dir | path join Downloads)
}

# Launch a GUI app detached from this shell — survives closing the terminal
def detach [...cmd: string] {
    ^setsid -f ...$cmd out> /dev/null err> /dev/null
}

# Open Obsidian on a folder, the current one by default. A folder inside
# a vault opens that vault. Any other folder becomes a new vault: the
# obsidian:// URI only reaches vaults Obsidian already lists, so the
# folder is added to that list first. Obsidian is a Flatpak that sees
# only the notes tree, ~/Projects and Downloads (apps/flatpak.nix).
def obsidian [dir: path = "."] {
    let app = "md.obsidian.Obsidian"
    let target = ($dir | path expand)
    if ($target | path type) != "dir" {
        error make {msg: $"not a directory: ($target)"}
    }
    let list = ($nu.home-dir | path join .var app $app config obsidian obsidian.json)
    if not ($list | path exists) {
        error make {msg: $"no vault list at ($list); start Obsidian once first"}
    }
    let state = (open --raw $list | from json)
    let vaults = ($state.vaults? | default {})

    # The nearest ancestor holding .obsidian, else the folder itself.
    let parts = ($target | path split)
    let root = (
        ($parts | length)..1
        | each {|n| $parts | first $n | path join }
        | where {|p| $p | path join .obsidian | path exists }
        | get 0?
        | default $target
    )

    let known = ($vaults | transpose id vault | where {|v| $v.vault.path == $root })
    let id = if ($known | is-not-empty) {
        $known.0.id
    } else {
        # A running Obsidian keeps the list in memory: it would not find
        # the new vault and would write the entry away on its next save.
        if $app in (^flatpak ps --columns=application | lines) {
            error make {msg: $"($root) is not a vault yet and Obsidian is running; quit it and run this again"}
        }
        let id = (random binary 8 | encode hex | str lowercase)
        let entry = {path: $root, ts: (date now | format date "%s%3f" | into int)}
        $state | upsert vaults ($vaults | insert $id $entry) | to json | save -f $list
        $id
    }
    detach flatpak run $app $"obsidian://open?vault=($id)"
}

# Pick a color from the screen with niri's built-in picker and copy the
# hex to the clipboard. Escape cancels; niri then prints null.
def color-picker [] {
    let picked = (niri msg -j pick-color | from json)
    if $picked == null { return }
    let rgb = ($picked.rgb | each {|c| $c * 255 | math round | into int })
    let hex = ($rgb
        | each {|c| $c | format number | get lowerhex | str substring 2.. | fill --alignment right --width 2 --character '0' }
        | str join
        | $"#($in)")
    $hex | wl-copy
    [[type value]; [RGB ($rgb | str join ', ')] [HEX $hex]]
}

# Watch every .typ file in a folder, optionally writing PDFs to a separate output dir.
# Each `typst watch` runs in the background; Ctrl+C stops them all.
def typst-watch-all [
    folder: path                       # folder containing .typ files
    --output (-o): path                # optional output folder for the .pdf files
] {
    let src = ($folder | path expand)
    if not ($src | path exists) {
        print $"Error: folder not found: ($src)"
        return
    }

    let out = if ($output | is-empty) { $src } else { $output | path expand }
    if not ($out | path exists) {
        mkdir $out
    }

    let files = (glob ($src | path join "*.typ"))
    if ($files | is-empty) {
        print $"No .typ files in ($src)"
        return
    }

    let pids = ($files | each { |f|
        let f_str = ($f | into string)
        let stem = ($f_str | path basename | str replace --regex '\.typ$' "")
        let pdf = ($out | path join $"($stem).pdf")
        print $"watching ($f_str) -> ($pdf)"
        job spawn { ^typst watch $f_str $pdf out> /dev/null err> /dev/null }
    })

    print "Press Ctrl+C to stop all watchers."
    try {
        loop { sleep 1sec }
    } catch {
        $pids | each { |id| try { job kill $id } }
        print "stopped."
    }
}

# Mount/unmount the IAP fileserver (VPN-gated) over sshfs.
# Connect the VPN *first*. reconnect + keepalive turn a VPN drop into a
# bounded I/O error and auto-recovery instead of an indefinite hang. The
# mountpoint lives under ~/Network so syncthing never scans it.
#   iap-server            mount (default)
#   iap-server unmount    unmount before dropping the VPN
#   iap-server unmount -f lazy-detach a wedged mount (connection died)
#   iap-server status     show whether it's mounted
#   iap-server connect    interactive ssh, e.g. to accept the host key once
def iap-server [
    action: string = "mount"   # mount, unmount, status, connect
    --force (-f)               # for unmount: lazy-detach a wedged mount
] {
    let host = "kronberger@iap-fileserver-1.iap.tuwien.ac.at"
    let remote = "/sph"
    let port = 10222
    let mountpoint = ("~/Network/iap-server" | path expand)
    let listed = (^mount | lines | where ($it | str contains $mountpoint) | is-not-empty)
    # A listed mount whose sshfs died (or whose link hangs) is stale, not mounted
    let mounted = $listed and ((^timeout 2 ls $mountpoint | complete).exit_code == 0)
    let stale = $listed and not $mounted

    match $action {
        "mount" => {
            if $mounted {
                print $"(ansi yellow)Already mounted at ($mountpoint)(ansi reset)"
                return
            }
            if $stale {
                fusermount3 -uz $mountpoint
                print $"(ansi yellow)Detached stale mount at ($mountpoint)(ansi reset)"
            }
            mkdir $mountpoint
            $"(open /run/secrets/sftp-password | str trim)(char newline)"
            | sshfs $"($host):($remote)" $mountpoint -o $"password_stdin,reconnect,ServerAliveInterval=15,ServerAliveCountMax=3,port=($port)"
            print $"(ansi green)Mounted ($host):($remote) -> ($mountpoint)(ansi reset)"
        }
        "unmount" => {
            if $force or $stale {
                fusermount3 -uz $mountpoint   # lazy: detach even while "busy"
                print $"(ansi green)Force-unmounted ($mountpoint)(ansi reset)"
            } else if not $mounted {
                print $"(ansi yellow)Not mounted: ($mountpoint)(ansi reset)"
            } else {
                fusermount3 -u $mountpoint
                print $"(ansi green)Unmounted ($mountpoint)(ansi reset)"
            }
        }
        "status" => {
            if $mounted {
                print $"(ansi green)mounted(ansi reset) at ($mountpoint)"
            } else if $stale {
                print $"(ansi red)stale(ansi reset) at ($mountpoint) \(run `iap-server` to remount)"
            } else {
                print $"(ansi yellow)not mounted(ansi reset)"
            }
        }
        "connect" => {
            ^ssh -p $port $host
        }
        _ => {
            print $"(ansi red)Unknown action '($action)'(ansi reset)"
            print "Usage: iap-server [mount | unmount | status | connect]  (unmount -f to force)"
        }
    }
}
