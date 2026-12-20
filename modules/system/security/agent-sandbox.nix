# Sandboxing for agent runtimes, in two layers.
#
# The packages are unconditional: claude-science refuses to start without bwrap
# on PATH, and its sandbox networking bridges through socat. nixpkgs' bwrap is
# not setuid, so unprivileged user namespaces have to stay enabled.
#
# The `enable` half is a dedicated unix account for Claude Code. Permission
# rules (home-manager/apps/claude.nix) decide what the agent tries, not what it
# can do: as the primary user it could read ~/.ssh and use the oo7 agent socket,
# which signs for any process of that user. A second uid is the lightest kernel
# boundary that leaves nix and cargo usable. Claude Code's built-in sandbox
# wraps Bash only.
#
# What the account gets:
#   - its own home at 750, which the primary user can read through the group
#     `claude`. Never the other way round.
#   - the primary user's ~/Projects, read-only (claude-sandbox-read-acl)
#   - the vault and the outbox, writable (claude-sandbox-vault-acl)
#   - its own ssh key. GitHub goes over https with a fine-grained token.
#   - nix as an allowed user, not a trusted one, which would be root
#   - anything else only for a while and on approval (agent-sandbox-grants.nix)
#
# No password, no authorized_keys, no sudo. The ways in are `claude-sandbox`
# from the primary user's session and, where enabled, a Remote Control window.
#
# The primary user has no Claude Code: `claude` there is claude-enter.nu, which
# opens the session in this account. Do not add claude-code-bin to a host's
# systemPackages or to the primary user's home, either puts the real one back.
#
# Code comes back by `git fetch-sandbox` (home-manager/shell/git.nix), so it is
# reviewed before it lands in a tree the primary user works in.
{
  config,
  lib,
  pkgs,
  inputs,
  username,
  ...
}: let
  cfg = config.security.agentSandbox;
  user = "claude";
  home = "/home/${user}";
  maxWindow = "12h";

  # Keep the tail equal to vault.path in home-manager/apps/obsidian.nix.
  vaultRel = "Documents/notes/general-vault";
  primaryHome = config.users.users.${username}.home;
  vaultSrc = "${primaryHome}/${vaultRel}";
  # Read-only for the sandbox. claude-sandbox-close-acl has its own list of
  # exemptions, which a new tree needs too.
  sharedTrees = ["${primaryHome}/Projects"];
  vaultDst = "${home}/${vaultRel}";

  # For drafts and handoffs, which would otherwise settle in the vault. A
  # syncthing folder of its own, `claude-outbox` in both syncthing modules.
  outboxSrc = "${primaryHome}/Public/claude-outbox";
  outboxDst = "${home}/outbox";
  # Since the last change, by mtime alone. Not atime: syncthing does not carry
  # it, so a host that never opened a file would delete one just read elsewhere,
  # and the delete syncs. Not ctime: the ACL pass below resets it on every boot.
  outboxMaxAge = "1d";

  # Not `sudo -u`: machinectl makes a real login, so the account gets its own
  # XDG_RUNTIME_DIR and `systemd --user`. It starts from a clean environment,
  # hence TERM. --quiet keeps its own messages out of a command's output.
  launcher = pkgs.writeShellScriptBin "claude-sandbox" ''
    set -eu
    args=(--setenv=TERM="''${TERM:-xterm-256color}")
    [ -n "''${COLORTERM:-}" ] && args+=(--setenv=COLORTERM="$COLORTERM")
    [ $# -gt 0 ] && args+=(--quiet)
    exec ${pkgs.systemd}/bin/machinectl shell "''${args[@]}" ${user}@ ${session} "$@"
  '';

  # Runs the given command, or a login shell, on a pty of the account's own. The
  # one machined passes in stays root's, so opening /dev/stderr by path is
  # refused, and home-manager's direnv hook does that on every prompt.
  #
  # `script -c` goes through $SHELL, which is nu here, so it gets bash for the
  # one line that restores SHELL.
  #
  # Never exec `script`: systemd's (sd-pam) helper would become its child, and
  # util-linux's `script` (2.42.4) spins forever on a child it did not start.
  session = pkgs.writeShellScript "claude-sandbox-session" ''
    shell="''${SHELL:-/run/current-system/sw/bin/nu}"
    [ $# -gt 0 ] || set -- "$shell" -l
    printf -v cmd '%q ' "$@"
    printf -v restore 'SHELL=%q' "$shell"
    SHELL=${pkgs.runtimeShell} ${pkgs.util-linux}/bin/script \
      --quiet --return --command "$restore exec $cmd" /dev/null
    exit $?
  '';

  # An executable rather than a shell alias, so keybinds and scripts get the
  # sandbox too.
  enter = pkgs.replaceVarsWith {
    name = "claude";
    src = ./claude-enter.nu;
    replacements = {
      nu = pkgs.nushell;
      claudeSandbox = lib.getExe launcher;
    };
    dir = "bin";
    isExecutable = true;
  };
in {
  imports = [../../home-manager/users/claude.nix ./agent-sandbox-grants.nix];

  options.security.agentSandbox = {
    enable = lib.mkEnableOption "a dedicated unix account for Claude Code";

    remoteControl.enable = lib.mkEnableOption "an on-demand `claude remote-control` server in the sandbox account, opened with `claude-sandbox-open`";

    contextConsolidation.enable = lib.mkEnableOption "a weekly consolidation pass over the context repo, proposed as a pull request";

    egressRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      example = "ip46tables -A claude-sandbox-out -o docker0 -j REJECT";
      description = ''
        iptables commands that fill the `claude-sandbox-out` chain, which
        every packet the sandbox account or a nix build user sends passes
        through. The module creates, flushes and jumps to the chain; hosts
        only say what it rejects. Empty means no chain.
      '';
    };
  };

  config = lib.mkMerge [
    {
      environment.systemPackages = with pkgs; [
        bubblewrap
        socat
      ];
    }

    (lib.mkIf cfg.enable {
      users.groups.${user} = {};
      users.users.${user} = {
        isNormalUser = true;
        createHome = true;
        group = user;
        homeMode = "750";
        description = "Claude Code sandbox";
        shell = pkgs.nushell;
      };
      users.users.${username} = {
        extraGroups = [user];
        # Not 700, see claude-sandbox-read-acl below.
        homeMode = "710";
        packages = [enter];
      };

      # writablePaths names what the account can write without a grant.
      security.agentSandbox.grants = {
        enable = lib.mkDefault true;
        writablePaths = [home vaultSrc outboxSrc];
        pinentry = lib.mkDefault (lib.getExe inputs.sieb.packages.${pkgs.stdenv.hostPlatform.system}.pinentry);
      };

      # nix-settings.nix allows only root and the primary user.
      nix.settings.allowed-users = [user];

      # The launcher forwards TERM, and the primary user's terminfo is out of
      # reach here. Not enableAllTerminfo: that builds every listed emulator, and
      # one broken package fails the whole system build.
      environment.systemPackages = [launcher pkgs.rio.terminfo];

      # Names both ends: only the primary user, only into this account. Any other
      # target still gets polkit's admin prompt.
      #
      # Enabled here because the homeserver gets polkit from nowhere else, and
      # without it machined refuses the shell.
      security.polkit.enable = true;
      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (action.id == "org.freedesktop.machine1.host-shell" &&
              action.lookup("user") == "${user}" &&
              subject.user == "${username}") {
            return polkit.Result.YES;
          }
        });
      '';

      # Not an activation script: under userborn (core/activation.nix) the
      # account does not exist yet when those run. At boot the mount unit makes
      # its mountpoint chain as root first, and `d` then fixes the owner.
      systemd.tmpfiles.settings."10-claude-sandbox" = let
        owned = {
          d = {
            mode = "0755";
            inherit user;
            group = user;
          };
        };
      in {
        "${home}/Documents" = owned;
        "${home}/Documents/notes" = owned;
        "${home}/Projects" = owned;
      };

      # systemd also creates a missing bind mount source, as root, and syncthing
      # then cannot write there. No mode: with one, tmpfiles would chmod the
      # vault root on every activation and clip its ACL mask to r-x.
      systemd.tmpfiles.settings."10-claude-sandbox-source" = let
        primary = config.users.users.${username};
        owned = {
          d = {
            user = username;
            inherit (primary) group;
          };
        };
      in {
        "${primary.home}/Documents" = owned;
        "${primary.home}/Documents/notes" = owned;
        "${primary.home}/Public" = owned;
        ${vaultSrc} = owned;
        # Source of the read-only mount below.
        "${vaultSrc}/.obsidian" = owned;
        # `M` removes emptied directories too. The `x` spares syncthing's folder
        # marker, without which syncthing stops the folder.
        ${outboxSrc}.d = owned.d // {age = "mM:${outboxMaxAge}";};
        "${outboxSrc}/.stfolder".x = {};
      };

      # A bind mount checks permissions on the vault's own inodes, so the home
      # above it stays closed. nofail: the vault may not have synced yet.
      # slave: by default the mounts made under it propagate back, and the
      # read-only `.obsidian` below would cover the primary user's own.
      fileSystems.${vaultDst} = {
        device = vaultSrc;
        fsType = "none";
        options = ["bind" "slave" "nofail"];
      };
      # Read-only on top of the ACL strip below, which leaves a gap: with write
      # on the vault root the agent could rename `.obsidian` and make a new one
      # with plugins of its own. A mountpoint cannot be renamed (EBUSY).
      # That holds in this mount namespace only. From a user namespace the source
      # path would do, but claude-sandbox-close-acl closes ~/Documents.
      fileSystems."${vaultDst}/.obsidian" = {
        device = "${vaultSrc}/.obsidian";
        fsType = "none";
        options = ["bind" "ro" "nofail"];
      };
      # No tmpfiles rule for this mountpoint: it would apply to the mounted
      # directory and hand the primary user's folder to this account.
      fileSystems.${outboxDst} = {
        device = outboxSrc;
        fsType = "none";
        options = ["bind" "slave" "nofail"];
      };

      # Default ACLs rather than a shared group and umask, so that what either
      # user, Obsidian or syncthing creates is writable for both, whatever the
      # umask. The syncthing folders need ignorePerms
      # (home-manager/apps/syncthing.nix): a chmod clips the ACL mask.
      #
      # Except `.obsidian/`. Obsidian loads the plugins there as the primary
      # user, so write access is code execution as that user, and syncthing would
      # carry a tampered plugin to every device.
      systemd.services.claude-sandbox-vault-acl = {
        description = "Grant the Claude Code sandbox user write access to the vault and the outbox";
        wantedBy = ["multi-user.target"];
        unitConfig.ConditionPathIsDirectory = vaultSrc;
        # tmpfiles has to make a newly added directory first.
        after = ["systemd-tmpfiles-setup.service" "systemd-tmpfiles-resetup.service"];
        # RemainAfterExit, so a switch that changes the script reruns it.
        #
        # Root walks a tree the agent can write. Should an entry be swapped for a
        # symlink mid-walk, it must lead nowhere: only the vault and the outbox
        # exist in this unit's /home, and the rest is read-only.
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ProtectSystem = "strict";
          ProtectHome = "tmpfs";
          BindPaths = [vaultSrc "-${outboxSrc}"];
          PrivateTmp = true;
        };
        script = ''
          vault=${lib.escapeShellArg vaultSrc}
          ${pkgs.acl}/bin/setfacl -R -m g:${user}:rwX,d:g:${user}:rwX "$vault"
          if [ -d "$vault/.obsidian" ]; then
            ${pkgs.acl}/bin/setfacl -R -x g:${user},d:g:${user} "$vault/.obsidian"
          fi
          outbox=${lib.escapeShellArg outboxSrc}
          if [ -d "$outbox" ]; then
            ${pkgs.acl}/bin/setfacl -R -m g:${user}:rwX,d:g:${user}:rwX "$outbox"
          fi
        '';
      };

      # Read-only on purpose: whatever the agent can write inside a tree the
      # primary user works in (.git/hooks, .envrc, build.rs, a flake) later runs
      # as that user.
      #
      # The home itself gets traverse only (--x). That does not close what lies
      # beside the trees: where an inode has no entry for the group, the `other`
      # bits decide, and umask 022 leaves those at r-x. claude-sandbox-close-acl
      # below adds the entries that deny.
      #
      # homeMode has to stay 710. userborn chmods the home to it on every switch,
      # and on a directory with an ACL the group bits are the mask, so 700 would
      # blank the traverse entry until the next boot. `group::---` still keeps
      # the owning group out.
      systemd.services.claude-sandbox-read-acl = {
        description = "Grant the Claude Code sandbox user read access to the project trees";
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          setfacl=${pkgs.acl}/bin/setfacl
          $setfacl -m g::--- ${lib.escapeShellArg primaryHome}
          ${lib.concatMapStringsSep "\n" (t: ''
              if [ -d ${lib.escapeShellArg t} ]; then
                $setfacl -m g:${user}:--x ${lib.escapeShellArg primaryHome}
                $setfacl -m g:${user}:--x ${lib.escapeShellArg (builtins.dirOf t)}
                $setfacl -R -m g:${user}:rX,d:g:${user}:rX ${lib.escapeShellArg t}
              fi
            '')
            sharedTrees}
        '';
      };

      # The deny entries, on the direct children of the home and ~/.config.
      # Nothing below a closed directory is reachable. Not default ACLs: those
      # replace the umask for everything created there, all the way down. The path
      # unit below reruns this on every change, so a new entry is open briefly.
      #
      # Only entries still lacking the deny are touched, or setfacl would trigger
      # the path unit from its own service. Symlinks are skipped: setfacl would
      # follow them into the store.
      systemd.services.claude-sandbox-close-acl = {
        description = "Close the primary home to the Claude Code sandbox user outside the project trees";
        wantedBy = ["multi-user.target"];
        after = ["claude-sandbox-read-acl.service"];
        # No start limit, but a pause after each pass. A large copy into the home
        # fires the path unit several times a second, and at the limit the
        # service fails, takes the path unit with it and leaves the home open.
        unitConfig.StartLimitIntervalSec = 0;
        # No RemainAfterExit: the path unit could not start it again.
        serviceConfig = {
          Type = "oneshot";
          ExecStartPost = "${pkgs.coreutils}/bin/sleep 1";
        };
        path = [pkgs.acl pkgs.findutils pkgs.gnugrep];
        script = ''
          close() {
            dir=$1
            shift
            [ -d "$dir" ] || return 0
            find "$dir" -mindepth 1 -maxdepth 1 ! -type l "$@" -print0 |
              while IFS= read -r -d "" entry; do
                getfacl -cp -- "$entry" 2>/dev/null | grep -qx 'group:${user}:---' ||
                  setfacl -m g:${user}:--- -- "$entry" || true
              done
          }
          close ${lib.escapeShellArg primaryHome} ! -name Projects ! -name .config
          close ${lib.escapeShellArg "${primaryHome}/.config"} ! -name nixos
        '';
      };
      systemd.paths.claude-sandbox-close-acl = {
        description = "Watch the primary home for entries the sandbox user could still read";
        wantedBy = ["multi-user.target"];
        pathConfig.PathChanged = [primaryHome "${primaryHome}/.config"];
      };

      # No passphrase: only this account can read the key. Servers list it in
      # authorized_keys with `restrict,from=`.
      systemd.services.claude-sandbox-ssh-key = {
        description = "Generate the Claude Code sandbox user's SSH key";
        wantedBy = ["multi-user.target"];
        unitConfig.ConditionPathExists = "!${home}/.ssh/id_ed25519";
        serviceConfig = {
          Type = "oneshot";
          User = user;
          Group = user;
        };
        script = ''
          umask 077
          mkdir -p ${home}/.ssh
          ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" \
            -C "${user}@${config.networking.hostName}" -f ${home}/.ssh/id_ed25519
        '';
      };
    })

    # A chain of its own, with the OUTPUT jumps added only when missing, since
    # nixos-fw never flushes OUTPUT. Checked per family, as ip46tables only
    # returns the v6 half's status. nixbld as well: a fixed-output build the
    # agent asks for runs as nixbld* with the host's network.
    (lib.mkIf (cfg.enable && cfg.egressRules != "") {
      networking.firewall.extraCommands = ''
        ip46tables -N claude-sandbox-out 2>/dev/null || true
        ip46tables -F claude-sandbox-out
        ${cfg.egressRules}
        for ipt in iptables ip6tables; do
          for match in "--uid-owner ${user}" "--gid-owner nixbld"; do
            $ipt -w -C OUTPUT -m owner $match -j claude-sandbox-out 2>/dev/null \
              || $ipt -w -A OUTPUT -m owner $match -j claude-sandbox-out
          done
        done
      '';
      networking.firewall.extraStopCommands = ''
        ip46tables -F claude-sandbox-out 2>/dev/null || true
      '';
    })

    # Remote Control as a window, not a service started at boot. Its sessions
    # spawn as this account with no ssh in between, so while the server runs
    # anyone holding the claude.ai login has a shell here.
    #
    # A system unit with User=, not a user unit: there LoadCredential is read as
    # this account, which would need access to the secret at all times. The copy
    # in the RuntimeDirectory, where shells (extra_env.nu) and spawned sessions
    # find it, goes away when the unit stops. A sandbox shell opened over ssh
    # during the window keeps its GH_TOKEN until it exits.
    (lib.mkIf (cfg.enable && cfg.remoteControl.enable) {
      systemd.services.claude-remote-control = {
        description = "Claude Code Remote Control server (on demand)";
        # agenix-chown: see tuwunel in modules/system/services/matrix.nix.
        after = ["network-online.target" "agenix-chown.service"];
        wants = ["network-online.target" "agenix-chown.service"];
        # Retry as long as the window lasts: before the account's first claude.ai
        # login it just exits.
        startLimitIntervalSec = 0;
        # The PATH of a login shell, for the spawned sessions.
        environment.PATH = lib.mkForce "/etc/profiles/per-user/${user}/bin:/run/wrappers/bin:/run/current-system/sw/bin";
        serviceConfig = {
          User = user;
          Group = user;
          WorkingDirectory = "${home}/Projects";
          LoadCredential =
            lib.optional (config.age.secrets ? claude-github-token) "github-token:${config.age.secrets.claude-github-token.path}"
            # Read as a file by the issue sweep's posting scripts, never
            # exported.
            ++ lib.optional (config.age.secrets ? claude-nushell-token) "nushell-token:${config.age.secrets.claude-nushell-token.path}";
          RuntimeDirectory = "claude-sandbox";
          RuntimeDirectoryMode = "0700";
          ExecStart = lib.getExe (pkgs.writeShellScriptBin "claude-remote-control" ''
            if [ -r "''${CREDENTIALS_DIRECTORY:-/nonexistent}/github-token" ]; then
              install -m 0400 "$CREDENTIALS_DIRECTORY/github-token" "$RUNTIME_DIRECTORY/github-token"
              GH_TOKEN="$(< "$RUNTIME_DIRECTORY/github-token")"
              export GH_TOKEN GITHUB_PERSONAL_ACCESS_TOKEN="$GH_TOKEN"
            fi
            if [ -r "''${CREDENTIALS_DIRECTORY:-/nonexistent}/nushell-token" ]; then
              install -m 0400 "$CREDENTIALS_DIRECTORY/nushell-token" "$RUNTIME_DIRECTORY/nushell-token"
            fi
            exec ${lib.getExe' pkgs.claude-code-bin "claude"} remote-control
          '');
          Restart = "always";
          RestartSec = 30;
          RestartSteps = 5;
          RestartMaxDelaySec = "10min";
        };
      };

      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = "claude-sandbox-open";
          runtimeInputs = [pkgs.systemd pkgs.gawk pkgs.coreutils];
          text = ''
            if [ "$(id -u)" -ne 0 ]; then exec /run/wrappers/bin/sudo "$0" "$@"; fi
            # C locale, so the microseconds line reads "us:" whatever the
            # caller's LANG is.
            secs() { LC_ALL=C systemd-analyze timespan "$1" | awk '$1 == "us:" { print int($2 / 1000000) }'; }
            span="''${1:-2h}"
            want=$(secs "$span" 2>/dev/null) || want=""
            if [ -z "$want" ] || [ "$want" -le 0 ]; then
              echo "claude-sandbox-open: not a time span: $span" >&2
              exit 2
            fi
            max=$(secs ${maxWindow})
            if [ "$want" -gt "$max" ]; then
              echo "claude-sandbox-open: capped at ${maxWindow}" >&2
              want=$max
            fi
            # Replace any earlier close timer, so reopening sets a fresh end;
            # a failed leftover would block reusing the transient unit's name.
            systemctl stop claude-sandbox-close.timer 2>/dev/null || true
            systemctl reset-failed claude-sandbox-close.timer claude-sandbox-close.service 2>/dev/null || true
            systemctl start claude-remote-control.service
            # An absolute path: the timer's service runs in PID 1's
            # environment, not this one.
            systemd-run --quiet --unit=claude-sandbox-close \
              --on-active="''${want}s" --timer-property=AccuracySec=1s \
              ${pkgs.systemd}/bin/systemctl stop claude-remote-control.service
            echo "Sandbox open until $(date -d "+''${want} seconds" '+%H:%M'). Close early: claude-sandbox-close"
          '';
        })
        (pkgs.writeShellApplication {
          name = "claude-sandbox-close";
          runtimeInputs = [pkgs.systemd];
          text = ''
            if [ "$(id -u)" -ne 0 ]; then exec /run/wrappers/bin/sudo "$0" "$@"; fi
            systemctl stop claude-sandbox-close.timer 2>/dev/null || true
            systemctl stop claude-remote-control.service
            echo "Sandbox closed."
          '';
        })
      ];
    })

    # A weekly pass over the context repo, unattended. Claude gets file tools and
    # no GH_TOKEN, and this script alone pushes a branch and opens the pull request
    # after it exits. Nothing reaches `main` without a merge by hand. The token is
    # not out of reach, though: the agent runs as the same uid and can read the
    # file in CREDENTIALS_DIRECTORY. flake-autoupdate.nix uses two uids for that.
    (lib.mkIf (cfg.enable && cfg.contextConsolidation.enable) {
      systemd.services.claude-context-consolidate = {
        description = "Weekly consolidation of the context repo";
        after = ["network-online.target" "agenix-chown.service"];
        wants = ["network-online.target" "agenix-chown.service"];
        environment.PATH = lib.mkForce "/etc/profiles/per-user/${user}/bin:/run/wrappers/bin:/run/current-system/sw/bin";
        serviceConfig = {
          Type = "oneshot";
          User = user;
          Group = user;
          LoadCredential = lib.optional (config.age.secrets ? claude-github-token) "github-token:${config.age.secrets.claude-github-token.path}";
          ExecStart = lib.getExe (pkgs.writeShellApplication {
            name = "claude-context-consolidate";
            runtimeInputs = [pkgs.git pkgs.gh pkgs.coreutils pkgs.gnused];
            text = ''
              # Its own clone, not ~/Projects/markdown/context: switching
              # branches there would move the checkout that sessions and
              # their wraps work in.
              repo=${home}/.cache/claude-context-consolidate
              slug=kronberger-droid/context
              GH_TOKEN="$(< "$CREDENTIALS_DIRECTORY/github-token")"
              export GH_TOKEN

              if [ ! -d "$repo/.git" ]; then
                gh repo clone "$slug" "$repo"
              fi
              cd "$repo"
              git reset --quiet --hard
              git clean --quiet -fd

              open=$(gh pr list --repo "$slug" --state open --search "head:consolidate/" --json number --jq length)
              if [ "$open" -gt 0 ]; then
                echo "a consolidation PR is still open, skipping"
                exit 0
              fi

              git fetch --quiet origin
              branch="consolidate/$(date +%F)"
              git switch --quiet -C "$branch" origin/main

              # The pass has no shell to count words with.
              prompt=$(mktemp)
              {
                cat ${./claude-context-consolidate.md}
                printf '\n## Words in each Now\n\n'
                for f in projects/*.md; do
                  printf -- '- %s: %s\n' "$f" "$(sed -n '/^## Now$/,/^## Log$/p' "$f" | wc -w)"
                done
              } > "$prompt"

              env -u GH_TOKEN ${lib.getExe' pkgs.claude-code-bin "claude"} -p \
                --permission-mode acceptEdits \
                --allowedTools Read Edit Write Glob Grep \
                --disallowedTools Bash \
                --settings ${pkgs.writeText "claude-context-consolidate-settings.json" (builtins.toJSON {
                # Made for a reader in a terminal, it leaks asides into the
                # summary.
                enabledPlugins."explanatory-output-style@claude-plugins-official" = false;
              })} \
                < "$prompt"

              summary=$(mktemp)
              if [ -f .consolidate-summary.md ]; then
                mv .consolidate-summary.md "$summary"
              else
                echo "The pass wrote no summary." > "$summary"
              fi

              if [ -z "$(git status --porcelain)" ]; then
                echo "nothing changed"
                git switch --quiet --detach origin/main
                exit 0
              fi

              git add -A
              git commit --quiet -m "docs: weekly consolidation $(date +%F)"
              git push --quiet -u origin "$branch"
              gh pr create --repo "$slug" --base main --head "$branch" \
                --title "Weekly consolidation $(date +%F)" --body-file "$summary"
            '';
          });
        };
      };

      systemd.timers.claude-context-consolidate = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "Sun 03:00";
          Persistent = true;
          RandomizedDelaySec = "30min";
        };
      };
    })
  ];
}
