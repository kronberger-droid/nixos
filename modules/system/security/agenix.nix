{
  config,
  inputs,
  username,
  host,
  lib,
  ...
}: let
  rbwDeviceId = "${inputs.self}/secrets/rbw-device-id-${host}.age";
  mullvadKey = "${inputs.self}/secrets/mullvad-wg-key-${host}.age";

  # Every secret has the same shape: an age file in ./secrets, decrypted to
  # /run/secrets/<name> with mode 0400. Only the owner varies (root vs the
  # primary user), so list the names and let mkSecret fill in the rest.
  mkSecret = owner: name: {
    file = "${inputs.self}/secrets/${name}.age";
    path = "/run/secrets/${name}";
    mode = "0400";
    inherit owner;
  };

  # Decrypted for root (consumed by system services / login).
  # kronberger-password is not here: userborn reads it before agenix runs,
  # so core/users.nix decrypts it itself.
  rootSecrets = [
    "pia-credentials" # PIA_USER=pXXXXXXX\nPIA_PASS=your_password
    "tuwien-vpn-password"
    "tuwien-vpn-totp"
    "tunet-credentials" # TUNET_USERNAME=e12202316@student.tuwien.ac.at\nTUNET_PASSWORD=your_password
  ];

  # Decrypted for the primary user (read directly from their session/tools).
  userSecrets = [
    "github-token" # no reader since Claude Code left this account; kept for a tool that needs one
    "gh-dash-token" # read as GH_TOKEN by the `gh` and `gh-dash` wrappers (shell/git.nix)
    "radicale-password" # plaintext CardDAV password, read by vdirsyncer
    "spotify-password"
    "sftp-password" # single-line SFTP password, read by the sftp-mount nushell helper
    "anthropic-api-key" # read by Pi via `!cat` in ~/.pi/agent/auth.json, never exported
  ];
in {
  # sshd itself (which agenix relies on for the host key) is configured in
  # hardening.nix; this module used to restate three of its settings at the
  # same priority, which only evaluated because the values happened to match.

  age.secrets =
    lib.genAttrs rootSecrets (mkSecret "root")
    // lib.genAttrs userSecrets (mkSecret username)
    // {
      # Nix authenticates GitHub flake fetches by !include-ing this file into
      # nix.conf (see core/nix-settings.nix). Flake evaluation runs as whoever
      # invokes nix — the user (`nix flake update`) or root (`nixos-rebuild`).
      # Owned by the user at 0400: root reads it regardless of mode, so one
      # file serves both, and no other account in the `users` group (the
      # homeserver's nix-remote, for one) gets the PAT along the way.
      # Contents: a single nix.conf line `access-tokens = github.com=<token>`.
      nix-github-token = {
        file = "${inputs.self}/secrets/nix-github-token.age";
        path = "/run/secrets/nix-github-token";
        mode = "0400";
        owner = username;
      };
    }
    # The Claude Code sandbox account's GitHub credential: a fine-grained
    # token on the primary user's account, scoped on GitHub to the repos the
    # agent may push to. Read as GH_TOKEN and GITHUB_PERSONAL_ACCESS_TOKEN by
    # extra_env.nu, only ever readable by that account. Gated on the .age
    # file existing so the module can land before the token is minted:
    # agenix decrypts at activation, and a missing file there fails the
    # switch instead of the eval.
    // lib.optionalAttrs
    (config.security.agentSandbox.enable && builtins.pathExists "${inputs.self}/secrets/claude-github-token.age")
    {claude-github-token = mkSecret "claude" "claude-github-token";}
    # Its token on the nushell org, read only by the `github-nushell` MCP
    # server's headers helper (users/claude.nix). Gated the same way.
    // lib.optionalAttrs
    (config.security.agentSandbox.enable && builtins.pathExists "${inputs.self}/secrets/claude-nushell-token.age")
    {claude-nushell-token = mkSecret "claude" "claude-nushell-token";}
    # This host's rbw device_id, linked into place by apps/bitwarden.nix, so
    # a reinstall is the device Bitwarden already knows and needs no
    # `rbw register`. Per host, so the name differs from the file; gated on
    # the file like the token above, since each is made on its own host.
    // lib.optionalAttrs (builtins.pathExists rbwDeviceId) {
      rbw-device-id = (mkSecret username "rbw-device-id") // {file = rbwDeviceId;};
    }
    # This host's Mullvad WireGuard key, per host since each key is its own
    # Mullvad device with its own tunnel addresses. networkd reads it, and
    # it does not run as root.
    // lib.optionalAttrs (builtins.pathExists mullvadKey) {
      mullvad-wg-key = (mkSecret "systemd-network" "mullvad-wg-key") // {file = mullvadKey;};
    }
    # HackMD API token, one line, read on demand from the file. Gated on the
    # .age file like the secrets above, so the module lands before the token
    # is pasted in.
    // lib.optionalAttrs (builtins.pathExists "${inputs.self}/secrets/hackmd-token.age") {
      hackmd-token = mkSecret username "hackmd-token";
    }
    # Tailscale API access token, one line, read on demand from the file.
    # Gated the same way.
    // lib.optionalAttrs (builtins.pathExists "${inputs.self}/secrets/tailscale-api-token.age") {
      tailscale-api-token = mkSecret username "tailscale-api-token";
    }
    # TU coLAB personal access token, one line, read by the colab MCP server
    # (users/kronberger.nix). Gated the same way.
    // lib.optionalAttrs (builtins.pathExists "${inputs.self}/secrets/colab-token.age") {
      colab-token = mkSecret username "colab-token";
    }
    # GMX mailbox login, two lines (address, then password), read by the
    # IMAP draft helper. Gated on the .age file like hackmd-token, so the
    # module lands before the secret is created.
    // lib.optionalAttrs (builtins.pathExists "${inputs.self}/secrets/gmx-mail-credentials.age") {
      gmx-mail-credentials = mkSecret username "gmx-mail-credentials";
    }
    # TU Wien mailbox password, one line, read by himalaya (apps/mail.nix).
    // lib.optionalAttrs (builtins.pathExists "${inputs.self}/secrets/tuwien-mail-password.age") {
      tuwien-mail-password = mkSecret username "tuwien-mail-password";
    };
}
