# The Claude Code sandbox account's home. Imported by
# system/security/agent-sandbox.nix, which owns the account itself; this
# file only fills the home, and only when that module is switched on.
#
# Modelled on kronberger-server.nix rather than kronberger.nix: shell, git,
# the Rust toolchain and the shared Claude Code config, none of the desktop.
# What this deliberately leaves out:
#   - programs.ssh: no cluster aliases and no addKeysToAgent. The account's
#     one key sits unencrypted in ~/.ssh and ssh finds it on its own.
{
  config,
  lib,
  pkgs,
  ...
}: let
  sessionStatus = pkgs.replaceVarsWith {
    src = ../apps/session-status.nu;
    replacements = {
      inherit (pkgs) coreutils;
      nu = pkgs.nushell;
      claude = pkgs.claude-code-bin;
    };
    isExecutable = true;
  };
in {
  # The agent cannot edit its own guard rails: see `policySettings` in
  # apps/claude.nix.
  environment.etc."claude-code/managed-settings.json" = lib.mkIf config.security.agentSandbox.enable {
    text = builtins.toJSON config.home-manager.users.claude.claude.policy;
  };

  home-manager.users.claude = lib.mkIf config.security.agentSandbox.enable {
    imports = [
      ../shell/nushell.nix
      ../shell/git.nix
      ../shell/tools.nix
      ../editors/dev-tools.nix
      ../editors/helix.nix
      ../theming/base16-scheme.nix
      ../theming/ansi.nix
      ../apps/claude-settings.nix
    ];

    home = {
      username = "claude";
      homeDirectory = "/home/claude";
      stateVersion = "26.11";
      # The one account with Claude Code itself (the primary user's `claude`
      # is the launcher that lands here), plus node for the npx-launched MCP
      # servers the enabled plugins bring along. typst for `claude-math`,
      # whose wrapper puts it on a PATH that does not cross the boundary.
      # tmux drives TUIs under test in any repo, and typos is the spell
      # check nushell's and reedline's CI run; `nix-shell -p` for either
      # trips the worktree guard.
      packages = with pkgs; [
        claude-code-bin
        nodejs
        typst
        tmux
        typos
      ];
    };

    # git.nix sets ssh for gh, which is right for the primary user's key on
    # GitHub. This account has no key there: it authenticates with the
    # fine-grained token that extra_env.nu puts in GH_TOKEN, and gh's git
    # credential helper (on by default) hands that to git for https pushes.
    programs.gh.settings.git_protocol = lib.mkForce "https";

    # A second connection to GitHub's MCP server, on the nushell org's token,
    # next to the github plugin on my account's, for reviews, comments and
    # issue replies on nushell/*. The helper reads the token at
    # connect time, so it never sits in the environment of the session's
    # commands. Opening and merging PRs upstream stay with me, so those tools
    # are cut from this connection. The cut is config this account can
    # edit; the token's scope is the wall.
    claude.mcpServers.github-nushell = lib.mkIf (config.age.secrets ? claude-nushell-token) {
      type = "http";
      url = "https://api.githubcopilot.com/mcp/";
      headers = {
        X-MCP-Toolsets = "pull_requests,issues";
        X-MCP-Exclude-Tools = "create_pull_request,merge_pull_request,update_pull_request,update_pull_request_branch,request_copilot_review";
      };
      headersHelper = toString (pkgs.writeShellScript "github-nushell-headers" ''
        printf '{"Authorization":"Bearer %s"}' "$(< ${config.age.secrets.claude-nushell-token.path})"
      '');
    };

    # The agent edits through its own tools, but Claude Code's Ctrl+G and
    # reedline's buffer editor run `$EDITOR` under this uid, and that is me
    # typing. Without the module they got the system `hx` with no config.
    # The language tooling only where a desktop has it in the closure
    # already.
    helix.minimal = !config.programs.niri.enable;

    # Only where there is a bar to show it.
    systemd.user.services.session-status = lib.mkIf config.programs.niri.enable {
      Unit.Description = "List the Claude Code sessions that want attention, for the bar";
      Service = {
        ExecStart = "${sessionStatus} %S/session-status/sessions.json";
        Restart = "on-failure";
        RestartSec = 30;
      };
      Install.WantedBy = ["default.target"];
    };

    # Everything else about Claude Code comes from claude-settings.nix, same
    # as the primary user. Only this account's CLAUDE.md gets an extra
    # section, on how to work from inside the sandbox.
    claude.claudeMd = lib.mkAfter (builtins.readFile ../apps/claude-md-sandbox.md);

    programs.home-manager.enable = true;
  };
}
