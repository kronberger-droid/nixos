{
  pkgs,
  lib,
  config,
  ...
}: let
  cfg = config.claude;

  # Statusline script using word-based labels (like starship's "in/on/via" style).
  #
  # Width-safe by construction: the line is assembled segment by segment, and a
  # segment is only appended while its VISIBLE text still fits in $COLUMNS.
  # Claude Code captures the script's stdout (so `tput cols` can't see the
  # terminal) but exports COLUMNS/LINES for us since v2.1.153. Keeping the line
  # from ever wrapping matters: Claude Code's renderer counts only "\n", not
  # visual wraps, so a wrapped statusline desyncs its input-box height math and
  # smears the redraw (see github.com/anthropics/claude-code issues #22115,
  # #51828). Segments are measured by their PLAIN text but emitted COLORED, so
  # truncation only ever lands on a clean boundary, never mid-escape-sequence.
  # Activity line shown above the main statusline, as "intent › step".
  # Intent is the first non-empty line of Claude's newest text block (the
  # one-line narration the global CLAUDE.md asks for before each batch of tool
  # calls); it stays put while the tools run. Step is the newest tool call, shown
  # only when it came after that text: its description (Bash) or the tool name
  # plus its target. When space runs out the step is cut first, since the intent
  # is the part worth reading. Input is read raw and parsed per line, so a
  # half-written last line is skipped rather than failing the whole parse.
  # Lengths and slices in jq count codepoints, not bytes.
  activityFilter = pkgs.writeText "claude-activity.jq" ''
    def clean: gsub("[\r\n\t]"; " ") | gsub("[`*]"; "");
    def step:
      .input.description
      // (.name + (if .input.file_path then " " + (.input.file_path | split("/") | last)
                   elif .input.pattern then " " + .input.pattern
                   else "" end));

    (split("\n")
     | map(fromjson? // empty | select(.type == "assistant") | .message.content[]?
           | select(.type == "text" or .type == "tool_use"))) as $b
    | ([$b | to_entries[] | select(.value.type == "text") | .key] | last) as $ti
    | ([$b | to_entries[] | select(.value.type == "tool_use") | .key] | last) as $ui
    | (if $ti == null then ""
       else $b[$ti].text | split("\n") | map(select(test("\\S"))) | (first // "") | clean
       end) as $intent
    | (if $ui != null and ($ti == null or $ui > $ti)
       then $b[$ui] | step | clean else "" end) as $step
    | if $intent == "" and $step == "" then ""
      elif $intent == "" then "▸ " + $step | .[0:$max]
      elif $step == "" then $intent | .[0:$max]
      else ($max - ($intent | length) - 3) as $room
        | if $room >= 10 then $intent + " › " + ($step | .[0:$room])
          else $intent | .[0:$max] end
      end
  '';

  statuslineScript = pkgs.writeShellScript "claude-statusline" ''
    input=$(cat)
    transcript=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.transcript_path // ""')

    # Parse JSON fields (strip stray newlines so output is always single-line)
    model=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.model.display_name // "Claude"' | tr -d '\n\r')
    cwd=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.workspace.current_dir // ""')
    added=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.cost.total_lines_added // 0')
    removed=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.cost.total_lines_removed // 0')
    ctx_used=$(printf '%s' "$input" | ${pkgs.jq}/bin/jq -r '.context_window.used_percentage // 0')

    # Width budget. Claude Code sets COLUMNS (>= v2.1.153); fall back to 80.
    # Reserve a small margin so we never butt against the exact edge.
    cols=''${COLUMNS:-80}
    if [ "$cols" -gt 6 ] 2>/dev/null; then max=$(( cols - 2 )); else max=$cols; fi

    # Colors (ANSI)
    reset='\033[0m'
    cyan='\033[36m'
    magenta='\033[35m'
    green='\033[32m'
    red='\033[31m'
    yellow='\033[33m'
    white='\033[37m'
    dim='\033[2m'

    output=""
    vis=0
    # add_segment <plain-text> <colored-text>: append only if it still fits.
    add_segment() {
      local plain="$1" colored="$2" len=''${#1}
      if [ $(( vis + len )) -le "$max" ]; then
        output+="$colored"
        vis=$(( vis + len ))
      fi
    }

    # Model
    add_segment "$model" "''${magenta}''${model}''${reset}"

    # Directory (basename)
    if [ -n "$cwd" ]; then
      dir_name=$(basename "$cwd" | tr -d '\n\r')
      add_segment " in $dir_name" " ''${white}in''${reset} ''${cyan}''${dir_name}''${reset}"
    fi

    # Git branch
    if [ -n "$cwd" ]; then
      branch=$(${pkgs.git}/bin/git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null | tr -d '\n\r')
      if [ -n "$branch" ]; then
        add_segment " on $branch" " ''${white}on''${reset} ''${green}''${branch}''${reset}"
      fi
    fi

    # Lines changed (only if non-zero)
    if [ "$added" != "0" ] || [ "$removed" != "0" ]; then
      seg_plain=" |"
      seg_color=" ''${dim}│''${reset}"
      if [ "$added" != "0" ]; then
        seg_plain+=" +$added"
        seg_color+=" ''${green}+''${added}''${reset}"
      fi
      if [ "$removed" != "0" ]; then
        seg_plain+=" -$removed"
        seg_color+=" ''${red}-''${removed}''${reset}"
      fi
      add_segment "$seg_plain" "$seg_color"
    fi

    # Context window (only if >10%)
    ctx_int=''${ctx_used%.*}
    if [ "$ctx_int" -gt 10 ] 2>/dev/null; then
      if [ "$ctx_int" -gt 75 ]; then
        ctx_color=$red
      elif [ "$ctx_int" -gt 50 ]; then
        ctx_color=$yellow
      else
        ctx_color=$dim
      fi
      add_segment " | ctx $ctx_int%" " ''${dim}│''${reset} ''${ctx_color}ctx ''${ctx_int}%''${reset}"
    fi

    # Activity line. tail keeps this cheap on multi-megabyte transcripts.
    if [ -f "$transcript" ]; then
      said=$(tail -n 300 "$transcript" \
        | ${pkgs.jq}/bin/jq -rRs --argjson max "$max" -f ${activityFilter} 2>/dev/null)
      [ -n "$said" ] && printf '%b%s%b\n' "$dim" "$said" "$reset"
    fi

    printf "%b" "$output"
  '';

  # Everything that leaves this machine or becomes visible to somebody else.
  # Gated with `ask` rather than `deny`, so each stays one keystroke away
  # instead of needing a config edit to get real work done.
  #
  # Declared here rather than in a project's settings.local.json because `ask`
  # outranks `allow`: an "always allow" click cannot widen past this list, and
  # those clicks accumulate silently in a gitignored file nobody reviews. This
  # repo's own local settings had grown a blanket `Bash(git:*)`, almost
  # certainly added for `git status`, which was enough to make every push
  # automatic.
  outwardFacing =
    [
      "Bash(git push:*)"
      "Bash(deploy:*)"
      "Bash(ssh:*)"
      "Bash(scp:*)"
      "Bash(sftp:*)"
      "Bash(rsync:*)"
      "Bash(tailscale file cp:*)"
      "Bash(nix copy:*)"
      "Bash(cachix:*)"
      # Sending mail is outward-facing. Reading and saving drafts is not.
      "Bash(himalaya message send:*)"
      "Bash(himalaya msg send:*)"
      "Bash(himalaya smtp:*)"
    ]
    # `gh`, by subcommand rather than wholesale. A blanket `Bash(gh:*)` also
    # caught `gh pr view`, `gh issue list` and every `gh api` GET, which is the
    # half worth having unprompted -- looking something up on GitHub is reading,
    # not publishing. Only the verbs that write are named here.
    #
    # `gh api` resists the same treatment: the method arrives as `-X POST` after
    # the endpoint, past where a prefix rule can see it, and gating the whole
    # subcommand would take the reads down with it. A write spelled that way is
    # left to auto mode's soft_deny below, which reads the command rather than
    # its first few words.
    ++ map (sub: "Bash(gh ${sub}:*)") [
      "pr create"
      "pr merge"
      "pr close"
      "pr reopen"
      "pr edit"
      "pr comment"
      "pr review"
      "pr ready"
      "pr lock"
      "pr unlock"
      "issue create"
      "issue close"
      "issue reopen"
      "issue edit"
      "issue comment"
      "issue delete"
      "issue transfer"
      "issue lock"
      "issue unlock"
      "issue pin"
      "issue unpin"
      "repo create"
      "repo delete"
      "repo edit"
      "repo fork"
      "repo rename"
      "repo archive"
      "repo unarchive"
      "repo sync"
      "repo deploy-key"
      "release create"
      "release edit"
      "release delete"
      "release upload"
      "gist create"
      "gist edit"
      "gist delete"
      "gist rename"
      "workflow run"
      "workflow enable"
      "workflow disable"
      "run rerun"
      "run cancel"
      "run delete"
      "secret set"
      "secret delete"
      "variable set"
      "variable delete"
      "ssh-key add"
      "ssh-key delete"
      "gpg-key add"
      "gpg-key delete"
      "label create"
      "label edit"
      "label delete"
      "label clone"
      "cache delete"
      "auth login"
      "auth logout"
      "auth refresh"
      "auth token"
    ]
    # The GitHub MCP server's write half, tool by tool: it has no wildcard
    # form, and naming the whole server would drag every search_/get_/list_
    # read into the prompt with them. Both connections get the list: the
    # plugin's on my account's token, and the sandbox's `github-nushell` on
    # the nushell org's (users/claude.nix).
    ++ lib.concatMap (server: map (tool: "mcp__${server}__${tool}") githubWriteTools) [
      "plugin_github_github"
      "github-nushell"
    ];

  githubWriteTools = [
    "add_comment_to_pending_review"
    "add_issue_comment"
    "add_reply_to_pull_request_comment"
    "create_branch"
    "create_or_update_file"
    "create_pull_request"
    "create_repository"
    "delete_file"
    "delete_repository"
    "fork_repository"
    "issue_write"
    "merge_pull_request"
    "pull_request_review_write"
    "push_files"
    "sub_issue_write"
    "update_pull_request"
    "update_pull_request_branch"
  ];

  # PreToolUse hook on Bash. Two jobs, both keyed off the command text:
  #
  # 1. `ask` on any push or GitHub write, wherever it sits in the command.
  #    The `outwardFacing` prefixes above miss `timeout 110 git push`,
  #    `git -c credential.helper=... push` and `nu -c "git push"`, all of
  #    which ran unprompted in real sessions. The git pattern stays inside one
  #    simple command (no `;&|` between `git` and `push`), so a commit message
  #    that merely says "push" still trips it; that costs a keystroke, not a
  #    wall. `git stash push` stays local and is exempt.
  # 2. A reminder on commits and PR bodies to have commit-writer/github-voice
  #    loaded. Both get dropped by /compact, and a long session went on to
  #    write ~20 commits and 3 PR bodies without either.
  bashGuardHook = pkgs.writeShellScript "claude-bash-guard" ''
    cmd=$(${pkgs.jq}/bin/jq -r '.tool_input.command // ""')
    has() { printf '%s' "$cmd" | ${pkgs.gnugrep}/bin/grep -Eq "$1"; }

    decision=""
    reason=""
    # One line per simple command, so the stash exemption cannot cover a
    # real push chained after it.
    pushes() {
      printf '%s' "$cmd" | tr ';&|' '\n\n\n' \
        | ${pkgs.gnugrep}/bin/grep -E '\bgit\b.*\bpush\b' \
        | ${pkgs.gnugrep}/bin/grep -Evq '\bgit\b.*[[:space:]]stash[[:space:]]+push\b'
    }

    if pushes \
      || has '\bgh[[:space:]]+(pr|issue|release|repo|gist)[[:space:]]+(create|edit|merge|ready|comment|review|close|reopen|delete)\b'; then
      decision="ask"
      reason="Outward-facing: this pushes to or writes on a remote."
    fi

    context=""
    if has '\bgit\b[^;&|]*\bcommit\b'; then
      context="Commit messages follow the commit-writer skill. Load it now if its text is not in context since the last compaction."
    elif has '\bgh[[:space:]]+pr[[:space:]]+(create|edit)\b'; then
      context="PR bodies follow the github-voice skill. Load it now if its text is not in context since the last compaction."
    fi

    [ -z "$decision" ] && [ -z "$context" ] && exit 0
    ${pkgs.jq}/bin/jq -n --arg d "$decision" --arg r "$reason" --arg c "$context" '
      {hookSpecificOutput: (
        {hookEventName: "PreToolUse"}
        + (if $d != "" then {permissionDecision: $d, permissionDecisionReason: $r} else {} end)
        + (if $c != "" then {additionalContext: $c} else {} end)
      )}'
  '';

  # The rules that limit the agent, as opposed to the preferences below.
  # They do not go into ~/.claude/settings.json, which the account they
  # limit owns and can edit. users/claude.nix writes them to
  # /etc/claude-code/managed-settings.json: root-owned, and read by Claude
  # Code ahead of every user and project setting.
  policySettings = {
    permissions.ask = outwardFacing;
    # The one push that needs no prompt; see contextPush below.
    permissions.allow = lib.optional (cfg.contextRepo != null) "Bash(context-push)";

    # Credentials stay out of the transcript. Prefix rules are easy to walk
    # around (`nu -c`, a script), so this is a speed bump and not a wall:
    # the real boundary is running Claude as the sandbox account. himalaya's
    # debug and trace output echoes the auth exchange, which is how the GMX
    # login ended up in a transcript once.
    permissions.deny = [
      # Two slashes: one is relative to the settings file. And `/*`, not
      # `:*`, which matches at a word boundary and so never matched a
      # path below the directory. agenix decrypts to /run/secrets here
      # (security/agenix.nix), nothing lives in /run/agenix.
      "Read(//run/secrets/**)"
      "Read(//run/claude-sandbox/**)"
      "Bash(cat /run/secrets/*)"
      "Bash(cat /run/claude-sandbox/*)"
      "Bash(himalaya *--debug*)"
      "Bash(himalaya *--trace*)"
      "Bash(curl *-v*imap*)"
    ];

    hooks.PreToolUse = [
      {
        matcher = "Bash";
        hooks = [
          {
            type = "command";
            command = "${bashGuardHook}";
          }
        ];
      }
    ];
  };

  # Its stdin is the hook's JSON, so nu needs --stdin to see it.
  contextHook = pkgs.writeShellScript "claude-context-hook" ''
    exec ${pkgs.nushell}/bin/nu -n --stdin ${./claude-context-hook.nu} "$@"
  '';

  # The single exception to asking before a push: `main` of the context
  # repo, to its GitHub origin and nowhere else. A wrap runs through without
  # asking: the repo is private, holds only notes, and git undoes a bad one,
  # so a yes on every diff bought nothing. An `allow` rule loses to the `ask` on
  # `git push`, hence a command of its own, which takes no arguments so
  # the rule cannot be stretched to anything else. The origin check
  # keeps a re-pointed remote from turning it into a push anywhere.
  #
  # It also holds each `## Now` to the word cap of skills/wrap.md, since every
  # session is handed all of it. A file already over may still shrink step by
  # step, it just cannot grow.
  contextPush = pkgs.writeShellApplication {
    name = "context-push";
    runtimeInputs = [pkgs.git pkgs.gnused pkgs.coreutils];
    text = ''
      cap=350
      now_words() {
        { git show "$1:$2" 2>/dev/null || true; } | sed -n '/^## Now$/,/^## Log$/p' | wc -w
      }

      cd ${lib.escapeShellArg cfg.contextRepo}
      url=$(git remote get-url origin)
      case "$url" in
        https://github.com/kronberger-droid/context | https://github.com/kronberger-droid/context.git) ;;
        *)
          echo "context-push: origin is $url, not kronberger-droid/context" >&2
          exit 1
          ;;
      esac
      if [ "$(git symbolic-ref --short HEAD)" != main ]; then
        echo "context-push: not on main" >&2
        exit 1
      fi
      too_long=0
      while IFS= read -r file; do
        new=$(now_words HEAD "$file")
        old=$(now_words origin/main "$file")
        if [ "$new" -gt "$cap" ] && [ "$new" -gt "$old" ]; then
          echo "context-push: ## Now in $file has $new words, up from $old; the cap is $cap. Shorten it, amend the commit and push again." >&2
          too_long=1
        fi
      done < <(git diff --name-only origin/main...HEAD -- projects/)
      [ "$too_long" = 0 ] || exit 1
      git push origin main
    '';
  };

  # JSON to merge into ~/.claude/settings.json (statusline + plugins)
  settingsToMerge =
    {
      # The rules above match a command's leading text, which `nu -c "git
      # push"`, a `git -C` elsewhere, or a one-line script all walk straight
      # past. Auto mode's classifier reads a command for what it does instead,
      # so the same rule is restated for it in prose and catches the spellings
      # no prefix can enumerate. Soft rather than hard, since a hard block is
      # one that asking cannot clear: the point is a prompt, not a wall.
      # `$defaults` keeps the built-in rules, which this only adds to.
      autoMode.soft_deny = [
        "$defaults"
        "Anything that leaves this machine or becomes visible to someone else: pushing commits, branches or tags; opening, updating, merging or commenting on pull requests and issues; deploying to another host; publishing a package or release; sending mail. Confirm each one on its own, however the command is written. Permission granted for one such action does not carry to the next, and a task that plainly ends in one of these still needs that step confirmed when it arrives. The one exception is the bare command `context-push`, which pushes the context repo at the end of a wrap. A wrap needs no confirmation, neither for its commit in that repo nor for this push."
      ];

      # Unset, Claude Code appends "End git commit messages with:
      # Co-Authored-By: ..." to its own system prompt, and the "Generated
      # with Claude Code" line for PR bodies. That sits above CLAUDE.md in the
      # prompt hierarchy, so no rule in claude-md.md can switch it off. Empty
      # strings turn the injection off; this is the only place it is handled.
      #
      attribution.commit = "";
      attribution.pr = "";
      # Same mechanism, newer trailer. Sessions started from claude.ai or
      # attached over Remote Control inject "End git commit messages with:
      # Claude-Session: https://claude.ai/code/session_..." plus the matching
      # PR-body line, again above CLAUDE.md. This is the switch that stops the
      # injection.
      attribution.sessionUrl = false;

      # Lix's default `log-format = auto` paints its progress bar
      # (`\e[?2026h\r\e[K`, once per frame) even when stderr is a pipe, so
      # every nix call the agent made came back as tens of KB of escape codes
      # around a few lines of answer. Raw keeps only the log lines.
      env.NIX_CONFIG = "log-format = raw";
      # Mods draw formulas with the `Image` element, which needs the terminal
      # to count as a kitty-graphics one. Claude Code probes for that, and its
      # name allowlist covers kitty and Ghostty only, so Rio (which does draw
      # kitty images) falls back to alt text unless this forces it. Set here
      # rather than per launch so a session spawned through the daemon gets it
      # too; a shell `with-env` does not reach those.
      env.CLAUDE_CODE_FORCE_TERMINAL_IMAGES = "1";
      # Not set here: the fullscreen renderer (CLAUDE_CODE_NO_FLICKER=1, or
      # `/tui fullscreen` per session) that works around the inline
      # renderer's ghosting once output scrolls past the viewport (upstream
      # issue #51828). It costs the conversation in terminal scrollback on
      # exit, so it stays a per-session choice rather than a default.
    }
    // lib.optionalAttrs cfg.statusline.enable {
      statusLine = {
        type = "command";
        command = "${statuslineScript}";
      };
    }
    // lib.optionalAttrs (cfg.plugins != []) {
      enabledPlugins = lib.listToAttrs (map (name: {
          inherit name;
          value = true;
        })
        cfg.plugins);
    }
    // lib.optionalAttrs cfg.disableAutoMemory {
      autoMemoryEnabled = false;
    }
    # No matcher: after a compaction or /clear the project state is gone
    # from context too, and the hook only pulls on a fresh start. On a prompt
    # the same script reports what other sessions changed meanwhile.
    // lib.optionalAttrs (cfg.contextRepo != null) {
      hooks.SessionStart = [
        {
          hooks = [
            {
              type = "command";
              command = "${contextHook} ${lib.escapeShellArg cfg.contextRepo}";
              timeout = 15;
            }
          ];
        }
      ];
      hooks.UserPromptSubmit = [
        {
          hooks = [
            {
              type = "command";
              command = "${contextHook} ${lib.escapeShellArg cfg.contextRepo}";
              timeout = 15;
            }
          ];
        }
      ];
    };
  settingsJson = builtins.toJSON settingsToMerge;
  settingsFile = pkgs.writeText "claude-settings-merge.json" settingsJson;

  # Every path this module writes, down to the first non-object value (so a
  # list counts as one path, matching jq's `*`, which replaces lists whole).
  # The activation script records this set next to the target file and, on
  # the next run, deletes the previously recorded paths before merging. That
  # is what lets a key removed from Nix disappear from the live file; a plain
  # `. * $merge` can only ever add or overwrite.
  # An empty attrset is a leaf too: recursing into it would yield no paths,
  # so a key set to `{}` could never be removed again.
  leafPaths = prefix: v:
    if builtins.isAttrs v && v != {}
    then lib.concatLists (lib.mapAttrsToList (k: x: leafPaths (prefix ++ [k]) x) v)
    else [prefix];
  settingsPathsFile =
    pkgs.writeText "claude-settings-managed-paths.json"
    (builtins.toJSON (leafPaths [] settingsToMerge));

  # JSON to merge into ~/.claude.json. This is Claude Code's global config,
  # a different file from settings.json: it holds user-scope MCP servers and
  # the UI preferences that /config writes here rather than to settings.json.
  globalConfigToMerge = {
    # Start `claude` in the agents (fleet) view instead of attached to a single
    # session. The left arrow / `claude agents` still get there by hand; this
    # is the "Open agents view by default" toggle in /config. Read at startup
    # from ~/.claude.json only, so it cannot live in settings.json.
    defaultToAgentsView = true;

    mcpServers =
      lib.mapAttrs (_: server:
        if server.type == "http"
        then
          {
            type = "http";
            url = server.url;
          }
          // lib.optionalAttrs (server.headers != {}) {headers = server.headers;}
          // lib.optionalAttrs (server.headersHelper != null) {headersHelper = server.headersHelper;}
        else
          {
            type = "stdio";
            command = server.command;
          }
          // lib.optionalAttrs (server.args != []) {args = server.args;}
          // lib.optionalAttrs (server.env != {}) {env = server.env;})
      cfg.mcpServers;
  };
  globalConfigJson = builtins.toJSON globalConfigToMerge;
  globalConfigFile = pkgs.writeText "claude-global-config-merge.json" globalConfigJson;
  globalConfigPathsFile =
    pkgs.writeText "claude-global-config-managed-paths.json"
    (builtins.toJSON (leafPaths [] globalConfigToMerge));

  hasAnyConfig = cfg.statusline.enable || cfg.mcpServers != {} || cfg.plugins != [] || cfg.claudeMd != "" || cfg.disableAutoMemory || cfg.skills != {} || cfg.skillDirs != {};
in {
  options.claude = {
    policy = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      default = policySettings;
      description = "Permission rules and hooks for the system-wide managed settings file.";
    };

    statusline.enable = lib.mkEnableOption "Claude Code statusline";

    contextRepo = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Checkout of the context repo. When set, a SessionStart hook
        pulls it and hands each session its project's state and the
        sessions no wrap recorded (skills/wrap.md), and a UserPromptSubmit
        hook reports changes to that state. A missing checkout
        makes the hook a no-op, so the path can be set before the clone.
      '';
    };

    disableAutoMemory = lib.mkEnableOption "disable Claude Code auto-memory";

    plugins = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Claude Code plugins to enable (e.g. \"context7@claude-plugins-official\").";
    };

    claudeMd = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Content for the global ~/.claude/CLAUDE.md instructions file.";
    };

    skills = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          content = lib.mkOption {
            type = lib.types.lines;
            description = "Full SKILL.md content (frontmatter + body).";
          };
        };
      });
      default = {};
      description = "Claude Code skills written to ~/.claude/skills/<name>/SKILL.md.";
    };

    skillDirs = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = ''
        Directory-based Claude Code skills. Each entry symlinks a whole skill
        folder (SKILL.md plus any companion files/scripts) to
        ~/.claude/skills/<name>. Use for skills sourced from a flake input,
        as opposed to the inline `skills` option for single-file SKILL.md text.
      '';
    };

    mcpServers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          type = lib.mkOption {
            type = lib.types.enum ["stdio" "http"];
            default = "stdio";
            description = ''
              Transport. `stdio` runs `command` locally; `http` connects to a
              remote server at `url`, and Claude Code handles its OAuth login
              (`/mcp`) and keeps the token in its own credential store.
            '';
          };
          url = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Endpoint of an `http` server.";
          };
          command = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Command to run a `stdio` server.";
          };
          args = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Arguments to pass to the command.";
          };
          env = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = {};
            description = "Environment variables for the MCP server.";
          };
          headers = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = {};
            description = "Static request headers of an `http` server.";
          };
          headersHelper = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              Command Claude Code runs when it connects to an `http` server,
              printing a JSON object of headers to add. For credentials: the
              secret is read at connect time and never sits in the session's
              environment, where every Bash command would inherit it.
            '';
          };
        };
      });
      default = {};
      description = "MCP servers to configure in Claude Code settings.json.";
    };
  };

  config = lib.mkIf hasAnyConfig {
    assertions =
      lib.mapAttrsToList (name: server: {
        assertion =
          if server.type == "http"
          then server.url != null && server.command == null && server.args == [] && server.env == {}
          else server.command != null && server.url == null && server.headers == {} && server.headersHelper == null;
        message = "claude.mcpServers.${name}: a stdio server takes command (and args, env), an http server takes url (and headers, headersHelper).";
      })
      cfg.mcpServers;

    home.packages = lib.optional (cfg.contextRepo != null) contextPush;

    home.file = lib.mkMerge [
      # Global CLAUDE.md instructions
      (lib.mkIf (cfg.claudeMd != "") {
        ".claude/CLAUDE.md".text = cfg.claudeMd;
      })

      # Skills (inline single-file SKILL.md)
      (lib.mapAttrs' (
          name: skill:
            lib.nameValuePair ".claude/skills/${name}/SKILL.md" {
              text = skill.content;
            }
        )
        cfg.skills)

      # Skills (directory-based; whole folder symlinked from a source path)
      (lib.mapAttrs' (
          name: dir:
            lib.nameValuePair ".claude/skills/${name}" {
              source = dir;
            }
        )
        cfg.skillDirs)
    ];

    # Activation script to merge settings (statusline + plugins) into ~/.claude/settings.json
    #
    # No guard of its own beyond the module's hasAnyConfig. It used to name
    # each option that contributed a key, which meant a host with the
    # statusline off and no plugins silently got none of the permission or
    # attribution settings either. Those go in for every host that configures
    # Claude at all, so per-key guards had nothing left to decide. A host with
    # every claude.* option unset still gets nothing, settings.json included.
    #
    # The merge document is a store file read via --slurpfile, not a JSON
    # blob pasted into a single-quoted shell string: one apostrophe in any
    # value (the autoMode soft_deny prose is a free-text English sentence)
    # would have ended the quote and broken activation.
    #
    # Two passes over the live file: first delete every path the previous
    # activation recorded as Nix-managed (so keys dropped from Nix leave the
    # file too), then deep-merge the current document. The record of what
    # was written lives under ~/.claude (both records do; the global one's
    # target is ~/.claude.json), not in the store, since it has to describe
    # the previous generation, not this one.
    #
    # Under `home-manager switch --dry-run` DRY_RUN_CMD is `echo`, so every
    # step that touches $HOME goes through it; the jq passes write only to a
    # .tmp file that the guarded mv then would or would not move.
    home.activation.claudeSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
      SETTINGS_FILE="$HOME/.claude/settings.json"
      MANAGED="$HOME/.claude/.nix-managed-settings-paths.json"
      $DRY_RUN_CMD mkdir -p "$HOME/.claude"

      if [ -f "$SETTINGS_FILE" ]; then
        if [ -f "$MANAGED" ]; then
          ${pkgs.jq}/bin/jq --slurpfile prev "$MANAGED" 'delpaths($prev[0])' \
            "$SETTINGS_FILE" > "$SETTINGS_FILE.tmp" && $DRY_RUN_CMD mv "$SETTINGS_FILE.tmp" "$SETTINGS_FILE"
        fi
        ${pkgs.jq}/bin/jq --slurpfile merge ${settingsFile} '. * $merge[0]' \
          "$SETTINGS_FILE" > "$SETTINGS_FILE.tmp" && $DRY_RUN_CMD mv "$SETTINGS_FILE.tmp" "$SETTINGS_FILE"
        [ -n "$DRY_RUN_CMD" ] && rm -f "$SETTINGS_FILE.tmp"
      elif [ -n "$DRY_RUN_CMD" ]; then
        echo "would create $SETTINGS_FILE from ${settingsFile}"
      else
        ${pkgs.jq}/bin/jq . ${settingsFile} > "$SETTINGS_FILE"
      fi
      # install, not cp: cp from the store creates the record with the
      # store's 0444 mode, and the next activation cannot write into it.
      # install unlinks and recreates it writable.
      $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -m 0644 ${settingsPathsFile} "$MANAGED"
    '';

    # Activation script to merge MCP servers and UI defaults into ~/.claude.json
    # (user scope). No guard past hasAnyConfig, for the same reason as
    # claudeSettings above: the agents-view default applies to every host,
    # MCP servers or not.
    home.activation.claudeGlobalConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
      CLAUDE_JSON="$HOME/.claude.json"
      MANAGED="$HOME/.claude/.nix-managed-global-config-paths.json"
      $DRY_RUN_CMD mkdir -p "$HOME/.claude"

      if [ -f "$CLAUDE_JSON" ]; then
        if [ -f "$MANAGED" ]; then
          ${pkgs.jq}/bin/jq --slurpfile prev "$MANAGED" 'delpaths($prev[0])' \
            "$CLAUDE_JSON" > "$CLAUDE_JSON.tmp" && $DRY_RUN_CMD mv "$CLAUDE_JSON.tmp" "$CLAUDE_JSON"
        fi
        ${pkgs.jq}/bin/jq --slurpfile merge ${globalConfigFile} '. * $merge[0]' \
          "$CLAUDE_JSON" > "$CLAUDE_JSON.tmp" && $DRY_RUN_CMD mv "$CLAUDE_JSON.tmp" "$CLAUDE_JSON"
        [ -n "$DRY_RUN_CMD" ] && rm -f "$CLAUDE_JSON.tmp"
      elif [ -n "$DRY_RUN_CMD" ]; then
        echo "would create $CLAUDE_JSON from ${globalConfigFile}"
      else
        ${pkgs.jq}/bin/jq . ${globalConfigFile} > "$CLAUDE_JSON"
      fi
      $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -m 0644 ${globalConfigPathsFile} "$MANAGED"
    '';
  };
}
