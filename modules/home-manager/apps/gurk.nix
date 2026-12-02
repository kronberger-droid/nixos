{
  lib,
  pkgs,
  inputs,
  ...
}: let
  mkNixPak = inputs.nixpak.lib.nixpak {inherit lib pkgs;};

  # Ctrl-o composes in this. The built-in `base16_transparent` theme uses the
  # ANSI slots, so Helix follows the scheme here too. The real config is a
  # live out-of-store symlink that the sandbox cannot see, so this is a
  # small stand-in with soft wrap for prose. Same file as in nchat.nix.
  helixConf = pkgs.writeText "gurk-helix.toml" ''
    theme = "base16_transparent"

    [editor]
    bufferline = "never"

    [editor.soft-wrap]
    enable = true
  '';

  # gurk (Signal TUI, a linked secondary device) in a bubblewrap sandbox, on
  # the pattern of nchat.nix: network, the inherited tty and its own state.
  gurk = mkNixPak {
    config = {sloth, ...}: {
      imports = [inputs.nixpak.nixpakModules.network];

      app.package = pkgs.gurk-rs;

      # No session bus, so no desktop notifications.
      dbus.enable = false;

      bubblewrap = {
        # The launcher otherwise starts bwrap in its own process group, which
        # is never the terminal's foreground group. Reading the tty then gets
        # `SIGTTIN`.
        sharePgid = true;
        # Linking writes a temp dir, and there is no host /tmp in here.
        tmpfs = ["/tmp"];
        bind.rw = [
          # The linked-device keys and the message store live in the data
          # dir, so a fresh one would mean linking again.
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/gurk"))
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/gurk"))
          # Where attachments are saved. Shared with every other app.
          (sloth.concat' sloth.homeDir "/Downloads")
        ];
        # The terminal's terminfo entry comes with the system profile.
        bind.ro = [
          "/run/current-system/sw/share/terminfo"
          # The editor may be started through `/bin/sh`, which is not there.
          ["${pkgs.bash}/bin/sh" "/bin/sh"]
        ];
        # Only the app closure is visible inside, so Helix and its config
        # have to be named.
        extraStorePaths = [pkgs.helix helixConf pkgs.bash];
        env = {
          TERMINFO_DIRS = "/run/current-system/sw/share/terminfo";
          # gurk hands the choice to the `edit` crate, which reads
          # `$VISUAL` first and then `$EDITOR`.
          VISUAL = "${pkgs.helix}/bin/hx -c ${helixConf}";
          EDITOR = "${pkgs.helix}/bin/hx -c ${helixConf}";
          # Helix logs to `~/.cache/helix`, which is not there.
          XDG_CACHE_HOME = "/tmp";
          GH_TOKEN = "";
          GITHUB_TOKEN = "";
          GITHUB_PERSONAL_ACCESS_TOKEN = "";
        };
      };
    };
  };
in {
  home.packages = [gurk.config.env];
}
