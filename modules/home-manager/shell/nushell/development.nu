# Development environment setup and utilities

# Detect dev shell and direnv
def detectDevEnv [] {
    let has_direnv = ('.envrc' | path exists)
    let has_flake = ('flake.nix' | path exists)
    let dev_shell = if $has_flake and not $has_direnv {
        # hasAttr, so the probe names the shell without instantiating it.
        let probe = (^nix eval .#devShells.x86_64-linux --apply 'builtins.hasAttr "dev"' | complete)
        if $probe.exit_code == 0 and ($probe.stdout | str trim) == "true" {
            ".#dev"
        } else {
            ".#default"
        }
    } else {
        ""
    }
    { has_direnv: $has_direnv, has_flake: $has_flake, dev_shell: $dev_shell }
}

# One word for sh, whatever is in it: the strings built below go
# through `sh -c`, and a directory name may hold spaces or worse.
def shq [word: string] {
    let q = (char single_quote)
    $q + ($word | str replace --all $q $"($q)\\($q)($q)") + $q
}

# Open the terminal in a directory and run a command there. `cmd` is
# sh text, the directory is not.
def termIn [cwd: string, cmd: string] {
    $"@terminalBin@ @workingDirFlag@=(shq $cwd) @execFlag@ ($cmd)"
}

# Build a terminal command string with optional dev shell wrapping
def termCmd [cwd: string, dev_env: record, exec_args: string] {
    if $dev_env.has_direnv or not $dev_env.has_flake {
        termIn $cwd $exec_args
    } else {
        termIn $cwd $"nix develop ($dev_env.dev_shell) -c ($exec_args)"
    }
}

# Build a claude terminal command string. No local dev shell around
# it: `claude` crosses into the sandbox (security/claude-enter.nu),
# which finds its checkout of this repo and builds its own.
def claudeCmd [cwd: string] {
    termIn $cwd "claude"
}

# Niri development layout setup
# Layout: left tabbed column = helix + shell, right column = claude
# Typst: left tabbed column = zathura + typst watch, right tabbed column = helix + claude
def niriDevSetup [] {
    let cwd = $env.PWD
    let dev_env = detectDevEnv
    let is_typst = (glob *.typ | length) > 0

    if $is_typst {
        print "Setting up Niri typst layout..."
    } else {
        print "Setting up Niri development layout..."
    }

    # Tabbed display on the original terminal's column. Set, not
    # toggled: columns are tabbed by default now (desktop/niri.nix),
    # and a toggle would undo that.
    ^niri msg action set-column-display tabbed

    if $is_typst {
        # typst watch goes up first so main.pdf exists when zathura opens
        ^niri msg action spawn -- sh -c (termCmd $cwd $dev_env $"typst watch (shq $"($cwd)/main.typ") (shq $"($cwd)/main.pdf")")
        sleep 500ms

        ^niri msg action spawn -- zathura ($cwd + "/main.pdf")
        sleep 500ms

        # Pair zathura with typst watch, zathura on top, then tab the column
        ^niri msg action consume-or-expel-window-left
        ^niri msg action move-window-up
        ^niri msg action set-column-display tabbed

        # Park that column left of the original terminal and focus back to it
        ^niri msg action move-column-left
        ^niri msg action focus-column-right

        # Claude joins the original terminal's tabbed column, helix stays visible
        ^niri msg action spawn -- sh -c (claudeCmd $cwd)
        sleep 500ms
        ^niri msg action consume-or-expel-window-left
        ^niri msg action focus-window-up
    } else {
        # Spawn shell terminal (receives focus)
        ^niri msg action spawn -- sh -c (termCmd $cwd $dev_env "nu --login")
        sleep 500ms

        # Move shell into the tabbed column
        ^niri msg action consume-or-expel-window-left

        # Spawn Claude terminal as the right column
        ^niri msg action spawn -- sh -c (claudeCmd $cwd)
        sleep 500ms

        # Focus back to left column, top window (original terminal for helix)
        ^niri msg action focus-column-left
        ^niri msg action focus-window-up
    }

    if $dev_env.has_direnv or not $dev_env.has_flake {
        ^sh -c 'exec hx .'
        cd $cwd
        nu --login
    } else {
        ^nix develop ($dev_env.dev_shell) -c sh -c 'exec hx .'
        cd $cwd
        nu --login
    }
}

# The nixos checkout this machine was last switched from, or null.
# `flake` records it by pointing @liveLink@ at <checkout>/live. A
# link into the store is the activation fallback and names no checkout,
# so the search then goes up from the current directory.
def flakeCheckout []: nothing -> any {
    let link = "@liveLink@"
    if ($link | path exists) {
        let target = ($link | path expand)
        if not ($target | str starts-with "/nix/store/") {
            return ($target | path dirname)
        }
    }
    mut dir = (pwd)
    loop {
        if ($dir | path join "flake.nix" | path exists) and ($dir | path join "live" | path exists) {
            return $dir
        }
        let parent = ($dir | path dirname)
        if $parent == $dir { return null }
        $dir = $parent
    }
}

# NixOS flake management (uses nh for nice diffs and colored output)
# Also supports: flake init <template> to scaffold a new project from this
# flake's `templates` output (sources under templates/ in the checkout)
def flake [
    action: string = "switch"                          # switch, boot, test, build, dry, update, rollback, init
    template?: string                                  # template name for init (e.g. rust-cli, rust-gui)
    --update (-u)                                      # update flake inputs first
    --dir (-d): string                                 # flake directory (default: the checkout last switched from)
    --remote (-r)                                      # build on homeserver, then pull via its cache
] {
    let flake_dir = if $dir != null { $dir | path expand } else { flakeCheckout }
    if $flake_dir == null {
        print $"(ansi red)No nixos checkout known on this machine.(ansi reset)"
        print "Run this inside the checkout or pass --dir; a switch from it is remembered."
        return
    }

    if $action == "init" {
        let templates_dir = ($flake_dir | path join "templates")
        if ($template == null) {
            print "Available templates:"
            ls $templates_dir | where type == dir | get name | each { |d| print $"  - ($d | path basename)" }
            return
        }
        let template_path = ($templates_dir | path join $template)
        if not ($template_path | path exists) {
            print $"(ansi red)Template '($template)' not found.(ansi reset)"
            print "Available templates:"
            ls $templates_dir | where type == dir | get name | each { |d| print $"  - ($d | path basename)" }
            return
        }
        # The templates are outputs of the root flake; templates/ itself
        # has no flake.nix, so it is only listed, never referenced.
        nix flake init --template $"($flake_dir)#($template)"
        print $"(ansi green)Initialized flake from template '($template)'.(ansi reset)"
        return
    }

    # Check for unstaged changes — flakes only see git-added files
    let not_added = (git -C $flake_dir diff --name-only | str trim)
    let untracked = (git -C $flake_dir ls-files --others --exclude-standard | str trim)
    let unadded = ([$not_added $untracked] | where ($it | is-not-empty) | str join "\n")
    if ($unadded | is-not-empty) {
        print $"(ansi yellow)Warning: these files are not staged and will be invisible to the flake:(ansi reset)"
        print ((ansi dark_gray) + $unadded + (ansi reset))
        let answer = (input $"(ansi yellow)Continue anyway? [y/N] (ansi reset)")
        if ($answer | str lowercase) != "y" {
            print "Aborted."
            return
        }
    }

    if $update or $action == "update" {
        print $"(ansi cyan)Updating flake inputs...(ansi reset)"
        nix flake update --flake $flake_dir
        if $action == "update" {
            return
        }
    }

    if $action == "rollback" {
        print $"(ansi yellow)Rolling back to previous generation...(ansi reset)"
        sudo nixos-rebuild switch --rollback
        return
    }

    # Push-build-pull: ship the staged tree plus every locked input to
    # the homeserver's store, realise this host's toplevel there, then
    # let the local nh run below find it all in harmonia (port 5001,
    # see modules/system/core/nix-caches.nix) and only download +
    # activate. Evaluation happens on both ends, but nothing in the
    # config depends on self.rev, so both produce the same drv paths
    # and the substituter lookup hits. No sudo and no root ssh key: the
    # far side is the homeserver's `nix-remote` account (a trusted Nix
    # user and nothing else, see hosts/homeserver), reached with this
    # user's own key.
    if $remote {
        if $action not-in ["switch" "boot" "test" "build"] {
            print $"(ansi red)Remote build only supports: switch, boot, test, build(ansi reset)"
            return
        }
        let host = (sys host | get hostname)
        let builder = "nix-remote@homeserver"
        # gcroot on the homeserver so a later GC doesn't evict the
        # generation before another machine (or a reinstall) pulls it.
        # `~` is expanded by the remote shell, so this lands in
        # nix-remote's own home; nu leaves it literal.
        let out_link = $"~/.local/state/nix-builds/($host)"
        let archived = (try {
            print $"(ansi cyan)Copying flake source and inputs to homeserver...(ansi reset)"
            nix flake archive --to $"ssh-ng://($builder)" --json $flake_dir | from json
        } catch {
            print $"\n(ansi yellow)Copying to homeserver failed.(ansi reset)"
            null
        })
        if $archived == null { return }
        let src = ($archived | get path)
        print $"(ansi cyan)Building ($host) on homeserver...(ansi reset)"
        let built = (try {
            # -t: a tty on the far side keeps nix's progress bar and colors.
            ssh -t $builder $"mkdir -p ~/.local/state/nix-builds && nix build --print-build-logs --out-link ($out_link) 'path:($src)#nixosConfigurations.($host).config.system.build.toplevel'"
            true
        } catch {
            print $"\n(ansi yellow)Remote build interrupted or failed.(ansi reset)"
            false
        })
        if not $built { return }
        print $"(ansi cyan)Pulling from homeserver cache and running ($action) locally...(ansi reset)"
    }

    let nh_action = if $action == "dry" { "build" } else { $action }
    let nh_args = if $action == "dry" { ["--dry"] } else { [] }

    let done = (try {
        nh os $nh_action $flake_dir ...$nh_args
        true
    } catch {
        print $"\n(ansi yellow)Build interrupted or failed.(ansi reset)"
        false
    })

    # Record this checkout as the one the live config files are read
    # from (../live-config.nix). After the switch, so that activation
    # has already had its turn at the link. The link itself is never
    # `path expand`ed here: that would resolve it to its old target.
    let live = ($flake_dir | path join "live")
    if $done and $action in ["switch" "boot" "test"] and ($live | path exists) {
        let link = "@liveLink@"
        let moved = (not ($link | path exists)) or ($link | path expand) != ($live | path expand)
        ^ln -sfnT $live $link
        if $moved {
            print $"(ansi cyan)Live config now follows ($live)(ansi reset)"
        }
    }
}

# Enter nix develop shell in current terminal only
def enter [shell?: string] {
    # Check if .envrc exists - if so, direnv will handle it
    if ('.envrc' | path exists) {
        print "Using direnv environment (found .envrc)"
        # direnv will auto-load when we spawn a new shell
        nu --login
    } else if ($shell == "nu") {
        ^nix develop .#default -c nu --login
    } else if ($shell == null) {
        nix develop .#default
    } else {
        nix develop .#($shell)
    }
}

# Run the dev layout setup, which needs a niri session to drive
def compositorDevSetup [] {
    if ("NIRI_SOCKET" in $env) {
        niriDevSetup
    } else {
        print "No niri session detected (NIRI_SOCKET unset)"
    }
}

# Smart project development with automatic discovery
def dev [project?: string] {
    if ($project == null) {
        compositorDevSetup
    } else {
        let projects_dir = ("@projects@" | path expand)

        # Search for project in language subdirectories
        let found_project = (
            ls $projects_dir
            | where type == dir
            | get name
            | each { |lang_dir|
                let project_path = $"($lang_dir)/($project)"
                if ($project_path | path exists) {
                    $project_path
                } else {
                    null
                }
            }
            | compact
            | first
        )

        let work_dir = if ($project | path exists) {
            $project | path expand
        } else if ($found_project != null) {
            $found_project | path expand
        } else {
            let base = ("@projects@" | path expand)
            $"($base)/($project)" | path expand
        }
        cd $work_dir
        compositorDevSetup
    }
}

# The `[[package]]` stanza for reedline, blocks being blank-line separated
def reedlineBlock [lock: string] {
    let hits = ($lock | split row "\n\n" | where {|b| $b | str starts-with "[[package]]\nname = \"reedline\"\n" })
    if ($hits | is-empty) { "" } else { $hits | first }
}

def blockRev [block: string] {
    let revs = ($block | parse --regex '#(?<rev>[0-9a-f]{40})' | get rev)
    if ($revs | is-empty) { "?" } else { $revs | first | str substring 0..<7 }
}

# Move reedline's pin in the nushell repo to its branch head. A plain
# `cargo update -p reedline` also rewrites ~26 lines of windows-sys edges,
# since rustix, tempfile and friends accept `>=0.52, <0.62` and every lock
# rewrite collapses them onto the oldest locked version. That drift is
# unrelated to the bump, so keep reedline's block and drop the rest.
def bump-reedline [] {
    let repo = (^git rev-parse --show-toplevel | complete)
    let root = ($repo.stdout | str trim)
    if $repo.exit_code != 0 or ($root | path basename) != "nushell" {
        print $"(ansi red)Not in the nushell repo.(ansi reset)"
        return
    }

    cd $root
    let lock = ($root | path join "Cargo.lock")
    let old = (reedlineBlock (open --raw $lock))
    if ($old | is-empty) {
        print $"(ansi red)Cargo.lock has no git-pinned reedline.(ansi reset)"
        return
    }

    ^cargo update -p reedline
    let new = (reedlineBlock (open --raw $lock))

    ^git checkout -- $lock
    let patched = (open --raw $lock | str replace $old $new)
    $patched | save -f $lock

    if $old == $new {
        print $"(ansi yellow)reedline already at (blockRev $old)(ansi reset)"
    } else {
        print $"(ansi green)reedline (blockRev $old) -> (blockRev $new)(ansi reset)"
    }
}
