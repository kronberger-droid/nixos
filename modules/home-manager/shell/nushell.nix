{
  pkgs,
  config,
  lib,
  options,
  inputs,
  ...
}: let
  hasTerminal = options ? terminal;
  # Whether `nushellPlugins.gstat` comes from the same nightly as the shell.
  # Not on droid, the one aarch64 host: it takes only the shell from the
  # nightly flake (droidNushellOverlay in flake.nix). Versions cannot tell,
  # since nixpkgs' gstat copies its own from `nushell`. It decides who draws
  # the prompt.
  hasGstat = pkgs.stdenv.hostPlatform.isx86_64;

  # The vault lives in `vault.path` (apps/obsidian.nix), declared only for
  # users that import the apps tree; the server and droid users fall back to
  # the same default. Written with `~` because the nu helpers `path expand`
  # it and starship matches its substitutions against the contracted path.
  vaultPath =
    if options ? vault
    then config.vault.path
    else "${config.home.homeDirectory}/Documents/notes/general-vault";
  vaultTilde = lib.replaceStrings [config.home.homeDirectory] ["~"] vaultPath;

  # Centralised personal directory paths — change here, updates everywhere
  dirs = {
    # Not the nixos checkout, which may sit anywhere: the link to its `live/`
    # folder (../live-config.nix), which `flake` writes and reads back. The
    # fallback is for users that import this file without that module.
    liveLink =
      if options ? liveConfig
      then config.liveConfig.link
      else "${config.xdg.configHome}/nixos-live";
    projects = "~/Projects";
    vault = vaultTilde;
  };

  # LS_COLORS from the base16 scheme. Left unset, nushell falls back to a
  # built-in table of 256-color indices (38;5;N), which the terminal palette
  # in theming/ansi.nix never touches, so `ls` names, `grid -c` and path
  # completions ignored the theme. Truecolor rather than the 16 ANSI codes so
  # the string carries the scheme itself and reads the same in a terminal
  # that was not themed from it. Hues follow the dircolors conventions.
  lsColors = let
    s = config.scheme;
    rgb = slot: "${s."${slot}-rgb-r"};${s."${slot}-rgb-g"};${s."${slot}-rgb-b"}";
    fg = slot: "38;2;${rgb slot}";
    bg = slot: "48;2;${rgb slot}";
    exts = style: map (ext: "*.${ext}=${style}");
  in
    lib.concatStringsSep ":" (
      [
        "no=0"
        "fi=0"
        "di=${fg "base0D"}"
        "ln=${fg "base0C"}"
        "ex=1;${fg "base0B"}"
        # Broken links and their missing targets.
        "or=${fg "base08"}"
        "mi=${fg "base08"}"
        "so=${fg "base0E"}"
        "pi=${fg "base0E"}"
        "bd=${fg "base0A"}"
        "cd=${fg "base0A"}"
        "su=${fg "base00"};${bg "base08"}"
        "sg=${fg "base00"};${bg "base0A"}"
        # Sticky and other-writable directories stay plain directories:
        # /tmp and every mounted share would otherwise shout.
        "st=${fg "base0D"}"
        "tw=${fg "base0D"}"
        "ow=${fg "base0D"}"
        "*~=${fg "base03"}"
      ]
      ++ exts (fg "base03") ["bak" "orig" "swp" "tmp" "lock" "log" "pyc" "o"]
      ++ exts (fg "base0A") ["tar" "tgz" "gz" "xz" "zst" "bz2" "zip" "7z" "rar" "iso" "deb" "rpm"]
      ++ exts (fg "base0E") [
        "png"
        "jpg"
        "jpeg"
        "gif"
        "webp"
        "svg"
        "avif"
        "mp4"
        "mkv"
        "webm"
        "mov"
        "mp3"
        "flac"
        "ogg"
        "opus"
        "wav"
      ]
    );
in {
  home.packages = with pkgs; [
    gitui
  ];

  xdg.configFile."nushell/fetch.nu".source = ./nushell/fetch.nu;
  xdg.configFile."nushell/heat.nu".source = ./nushell/heat.nu;
  # Plain .nu with @name@ placeholders, so it stays lintable; replaceVars fails
  # the build on one left unfilled.
  xdg.configFile."nushell/prompt.nu".source = pkgs.replaceVars ./nushell/prompt.nu {
    vault = dirs.vault;
  };

  xdg.configFile."nushell/utilities.nu".source = pkgs.replaceVars ./nushell/utilities.nu {
    vault = dirs.vault;
  };
  # Only with the terminal module, whose launcher the dev layout spawns.
  xdg.configFile."nushell/development.nu" = lib.mkIf hasTerminal {
    source = pkgs.replaceVars ./nushell/development.nu {
      inherit (dirs) liveLink projects;
      terminalBin = config.terminal.bin;
      inherit (config.terminal) workingDirFlag execFlag;
    };
  };

  programs.nushell = {
    enable = true;

    # Exported, so eza, fd and anything else reading LS_COLORS follows too.
    environmentVariables.LS_COLORS = lsColors;

    # Git status for a prompt in one call to a process that stays up, instead
    # of spawning git. Guarded since the plugin only matches the shell where both
    # come from the same nightly (not on droid, see `hasGstat`). The
    # registry this writes is a store path, so `plugin add` by hand fails
    # with a read-only error: add plugins here.
    plugins = lib.optionals hasGstat [pkgs.nushellPlugins.gstat];

    extraEnv = builtins.readFile ./nushell/extra_env.nu;

    extraConfig = lib.mkMerge [
      (
        ''
          source ~/.config/nushell/fetch.nu
          source ~/.config/nushell/heat.nu
        ''
        + (lib.optionalString hasTerminal ''
          source ~/.config/nushell/development.nu
        '')
        + builtins.readFile ./nushell/extra_config.nu
        # After the base record, which it writes into. Replaces the carapace
        # module's own nushell integration; see programs.carapace below.
        + "\n"
        + builtins.readFile ./nushell/carapace.nu
        # Visual/select highlight, generated so it tracks the palette. helix
        # renders ui.selection as `gray` (base16_transparent), which ansi.nix
        # maps to base03, so pinning both keys here keeps the shell and the
        # editor on one selection color.
        #
        # Both get the same bg on purpose: the cell under the cursor is set
        # apart by the terminal cursor shape, not by a second shade. `attr: n`
        # clears nushell's default reverse video on selection_cursor, which
        # would otherwise invert the fg/bg of that one cell, and leaving `fg`
        # unset on both keeps selected text in its syntax color.
        + ''

          $env.config.color_config.selection = { bg: "#${config.scheme.base03}" }
          $env.config.color_config.selection_cursor = { attr: n, bg: "#${config.scheme.base03}" }
        ''
      )

      # The prompt. Where the gstat plugin exists it is nushell's own, from
      # ./nushell/prompt.nu; elsewhere (droid) starship draws the live prompt as
      # before. Either way a submitted prompt collapses to `prompt transient`.
      #
      # The prompt ends in a newline, so *every* indicator reedline can swap in
      # (vi mode, reverse-search, menu markers) starts on line two. Only the vi
      # indicators are configurable; nushell hardcodes the other two without a
      # leading newline, so carrying it there left them rendering on the module
      # row. For starship the "\n" has to be appended here rather than in its
      # `format`, since nushell strips one trailing newline off external
      # command output and would eat it.
      #
      # mkAfter since starship's enableNushellIntegration writes into this same
      # option and its export-env `load-env` installs PROMPT_COMMAND, so we can
      # only wrap the closure once that has run. That branch stays on the
      # `$env.PROMPT_*` variables for the same reason: they are starship's,
      # and a variable that is set wins over `$env.config.prompt`.
      (lib.mkAfter (''

          use ~/.config/nushell/prompt.nu
        ''
        + (
          if hasGstat
          then ''
            $env.config.prompt.left = {|| prompt left }
            $env.config.prompt.right = {|| prompt right }
            # What starship's init used to set alongside its prompt: no
            # indicator of the prompt's own, its continuation mark, and the
            # right side on the input line (see `right_format` below for why
            # that row).
            $env.config.prompt.indicator = ""
            $env.config.prompt.multiline = $"(ansi dark_gray)∙(ansi reset) "
            $env.config.prompt.render_right_on_last_line = true
          ''
          else ''
            let starship_prompt = $env.PROMPT_COMMAND
            $env.PROMPT_COMMAND = {|| (do $starship_prompt) + "\n" }
          ''
        )
        + ''
          # The right side needs no line: `transient.right` defaults to empty.
          $env.config.prompt.transient.left = {|| prompt transient }
        ''))

      # direnv searches every parent for an `.envrc` before each prompt, 90ms
      # on the sshfs mount where it sat idle. Its hook is home-manager's, so
      # it is wrapped instead of copied, and found by its source since the
      # list has no names. Skipped means left alone: an environment loaded
      # before the `cd` onto the mount stays loaded until the shell leaves it.
      #
      # After mkAfter (1500), which is where the direnv module appends its
      # hook. Without one (droid) nothing matches.
      (lib.mkOrder 2000 ''

        $env.config.hooks.pre_prompt = (
            $env.config.hooks.pre_prompt? | default [] | each {|hook|
                # A hook may also be a string or a record, which have no source.
                if ($hook | describe) == "closure" and (view source $hook | str contains "direnv export json") {
                    # --env: what the hook loads and hides has to reach the shell.
                    {|| if not (prompt on-network-fs) { do --env $hook } }
                } else { $hook }
            }
        )
      '')
    ];

    shellAliases =
      {
        cd = "z";
        cat = "bat";
        rip = "rip --graveyard ($env.HOME)/.local/share/Trash";
      }
      // lib.optionalAttrs hasTerminal {
        icat = "chafa";
      };
  };

  programs.carapace = {
    enable = true;
    # The snippet this would source (`carapace _carapace nushell`) still
    # declares the legacy `{|spans| ...}` completer, deprecated on nushell
    # main. ./nushell/carapace.nu wires carapace up on the named inputs
    # instead; see the comment there.
    enableNushellIntegration = false;
  };

  programs.starship = {
    # Only where nushell has no prompt of its own, see `hasGstat`: that is
    # droid. Everywhere else nothing would call it, since no host runs it in
    # bash, so it is not installed there and the settings below are never
    # evaluated, the preset read out of its package included.
    enable = !hasGstat;
    enableNushellIntegration = true;

    settings =
      lib.recursiveUpdate
      # Nerd-font symbols preset, taken out of the very starship being
      # installed: nixpkgs puts every preset under share/starship/presets, so
      # the symbols and the binary that reads them come from one derivation and
      # cannot disagree. Carrying the preset separately is what made them
      # disagree before, whether as a flake input or vendored here: upstream
      # only publishes it from master, which runs ahead of the release nixpkgs
      # packages, thus starship warned `Unknown key` on every prompt for each
      # module it did not have yet (`jj_bookmark`, starship#7643, most
      # recently). Nothing to refresh now, and nothing to prune per release.
      #
      # This reads a file out of a derivation, so eval realises the starship
      # package before the build graph exists, and evaluating a host of another
      # architecture substitutes that host's starship on whichever machine
      # evaluates. Worth it for a cached ~5MB package that every host installs
      # anyway; it would not be for anything that has to be compiled.
      #
      # `maven` and `os` are dropped as modules we don't run, the os table
      # being ~60 symbols for one that is off by default.
      (builtins.removeAttrs
        (builtins.fromTOML (builtins.readFile
            "${config.programs.starship.package}/share/starship/presets/nerd-font-symbols.toml"))
        ["maven" "os"])
      {
        command_timeout = 2000;
        # The module row holds what should survive a slim terminal: where you
        # are, what git says, and the package version for release work. Every
        # other module goes to the right prompt, where `$all` means "all that
        # `format` did not name". starship's nu init sets
        # `render_right_prompt_on_last_line`, so the right side sits on the
        # input line and reedline hides it once the typing reaches it: it can
        # neither wrap the module row nor collide with it. Turned off, it
        # would land on the blank spacer row (`add_newline`) instead, since
        # that row is the prompt's first.
        #
        # `$all` *includes* a `$line_break` and a trailing `$character` caret.
        # Disable both: a line break has no place in a right prompt, and the
        # caret is dropped. The real 2nd line (the input line) comes from the
        # PROMPT_COMMAND wrapper above, which appends the newline in nushell.
        # Don't move that newline into this format string: nushell strips one
        # trailing newline off external command output, so starship's own
        # would never reach reedline.
        format = "$username$hostname$directory$git_branch$git_commit$git_state$git_status$package";
        right_format = "$all";
        line_break.disabled = true;
        character.disabled = true;
        # Nothing shortens the left row once directory and branch alone
        # outgrow the terminal, so cap the one part with no natural limit.
        git_branch.truncation_length = 32;
        # Relabel long, uninteresting paths to short names (git-repo-like).
        # Applied before truncation, so the label only survives within
        # `truncation_length` (default 3) folders of the root — same as how
        # Starship shows a real repo's name. Matches against the ~-contracted
        # path, so the key must start with ~, not /home/...
        directory.substitutions = {
          "${dirs.vault}" = "vault";
        };
        git_status = {
          ahead = "↑";
          behind = "↓";
          diverged = "↕";
        };
        git_branch.symbol = " ";
        # The row reads by weight: where you are and what git says stay bold,
        # versions and the rest drop to plain color. The stock formats are
        # restated for that, connectives ("on", "is", "via") included: the row
        # reads as a sentence with them. Only the modules for what gets worked
        # on here are restated; any other language keeps starship's stock look.
        git_branch.format = "on [$symbol$branch(:$remote_branch)]($style) ";
        # The tag sitting on HEAD, on a branch too, so a release commit shows
        # its tag beside the package version. Stock only shows this module on
        # a detached HEAD, with the hash; the hash is given up for the tag.
        git_commit = {
          only_detached = false;
          tag_disabled = false;
          tag_symbol = " ";
          format = "[($tag )]($style)";
          style = "green";
        };
        # Stock is `208 bold`, a 256-color index the terminal palette does
        # not remap.
        package = {
          format = "is [$symbol$version]($style) ";
          style = "yellow";
        };
        rust = {
          format = "via [$symbol($version )]($style)";
          style = "red";
        };
        python = {
          format = "via [\${symbol}\${pyenv_prefix}(\${version} )(\\($virtualenv\\) )]($style)";
          style = "yellow";
        };
        # c, cpp and typst are stock 256-color or hex, off the scheme.
        c = {
          format = "via [$symbol($version(-$name) )]($style)";
          style = "green";
        };
        cpp = {
          format = "via [$symbol($version(-$name) )]($style)";
          style = "green";
        };
        cmake = {
          format = "via [$symbol($version )]($style)";
          style = "blue";
        };
        typst = {
          format = "via [$symbol($version )]($style)";
          style = "cyan";
        };
        nix_shell = {
          impure_msg = "";
          pure_msg = "pure";
          format = "via [$symbol$state( $name)](blue) ";
        };
        cmd_duration = {
          # Stock but for the weight.
          format = "< took [$duration]($style) ";
          style = "yellow";
        };
        # No `time`: a clock on the live prompt says when the prompt was
        # drawn. The transient prompt above stamps each command as it is
        # submitted, which is the time worth having in scrollback.
      };
  };
}
